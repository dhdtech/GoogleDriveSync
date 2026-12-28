//
//  SyncManager.swift
//  DriveSync
//
//  Created by saihgupr on 2024-12-11.
//  Edited by MichasCoup on 2026-07-26.
//

import Foundation
import SwiftUI
import UserNotifications
import ServiceManagement
import IOKit.ps

@MainActor
class SyncManager: ObservableObject {

    // MARK: - Published State
    
    @Published var folders: [SyncFolder] = []
    @Published var settings: AppSettings
    @Published var isRcloneInstalled: Bool = false
    @Published var rcloneVersion: String = ""
    @Published var availableRemotes: [RcloneRemote] = []
    @Published var isSyncing: Bool = false
    @Published var currentSyncFolder: SyncFolder?
    @Published var lastSyncDate: Date?
    @Published var nextScheduledSyncDate: Date?
    @Published var isPausedForBattery = false
    @Published var syncProgress: String = ""
    @Published var syncProgressPercent: Double? = nil  // 0.0 to 1.0
    @Published private(set) var syncCancelled: Bool = false
    
    /// Remotes Google rejected during the last sync. Cleared by a successful
    /// sync, or by reconnecting the account.
    @Published var accountsNeedingReconnect: Set<String> = [] {
        didSet {
            UserDefaults.standard.set(
                Array(accountsNeedingReconnect).sorted(),
                forKey: Self.reconnectAccountsKey
            )
        }
    }
    
    /// Set by the menu bar so Settings can open the right sheet. Consumed by
    /// the Accounts tab once it appears.
    @Published var requestedReconnectRemote: String?
    
    private static let reconnectAccountsKey = "DriveSync.AccountsNeedingReconnect"
    
    // MARK: - Computed Properties
    
    /// Enabled folders only (for UI display)
    var enabledFolders: [SyncFolder] {
        folders.filter { $0.isEnabled }
    }
    
    var statusIcon: String {
        if !isRcloneInstalled {
            return "exclamationmark.icloud"
        } else if isSyncing {
            return "arrow.triangle.2.circlepath.icloud"
        } else if !foldersNeedingApproval.isEmpty || !foldersNeedingDeleteApproval.isEmpty {
            return "exclamationmark.icloud"
        } else if enabledFolders.contains(where: { $0.lastSyncStatus == .error }) {
            return "xmark.icloud"
        } else {
            return "checkmark.icloud"
        }
    }

    var menuBarImage: NSImage {
        MenuBarIconFactory.image(
            rcloneInstalled: isRcloneInstalled,
            isSyncing: isSyncing,
            hasFolderError: enabledFolders.contains { $0.lastSyncStatus == .error },
            needsReconnect: !accountsNeedingReconnect.isEmpty,
            needsApproval: !foldersNeedingApproval.isEmpty || !foldersNeedingDeleteApproval.isEmpty
        )
    }

    var statusText: String {
        if !isRcloneInstalled {
            return "rclone not installed"
        } else if isSyncing {
            if let folder = currentSyncFolder {
                return "Syncing \(folder.displayName)..."
            }
            return "Syncing..."
        } else if accountsNeedingReconnect.count == 1 {
            return "Google sign-in expired"
        } else if accountsNeedingReconnect.count > 1 {
            return "\(accountsNeedingReconnect.count) accounts need sign-in"
        } else {
            let errorCount = enabledFolders.filter { $0.lastSyncStatus == .error }.count
            if errorCount > 0 {
                return "\(errorCount) folder\(errorCount == 1 ? "" : "s") failed to sync"
            } else if !foldersNeedingApproval.isEmpty {
                let count = foldersNeedingApproval.count
                return "\(count) folder\(count == 1 ? "" : "s") need\(count == 1 ? "s" : "") approval"
            } else if !foldersNeedingDeleteApproval.isEmpty {
                let count = foldersNeedingDeleteApproval.count
                return "\(count) folder(s) need delete approval"
            } else if let lastSync = lastSyncDate {
                let formatter = RelativeDateTimeFormatter()
                formatter.unitsStyle = .abbreviated
                return "Last sync: \(formatter.localizedString(for: lastSync, relativeTo: Date()))"
            } else {
                return "Ready"
            }
        }
    }
    
    // MARK: - Private Properties
    
    private var rclone: RcloneWrapper!
    private var syncTimer: Timer?
    private let userDefaultsKey = "DriveSync.Folders"
    private let settingsKey = "DriveSync.Settings"
    private let historyStore = SyncHistoryStore()
    @Published var recentRuns: [SyncRunSummary] = []
    @Published var historyFilter: HistoryFilter = .all

    @Published var foldersNeedingApproval: Set<UUID> = []
    private var largeFolderScanCache: [UUID: LargeFolderScan] = [:]
    private var notifiedLargeFolders: Set<UUID> = []

    @Published var foldersNeedingDeleteApproval: Set<UUID> = []
    private var deleteOverride: Set<UUID> = []
    private var notifiedDeleteLimits: Set<UUID> = []

    // MARK: - Initialization
    
    init() {
        // Load settings first
        if let data = UserDefaults.standard.data(forKey: settingsKey),
           var savedSettings = try? JSONDecoder().decode(AppSettings.self, from: data) {
            // Always check if there's a bundled rclone path that should override or update the saved one
            if let bundledPath = AppSettings.detectRclonePath() {
                savedSettings.rclonePath = bundledPath
            }
            self.settings = savedSettings
        } else {
            // Auto-detect rclone path (defaults to bundle if present)
            let detectedPath = AppSettings.detectRclonePath() ?? AppSettings.defaultRclonePath
            self.settings = AppSettings(rclonePath: detectedPath)
        }
        
        // Now initialize rclone with settings
        self.rclone = RcloneWrapper(rclonePath: self.settings.rclonePath)
        
        // Load folders
        loadFolders()
        
        // Seed from errors stored by an older version, then restore this
        // version's list. Drop names with no folder so an account deleted
        // outside the app cannot leave a permanent banner.
        var needingReconnect = Set(
            folders
                .filter { $0.lastSyncStatus == .error }
                .compactMap { folder -> String? in
                    guard let message = folder.lastError,
                          RcloneError.isAuthorizationMessage(message) else { return nil }
                    return folder.remoteName
                }
        )
        if let saved = UserDefaults.standard.stringArray(forKey: Self.reconnectAccountsKey) {
            needingReconnect.formUnion(saved)
        }
        let knownRemotes = Set(folders.map(\.remoteName))
        accountsNeedingReconnect = needingReconnect.intersection(knownRemotes)
        
        // Initial setup
        Task {
            await checkRcloneInstallation()
            await refreshRemotes()
            try? await historyStore.pruneIfNeeded()
            await clearStaleReconnectState()
            scheduleSync()
            
            if settings.syncOnLaunch && !folders.isEmpty {
                await syncAll(trigger: .manual)
            }
        }
    }
    
    // MARK: - Persistence
    
    private func loadFolders() {
        if let data = UserDefaults.standard.data(forKey: userDefaultsKey),
           let savedFolders = try? JSONDecoder().decode([SyncFolder].self, from: data) {
            self.folders = savedFolders
        }
    }
    
    func saveFolders() {
        if let data = try? JSONEncoder().encode(folders) {
            UserDefaults.standard.set(data, forKey: userDefaultsKey)
        }
    }
    
    func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
        
        // Update rclone wrapper with new path
        rclone = RcloneWrapper(rclonePath: settings.rclonePath)
        
        // Update launch at login
        updateLaunchAtLogin()
        
        // Restart timer with new interval
        scheduleSync()
    }
    
    // MARK: - rclone Management
    
    func checkRcloneInstallation() async {
        isRcloneInstalled = await rclone.isInstalled()
        if isRcloneInstalled {
            do {
                rcloneVersion = try await rclone.version()
            } catch {
                rcloneVersion = "Unknown"
            }
        }
    }
    
    func refreshRemotes() async {
        guard isRcloneInstalled else { return }
        
        do {
            // We now support all remotes, not just drive
            availableRemotes = try await rclone.listRemotes()
        } catch {
            print("Failed to list remotes: \(error)")
        }
    }
    
    /// The rclone wrapper, for flows that run several rclone commands with
    /// their own progress state (see `DriveAccountConnector`).
    var rcloneWrapper: RcloneWrapper { rclone }
    
    // Quick setup removed in favor of generic support
    
    /// Rename a remote to a user-friendly name
    func renameRemote(from oldName: String, to newName: String) async -> Bool {
        do {
            try await rclone.renameRemote(from: oldName, to: newName)
            await refreshRemotes()
            
            // Update any existing folders that use this remote
            for index in folders.indices where folders[index].remoteName == oldName {
                folders[index].remoteName = newName
                folders[index].bisyncState = .uninitialized
            }
            saveFolders()
            
            return true
        } catch {
            print("Failed to rename remote: \(error)")
            return false
        }
    }
    
    /// Delete a remote
    func deleteRemote(name: String) async {
        do {
            try await rclone.deleteRemote(name: name)
            await refreshRemotes()
            
            // Remove any folders that use this remote
            folders.removeAll { $0.remoteName == name }
            saveFolders()
        } catch {
            print("Failed to delete remote: \(error)")
        }
    }
    
    // MARK: - Folder Management
    
    func addFolder(
        localPath: String,
        remoteName: String,
        remotePath: String = "",
        syncMode: SyncMode = .sync
    ) {
        let folder = SyncFolder(
            localPath: localPath,
            remoteName: remoteName,
            remotePath: remotePath,
            syncMode: syncMode
        )
        folders.append(folder)
        saveFolders()
    }
    
    func removeFolder(_ folder: SyncFolder) {
        folders.removeAll { $0.id == folder.id }
        saveFolders()
    }
    
    /// Clears the reconnect banner after a successful re-authorization.
    ///
    /// Folders are only reset to idle. The next sync proves the account works;
    /// nothing is marked successful on the strength of a token alone.
    func markAccountReconnected(_ remoteName: String) {
        accountsNeedingReconnect.remove(remoteName)
        
        for index in folders.indices where folders[index].remoteName == remoteName {
            if folders[index].lastSyncStatus == .error {
                folders[index].lastSyncStatus = .idle
                folders[index].lastError = nil
            }
        }
        
        saveFolders()
    }
    
    /// Queues a reconnect request for the Accounts tab. The menu bar popover is
    /// transient, so the sign-in sheet lives in the Settings window instead.
    func requestReconnect(_ remote: String) {
        requestedReconnectRemote = remote
    }
    
    /// Returns and clears the queued request, if any.
    func takeReconnectRequest() -> String? {
        defer { requestedReconnectRemote = nil }
        return requestedReconnectRemote
    }
    
    /// Drops remotes that still authenticate, so upgrading with an error
    /// stored by an older version cannot show a stale reconnect banner when
    /// the token was already fixed outside the app.
    private func clearStaleReconnectState() async {
        guard !accountsNeedingReconnect.isEmpty else { return }
        
        for remote in Array(accountsNeedingReconnect) {
            if (try? await rclone.verifyRemote(name: remote)) != nil {
                accountsNeedingReconnect.remove(remote)
            }
        }
    }
    
    /// Records an auth failure per account so the UI can offer one reconnect
    /// action instead of repeating the raw rclone error on every folder.
    private func noteSyncFailure(_ error: Error, remoteName: String) {
        guard let rcloneError = error as? RcloneError, rcloneError.isAuthorizationFailure else {
            return
        }
        accountsNeedingReconnect.insert(remoteName)
    }
    
    func updateFolder(_ folder: SyncFolder) {
        guard let index = folders.firstIndex(where: {
            $0.id == folder.id
        }) else {
            return
        }

        let oldFolder = folders[index]
        var updatedFolder = folder

        let syncConfigurationChanged =
            oldFolder.localPath != folder.localPath ||
            oldFolder.remoteName != folder.remoteName ||
            oldFolder.remotePath != folder.remotePath ||
            oldFolder.ignoredPatterns != folder.ignoredPatterns ||
            oldFolder.syncMode != folder.syncMode

        if syncConfigurationChanged {
            updatedFolder.bisyncState = .uninitialized
        }

        if oldFolder.localPath != folder.localPath
            || oldFolder.ignoredPatterns != folder.ignoredPatterns {
            updatedFolder.largeFolderApproved = false
            largeFolderScanCache[folder.id] = nil
            foldersNeedingApproval.remove(folder.id)
            notifiedLargeFolders.remove(folder.id)
        }

        folders[index] = updatedFolder
        saveFolders()
    }

    // MARK: - Large Folder Guard

    func scanLargeFolder(path: String, ignoring patterns: [String] = []) async -> LargeFolderScan {
        await Task.detached(priority: .utility) {
            LargeFolderGuard.scan(path: path, ignoring: patterns)
        }.value
    }

    func approveLargeFolder(_ folder: SyncFolder) {
        guard let index = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[index].largeFolderApproved = true
        foldersNeedingApproval.remove(folder.id)
        notifiedLargeFolders.remove(folder.id)
        saveFolders()
    }

    func addLargeFolderExcludes(_ folder: SyncFolder) {
        var updated = folder
        for pattern in ["node_modules", ".venv", "venv", "__pycache__"]
        where !updated.ignoredPatterns.contains(pattern) {
            updated.ignoredPatterns.append(pattern)
        }
        updated.largeFolderApproved = false
        updateFolder(updated)
        largeFolderScanCache[folder.id] = nil
        foldersNeedingApproval.remove(folder.id)
    }

    private func requiresLargeFolderApproval(folderID: UUID) async -> Bool {
        guard let folder = folders.first(where: { $0.id == folderID }) else { return true }
        if folder.largeFolderApproved { return false }

        let scan: LargeFolderScan
        if let cached = largeFolderScanCache[folderID] {
            scan = cached
        } else {
            scan = await scanLargeFolder(
                path: resolveLocalPath(folder.localPath),
                ignoring: folder.ignoredPatterns
            )
            largeFolderScanCache[folderID] = scan
        }

        guard scan.requiresApproval else { return false }

        foldersNeedingApproval.insert(folderID)
        if let index = folders.firstIndex(where: { $0.id == folderID }) {
            folders[index].lastSyncStatus = .idle
            folders[index].lastError = nil
        }
        saveFolders()
        await notifyLargeFolderIfNeeded(folder: folder, scan: scan)
        return true
    }

    private func notifyLargeFolderIfNeeded(folder: SyncFolder, scan: LargeFolderScan) async {
        guard !notifiedLargeFolders.contains(folder.id) else { return }
        notifiedLargeFolders.insert(folder.id)

        let content = UNMutableNotificationContent()
        content.title = "Sync paused: large folder"
        content.body = "\(folder.displayName) \(scan.summary). Open the app to approve it or add exclusions."
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "LARGE_FOLDER_\(folder.id.uuidString)",
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    func approveDeletions(_ folder: SyncFolder) {
        deleteOverride.insert(folder.id)
        foldersNeedingDeleteApproval.remove(folder.id)
        notifiedDeleteLimits.remove(folder.id)
        saveFolders()
    }

    private func notifyDeleteLimitIfNeeded(folder: SyncFolder, threshold: Int) async {
        guard !notifiedDeleteLimits.contains(folder.id) else { return }
        notifiedDeleteLimits.insert(folder.id)
        let content = UNMutableNotificationContent()
        content.title = "Sync paused: delete limit"
        content.body = "\(folder.displayName) needs more than \(threshold) deletions. Review them in History, then allow the sync."
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "DELETE_LIMIT_\(folder.id.uuidString)",
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    /// Open the folder in the provider's web interface (if supported) or just open the browser
    func openRemoteFolder(_ folder: SyncFolder) async {
        // Attempt to guess the web URL based on remote type
        // This is non-trivial for generic remotes.
        // For now, we'll try to support Drive if possible, or just fail gracefully.
        
        guard let remote = availableRemotes.first(where: { $0.name == folder.remoteName }) else { return }
        
        if remote.type == "drive" {
            // Google Drive specific logic
            if let folderID = await rclone.getFolderID(remote: folder.remoteName, path: folder.remotePath) {
                var urlString: String
                if folderID == "root" {
                     urlString = "https://drive.google.com/drive/my-drive"
                } else {
                     urlString = "https://drive.google.com/drive/folders/\(folderID)"
                }
                 if let encodedEmail = folder.remoteName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                    urlString += "?authuser=\(encodedEmail)"
                }
                
                if let url = URL(string: urlString) {
                    await MainActor.run { _ = NSWorkspace.shared.open(url) }
                }
            }
        } else if remote.type == "dropbox" {
            // Basic Dropbox support could go here
             if let url = URL(string: "https://www.dropbox.com/home") {
                await MainActor.run { _ = NSWorkspace.shared.open(url) }
             }
        } else {
             // Generic fallback
        }
    }
    
    // MARK: - Sync Operations
    
    func syncAll(trigger: SyncTrigger = .manual) async {
        guard !isSyncing else { return }
        syncCancelled = false
        isSyncing = true

        let folderIDs = folders
            .filter { $0.isEnabled }
            .map { $0.id }

        for folderID in folderIDs {
            guard !syncCancelled else { break }
            currentSyncFolder = folders.first(where: { $0.id == folderID })
            await runFolder(folderID: folderID, trigger: trigger)
        }

        finishSync()
    }

    /// Cancel the current sync operation
    func cancelSync() {
        guard isSyncing else { return }
        syncCancelled = true
        syncProgress = "Cancelling..."
        
        // Terminate the rclone process immediately
        Task {
            await rclone.cancelCurrentOperation()
        }
    }
    
    func syncFolder(_ folder: SyncFolder, trigger: SyncTrigger = .manual) async {
        guard !isSyncing else { return }
        guard folders.contains(where: { $0.id == folder.id }) else { return }

        syncCancelled = false
        isSyncing = true
        currentSyncFolder = folder
        await runFolder(folderID: folder.id, trigger: trigger)
        finishSync(notify: false)
    }

    /// Resolve correct path for Volumes that might have a suffix (e.g. /Volumes/Name-1)
    private func resolveLocalPath(_ path: String) -> String {
        // If path exists as is, use it
        if FileManager.default.fileExists(atPath: path) {
            return path
        }
        
        // Only try to be smart about /Volumes paths
        guard path.hasPrefix("/Volumes/") else { return path }
        
        // Example: /Volumes/Media/Backup -> components: ["", "Volumes", "Media", "Backup"]
        let components = path.components(separatedBy: "/")
        guard components.count >= 3 else { return path }
        
        let volumeName = components[2] // "Media"
        let relativePath = components.dropFirst(3).joined(separator: "/") // "Backup"
        
        // Remove trailing number if present from original volume name (e.g., "Media-1" -> "Media")
        var baseVolumeName = volumeName
        if let range = baseVolumeName.range(of: "-[0-9]+$", options: .regularExpression) {
            baseVolumeName.removeSubrange(range)
        }
        
        // Check /Volumes for variants
        do {
            let volumes = try FileManager.default.contentsOfDirectory(atPath: "/Volumes")
            
            // Look for volume sharing the same base name
            for candidate in volumes {
                var candidateBaseName = candidate
                if let range = candidateBaseName.range(of: "-[0-9]+$", options: .regularExpression) {
                    candidateBaseName.removeSubrange(range)
                }
                
                if candidateBaseName == baseVolumeName {
                    let newVolumePath = "/Volumes/\(candidate)"
                    let fullNewPath = relativePath.isEmpty ? newVolumePath : "\(newVolumePath)/\(relativePath)"
                    
                    if FileManager.default.fileExists(atPath: fullNewPath) {
                        if path != fullNewPath {
                            print("Smart Resolve: Remapped \(path) -> \(fullNewPath)")
                        }
                        return fullNewPath
                    }
                }
            }
        } catch {
            print("Error listing /Volumes: \(error)")
        }
        
        return path
    }
    
    /// Parse percentage from rclone progress output
    private func parseProgressPercent(from output: String) -> Double? {
        // rclone outputs progress like: "Transferred: 5 / 10, 50%" or just "50%"
        let pattern = #"(\d+)%"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
           let range = Range(match.range(at: 1), in: output),
           let percent = Double(output[range]) {
            return percent / 100.0
        }
        return nil
    }
    
    /// Simplify rclone progress output to just show transferred/total and ETA
    /// Input: "5.459 MiB / 6.622 MiB, 82%, ... 63 KiB/s, ETA 2s (xfr#20/29)"
    /// Output: "5.5 / 6.6 MiB • ETA 2s"
    private func simplifyProgress(_ progress: String) -> String {
        var transferred = ""
        var total = ""
        var unit = ""
        var eta = ""
        
        // Extract transferred/total bytes (e.g., "5.459 MiB / 6.622 MiB")
        let bytesPattern = #"([\d.]+)\s*([\w]+)\s*/\s*([\d.]+)\s*([\w]+)"#
        if let regex = try? NSRegularExpression(pattern: bytesPattern),
           let match = regex.firstMatch(in: progress, range: NSRange(progress.startIndex..., in: progress)) {
            if let range1 = Range(match.range(at: 1), in: progress),
               let range3 = Range(match.range(at: 3), in: progress),
               let range4 = Range(match.range(at: 4), in: progress) {
                let t = Double(progress[range1]) ?? 0
                let tot = Double(progress[range3]) ?? 0
                transferred = String(format: "%.1f", t)
                total = String(format: "%.1f", tot)
                unit = String(progress[range4])
            }
        }
        
        // Extract ETA (e.g., "ETA 2s" or "ETA 1m30s")
        let etaPattern = #"ETA\s+([\w\d]+)"#
        if let regex = try? NSRegularExpression(pattern: etaPattern),
           let match = regex.firstMatch(in: progress, range: NSRange(progress.startIndex..., in: progress)),
           let range = Range(match.range(at: 1), in: progress) {
            eta = String(progress[range])
        }
        
        // Build simplified string
        if !transferred.isEmpty && !total.isEmpty {
            var result = "\(transferred) / \(total) \(unit)"
            if !eta.isEmpty && eta != "-" {
                result += " • ETA \(eta)"
            }
            return result
        }
        
        return progress
    }
    
    // MARK: - Sync execution

    private struct Attempt {
        let runID: UUID
        let attemptNumber: Int
        let startedAt: Date
        let finishedAt: Date
        let syncResult: SyncResult?
        let error: Error?
        let parsed: ParsedLog
        let logText: String?
        let outcome: SyncOutcome
        let errorSummary: String?
    }

    private func executeAttempt(
        folderID: UUID,
        attemptNumber: Int,
        dryRun: Bool,
        allowDeletes: Bool = false
    ) async -> Attempt? {
        guard let folder = folders.first(where: { $0.id == folderID }) else { return nil }
        if !dryRun, let index = folders.firstIndex(where: { $0.id == folderID }) {
            folders[index].lastSyncStatus = .syncing
        }

        let runID = UUID()
        let startedAt = Date()
        let resolvedPath = resolveLocalPath(folder.localPath)
        let isDrive = availableRemotes
            .first(where: { $0.name == folder.remoteName })?
            .type == "drive"
        let logURL = historyStore.logsDirectory
            .appendingPathComponent("\(runID.uuidString).log")
        try? FileManager.default.createDirectory(
            at: historyStore.logsDirectory,
            withIntermediateDirectories: true
        )

        let bandwidthLimit = settings.bandwidthLimitEnabled ? "\(settings.bandwidthLimitMBps)M" : nil
        let maxDeletes = (settings.deleteGuardEnabled && !allowDeletes && !dryRun) ? settings.deleteThreshold : nil

        var syncResult: SyncResult?
        var thrown: Error?
        do {
            switch folder.syncMode {
            case .sync:
                syncResult = try await rclone.sync(
                    source: resolvedPath,
                    destination: folder.fullRemotePath,
                    ignoredPatterns: folder.ignoredPatterns,
                    dryRun: dryRun,
                    isDrive: isDrive,
                    bandwidthLimit: bandwidthLimit,
                    maxDeletes: maxDeletes,
                    logFileURL: logURL
                ) { [weak self] progress in
                    Task { @MainActor in
                        self?.syncProgress = self?.simplifyProgress(progress) ?? progress
                        self?.syncProgressPercent = self?.parseProgressPercent(from: progress)
                    }
                }

            case .bisync:
                let mode: BisyncMode
                switch folder.bisyncState {
                case .uninitialized: mode = .initial
                case .ready: mode = .normal
                case .needsResync: mode = .resync
                }

                syncResult = try await rclone.bidirectionalSync(
                    local: resolvedPath,
                    remote: folder.fullRemotePath,
                    ignoredPatterns: folder.ignoredPatterns,
                    mode: mode,
                    dryRun: dryRun,
                    isDrive: isDrive,
                    bandwidthLimit: bandwidthLimit,
                    maxDeletes: maxDeletes,
                    logFileURL: logURL
                ) { [weak self] progress in
                    Task { @MainActor in
                        self?.syncProgress = self?.simplifyProgress(progress) ?? progress
                        self?.syncProgressPercent = self?.parseProgressPercent(from: progress)
                    }
                }
            }
        } catch {
            thrown = error
        }

        let parsedResult: (parsed: ParsedLog, text: String?)? = await Task.detached(priority: .utility) {
            guard let text = try? String(contentsOf: logURL, encoding: .utf8) else {
                return nil
            }
            return (RcloneLogParser.parse(text), text)
        }.value
        let parsed = parsedResult?.parsed ?? ParsedLog()
        let logText = parsedResult?.text
        let finishedAt = Date()

        let outcome: SyncOutcome
        if thrown != nil {
            outcome = syncCancelled ? .cancelled : .failed
        } else if dryRun {
            outcome = .checkComplete
        } else {
            outcome = .success
        }

        let cleanedError = thrown.map {
            RcloneWrapper.cleanErrorMessage($0.localizedDescription)
        }
        let errorSummary = parsed.errorSummary ?? cleanedError

        return Attempt(
            runID: runID,
            attemptNumber: attemptNumber,
            startedAt: startedAt,
            finishedAt: finishedAt,
            syncResult: syncResult,
            error: thrown,
            parsed: parsed,
            logText: logText,
            outcome: outcome,
            errorSummary: errorSummary
        )
    }

    private func record(
        _ attempt: Attempt,
        folderID: UUID,
        trigger: SyncTrigger
    ) async {
        let folderName = folders
            .first(where: { $0.id == folderID })?
            .displayName ?? "Folder"

        let summary = SyncRunSummary(
            id: attempt.runID,
            folderID: folderID,
            folderName: folderName,
            startedAt: attempt.startedAt,
            finishedAt: attempt.finishedAt,
            trigger: trigger,
            attempt: attempt.attemptNumber,
            outcome: attempt.outcome,
            filesTransferred: attempt.parsed.transfers > 0
                ? attempt.parsed.transfers
                : (attempt.syncResult?.filesTransferred ?? 0),
            bytesTransferred: attempt.parsed.bytes > 0
                ? attempt.parsed.bytes
                : (attempt.syncResult?.bytesTransferred ?? 0),
            errorSummary: attempt.errorSummary,
            hasDetails: !attempt.parsed.events.isEmpty,
            logFile: (!attempt.parsed.events.isEmpty
                || (attempt.outcome == .failed && attempt.logText?.isEmpty == false))
                ? "\(attempt.runID.uuidString).log"
                : nil
        )

        try? await historyStore.record(
            summary,
            events: attempt.parsed.events,
            rawLogText: attempt.logText
        )
        await loadHistory()
    }

    private func waitDuringBackoff(seconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if syncCancelled { return false }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return !syncCancelled
    }

    private func runFolder(folderID: UUID, trigger: SyncTrigger) async {
        if await requiresLargeFolderApproval(folderID: folderID) { return }
        let allowDeletes = deleteOverride.remove(folderID) != nil
        var attemptNumber = 1

        while true {
            guard !syncCancelled else { return }

            // The folder may be edited while rclone runs; only trust a bisync
            // success when the configuration the run started with is unchanged.
            let captured = folders
                .first(where: { $0.id == folderID })
                .map {
                    (
                        localPath: $0.localPath,
                        remotePath: $0.fullRemotePath,
                        ignored: $0.ignoredPatterns,
                        mode: $0.syncMode
                    )
                }

            guard let attempt = await executeAttempt(
                folderID: folderID,
                attemptNumber: attemptNumber,
                dryRun: false,
                allowDeletes: allowDeletes
            ) else { return }

            await record(
                attempt,
                folderID: folderID,
                trigger: attemptNumber == 1 ? trigger : .retry
            )

            let isAuthFailure = (attempt.error as? RcloneError)?
                .isAuthorizationFailure ?? false
            let isDeleteLimit = attempt.error.map {
                RcloneError.isDeleteLimitMessage($0.localizedDescription)
            } ?? false
            let willRetry = attempt.outcome == .failed
                && !isDeleteLimit
                && RetryPolicy.shouldRetry(
                    isAuthorizationFailure: isAuthFailure,
                    attempt: attemptNumber
                )

            if let index = folders.firstIndex(where: { $0.id == folderID }) {
                switch attempt.outcome {
                case .success:
                    let unchanged = captured?.localPath == folders[index].localPath
                        && captured?.remotePath == folders[index].fullRemotePath
                        && captured?.ignored == folders[index].ignoredPatterns
                        && captured?.mode == folders[index].syncMode

                    folders[index].lastSyncDate = Date()
                    folders[index].lastSyncStatus = .success
                    folders[index].lastError = nil
                    accountsNeedingReconnect.remove(folders[index].remoteName)
                    foldersNeedingDeleteApproval.remove(folderID)
                    if unchanged, folders[index].syncMode == .bisync {
                        folders[index].bisyncState = .ready
                    }

                case .cancelled:
                    folders[index].lastSyncStatus = .idle
                    folders[index].lastError = nil

                case .failed:
                    if folders[index].syncMode == .bisync,
                       let rcloneError = attempt.error as? RcloneError,
                       case .bisyncNeedsResync = rcloneError {
                        folders[index].bisyncState = .needsResync
                    }
                    if !willRetry {
                        folders[index].lastSyncStatus = .error
                        folders[index].lastError = attempt.errorSummary
                        if let error = attempt.error {
                            noteSyncFailure(error, remoteName: folders[index].remoteName)
                        }
                        if isDeleteLimit {
                            foldersNeedingDeleteApproval.insert(folderID)
                            await notifyDeleteLimitIfNeeded(
                                folder: folders[index],
                                threshold: settings.deleteThreshold
                            )
                        }
                    }

                case .checkComplete:
                    break
                }
            }
            saveFolders()

            guard willRetry,
                  let delay = RetryPolicy.delay(afterAttempt: attemptNumber) else {
                return
            }
            attemptNumber += 1
            guard await waitDuringBackoff(seconds: delay) else {
                let now = Date()
                let cancelled = Attempt(
                    runID: UUID(),
                    attemptNumber: attemptNumber + 1,
                    startedAt: now,
                    finishedAt: now,
                    syncResult: nil,
                    error: nil,
                    parsed: ParsedLog(),
                    logText: nil,
                    outcome: .cancelled,
                    errorSummary: nil
                )
                await record(cancelled, folderID: folderID, trigger: .retry)
                return
            }
        }
    }

    private func finishSync(notify: Bool = true) {
        let wasCancelled = syncCancelled
        currentSyncFolder = nil
        syncProgress = ""
        syncProgressPercent = nil
        syncCancelled = false
        isSyncing = false

        if !wasCancelled {
            lastSyncDate = Date()
        }

        if wasCancelled {
            for index in folders.indices where folders[index].lastSyncStatus == .syncing {
                folders[index].lastSyncStatus = .idle
                folders[index].lastError = nil
            }
        }

        saveFolders()

        if notify && !wasCancelled {
            Task { await sendSyncNotification(folders) }
        }
    }

    func loadHistory(limit: Int = 500) async {
        recentRuns = (try? await historyStore.recent(
            limit: limit,
            filter: historyFilter
        )) ?? []
    }

    func setHistoryFilter(_ filter: HistoryFilter, limit: Int = 500) async {
        historyFilter = filter
        await loadHistory(limit: limit)
    }

    func historyDetails(for runID: UUID) async -> [SyncFileEvent] {
        (try? await historyStore.details(for: runID)) ?? []
    }

    func historyLogURL(for runID: UUID) -> URL? {
        historyStore.logURL(for: runID)
    }

    private func canCheck(_ folder: SyncFolder) -> Bool {
        folder.syncMode == .sync || folder.bisyncState != .uninitialized
    }

    func checkForChanges(_ folder: SyncFolder) async {
        guard !isSyncing, canCheck(folder) else { return }
        if await requiresLargeFolderApproval(folderID: folder.id) { return }
        syncCancelled = false
        isSyncing = true
        currentSyncFolder = folder
        await performCheck(folderID: folder.id)
        finishSync(notify: false)
    }

    func checkAll() async {
        guard !isSyncing else { return }
        syncCancelled = false
        isSyncing = true

        for folder in folders.filter({ $0.isEnabled && canCheck($0) }) {
            guard !syncCancelled else { break }
            if await requiresLargeFolderApproval(folderID: folder.id) { continue }
            currentSyncFolder = folder
            await performCheck(folderID: folder.id)
        }

        finishSync(notify: false)
    }

    private func performCheck(folderID: UUID) async {
        guard let attempt = await executeAttempt(
            folderID: folderID,
            attemptNumber: 1,
            dryRun: true,
            allowDeletes: false
        ) else { return }

        await record(attempt, folderID: folderID, trigger: .check)

        if attempt.outcome == .failed,
           let index = folders.firstIndex(where: { $0.id == folderID }) {
            folders[index].lastSyncStatus = .error
            folders[index].lastError = attempt.errorSummary
            if let error = attempt.error {
                noteSyncFailure(error, remoteName: folders[index].remoteName)
            }
            saveFolders()
        }

        if attempt.outcome == .checkComplete,
           let index = folders.firstIndex(where: { $0.id == folderID }),
           folders[index].lastSyncStatus == .error {
            folders[index].lastSyncStatus = .idle
            folders[index].lastError = nil
            saveFolders()
        }
    }

    var historyRootURL: URL {
        historyStore.baseDirectory
    }

    var logsRootURL: URL {
        historyStore.logsDirectory
    }

    // MARK: - Timer

    private static func isOnBatteryPower() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return false }
        guard let rawList = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() else { return false }
        let sources = rawList as NSArray as? [CFTypeRef] ?? []
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any],
                  let state = description[kIOPSPowerSourceStateKey] as? String else { continue }
            if state == kIOPSBatteryPowerValue { return true }
        }
        return false
    }

    func toggleScheduledPause() {
        settings.pauseScheduledSyncs.toggle()
        saveSettings()
    }

    private func scheduleSync() {
        syncTimer?.invalidate()
        nextScheduledSyncDate = nil
        isPausedForBattery = false

        guard !settings.pauseScheduledSyncs else { return }

        if case .daily = settings.syncInterval {
            scheduleDailySync()
            return
        }

        guard let interval = settings.syncInterval.intervalSeconds else { return }

        syncTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.settings.pauseOnBattery && Self.isOnBatteryPower() {
                    self.isPausedForBattery = true
                    self.nextScheduledSyncDate = self.syncTimer?.fireDate
                    return
                }
                self.isPausedForBattery = false
                self.nextScheduledSyncDate = self.syncTimer?.fireDate
                await self.syncAll(trigger: .scheduled)
            }
        }
        syncTimer?.tolerance = min(interval * 0.1, 2)
        nextScheduledSyncDate = syncTimer?.fireDate
    }
    
    /// Schedule a sync at the user's preferred daily sync time
    private func scheduleDailySync() {
        let calendar = Calendar.current
        let syncTimeComponents = calendar.dateComponents([.hour, .minute], from: settings.dailySyncTime)
        
        // Calculate next occurrence of this time
        var nextSyncDate: Date
        
        // Get today at the sync time
        var todayComponents = calendar.dateComponents([.year, .month, .day], from: Date())
        todayComponents.hour = syncTimeComponents.hour
        todayComponents.minute = syncTimeComponents.minute
        todayComponents.second = 0
        
        if let todayAtSyncTime = calendar.date(from: todayComponents) {
            if todayAtSyncTime > Date() {
                // Sync time is still coming today
                nextSyncDate = todayAtSyncTime
            } else {
                // Sync time already passed, schedule for tomorrow
                nextSyncDate = calendar.date(byAdding: .day, value: 1, to: todayAtSyncTime) ?? todayAtSyncTime
            }
        } else {
            // Fallback: schedule for 24 hours from now
            nextSyncDate = Date().addingTimeInterval(24 * 60 * 60)
        }
        
        let timeUntilSync = nextSyncDate.timeIntervalSince(Date())

        // Schedule one-shot timer, then reschedule after sync
        syncTimer = Timer.scheduledTimer(withTimeInterval: timeUntilSync, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.settings.pauseOnBattery && Self.isOnBatteryPower() {
                    self.scheduleBatteryRetry()
                    return
                }
                self.isPausedForBattery = false
                await self.syncAll(trigger: .scheduled)
                // Reschedule for the next day
                self.scheduleDailySync()
            }
        }
        nextScheduledSyncDate = nextSyncDate
    }

    private func scheduleBatteryRetry() {
        syncTimer?.invalidate()
        isPausedForBattery = true
        nextScheduledSyncDate = Date().addingTimeInterval(15 * 60)
        syncTimer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.settings.pauseOnBattery && Self.isOnBatteryPower() {
                    self.scheduleBatteryRetry()
                } else {
                    self.isPausedForBattery = false
                    await self.syncAll(trigger: .scheduled)
                    self.scheduleSync()
                }
            }
        }
    }
    
    // MARK: - Notifications
    
    private func sendSyncNotification(_ folders: [SyncFolder]) async {
        let errorCount = folders.filter { $0.lastSyncStatus == .error }.count
        let hasErrors = errorCount > 0
        
        // Check settings - if neither is enabled, return early
        if !settings.showNotifications && !(hasErrors && settings.notifyOnError) {
            return
        }
        
        let content = UNMutableNotificationContent()
        content.sound = .default
        
        if !accountsNeedingReconnect.isEmpty {
            content.title = "Google sign-in expired"
            let names = accountsNeedingReconnect.sorted().joined(separator: ", ")
            content.body = "Reconnect \(names) to resume syncing. Your files are unchanged."
            content.categoryIdentifier = "SYNC_ERROR"
            
            if #available(macOS 12.0, *) {
                content.interruptionLevel = .timeSensitive
            }
        } else if hasErrors {
            content.title = "Sync Failed"
            content.body = "\(errorCount) folder(s) encountered errors"
            content.categoryIdentifier = "SYNC_ERROR"
            
            // Mark as time sensitive for errors
            if #available(macOS 12.0, *) {
                content.interruptionLevel = .timeSensitive
            }
        } else {
            // Success case - only proceed if showNotifications is true
            guard settings.showNotifications else { return }
            
            content.title = "Sync Complete"
            content.body = "\(folders.count) folder(s) synced successfully"
        }
        
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        
        try? await UNUserNotificationCenter.current().add(request)
    }
    
    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            print("Notification permission: \(granted)")
        }
    }
    
    // MARK: - Launch at Login
    
    private func updateLaunchAtLogin() {
        do {
            if settings.launchAtLogin {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            print("Failed to update launch at login: \(error)")
        }
    }
}
