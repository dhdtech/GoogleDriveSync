//
//  SettingsView.swift
//  GoogleDriveSync
//
//  Created by saihgupr on 2024-12-11.
//

import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var syncManager: SyncManager
    @ObservedObject private var router = AppRouter.shared
    @State private var selectedTab = 0
    
    var body: some View {
        TabView(selection: $selectedTab) {
            SyncSettingsView()
                .tabItem {
                    Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                }
                .tag(0)
            
            AccountsSettingsView()
                .tabItem {
                    Label("Accounts", systemImage: "person.crop.circle")
                }
                .tag(1)
            
            GeneralSettingsView()
                .tabItem {
                    Label("General", systemImage: "gear")
                }
                .tag(2)

            HistoryView()
                .tabItem {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }
                .tag(3)
        }
        .focusEffectDisabled()
        .background(ToolbarFocusSuppressor(selectedTab: selectedTab))
        .frame(width: 640, height: 540)
        .padding(.bottom, 20)
        .onAppear {
            if let tab = router.takePendingTab() {
                selectedTab = tab
            }
            if syncManager.requestedReconnectRemote != nil {
                selectedTab = 1
            }
        }
        .onChange(of: syncManager.requestedReconnectRemote) { _, remote in
            if remote != nil {
                selectedTab = 1
            }
        }
        .onChange(of: router.pendingTab) { _, _ in
            if let tab = router.takePendingTab() {
                selectedTab = tab
            }
        }
    }
}

/// Suppresses AppKit's keyboard focus ring on the Settings toolbar tab buttons so
/// switching tabs or opening Settings doesn't leave a blue outline on the Sync icon.
private struct ToolbarFocusSuppressor: NSViewRepresentable {
    let selectedTab: Int

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.attach(to: nsView)
        context.coordinator.suppressToolbarFocus()
    }

    final class Coordinator: NSObject {
        private weak var view: NSView?
        private weak var observedWindow: NSWindow?
        private var keyObserver: NSObjectProtocol?
        private var firstResponderObservation: NSKeyValueObservation?

        deinit {
            tearDownObservers()
        }

        func attach(to view: NSView) {
            self.view = view
            DispatchQueue.main.async { [weak self] in
                self?.observeWindowIfNeeded()
                self?.suppressToolbarFocus()
            }
        }

        private func observeWindowIfNeeded() {
            guard let window = view?.window else { return }
            guard window !== observedWindow else { return }

            tearDownObservers()
            observedWindow = window

            keyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                self?.suppressToolbarFocus()
            }

            firstResponderObservation = window.observe(\.firstResponder, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async {
                    self?.suppressToolbarFocus()
                }
            }
        }

        private func tearDownObservers() {
            if let keyObserver {
                NotificationCenter.default.removeObserver(keyObserver)
                self.keyObserver = nil
            }
            firstResponderObservation?.invalidate()
            firstResponderObservation = nil
            observedWindow = nil
        }

        func suppressToolbarFocus() {
            guard let window = view?.window ?? observedWindow,
                  let themeFrame = window.contentView?.superview else {
                return
            }

            var toolbarViews: [NSView] = []
            collectToolbarViews(in: themeFrame, into: &toolbarViews)

            for toolbarView in toolbarViews {
                disableFocusRings(in: toolbarView)
            }

            if let responderView = window.firstResponder as? NSView,
               toolbarViews.contains(where: { responderView.isDescendant(of: $0) }) {
                window.makeFirstResponder(nil)
            }
        }

        private func collectToolbarViews(in root: NSView, into result: inout [NSView]) {
            if String(describing: type(of: root)) == "NSToolbarView" {
                result.append(root)
                return
            }
            for subview in root.subviews {
                collectToolbarViews(in: subview, into: &result)
            }
        }

        private func disableFocusRings(in root: NSView) {
            if root.focusRingType != .none {
                root.focusRingType = .none
            }
            if let control = root as? NSControl, let cell = control.cell, cell.focusRingType != .none {
                cell.focusRingType = .none
            }
            for subview in root.subviews {
                disableFocusRings(in: subview)
            }
        }
    }
}

// MARK: - Sync Settings Tab

struct SyncSettingsView: View {
    @EnvironmentObject var syncManager: SyncManager
    @State private var showingAddSheet = false
    @State private var showingAddAccountSheet = false
    @State private var selectedFolder: SyncFolder?
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Sync Folders")
                    .font(.headline)
                
                Spacer()
                
                Button {
                    showingAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(syncManager.availableRemotes.isEmpty)
                .help("Add a new sync folder")
                .pointingHandCursor()
            }
            
            if syncManager.folders.isEmpty {
                if syncManager.availableRemotes.isEmpty {
                    // No accounts at all
                    VStack(spacing: 20) {
                        Spacer()
                        
                        Image(systemName: "cloud.fill")
                            .font(.system(size: 60))
                            .foregroundStyle(.blue.gradient)
                        
                        Text("Welcome to GoogleDriveSync")
                            .font(.title2.bold())
                        
                        Text("Configure a cloud storage provider to start syncing folders.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                        
                        Button {
                            showingAddAccountSheet = true
                        } label: {
                            Label("Connect Account", systemImage: "link")
                                .font(.headline)
                                .padding(.horizontal, 24)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .pointingHandCursor()
                        
                        Text("This will open your browser to sign in to Google.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // Has accounts, no folders
                    ContentUnavailableView {
                        Label("No Folders", systemImage: "folder")
                    } description: {
                        Text("Add a folder to start syncing")
                    } actions: {
                        Button("Add Folder") {
                            showingAddSheet = true
                        }
                        .buttonStyle(.borderedProminent)
                        .pointingHandCursor()
                    }
                    .frame(maxHeight: .infinity)
                }
            } else {
                List(syncManager.folders) { folder in
                    FolderSettingsRow(folder: folder, onEdit: {
                        selectedFolder = folder
                    })
                }
                .listStyle(.inset)
            }
        }
        .padding()
        .sheet(isPresented: $showingAddSheet) {
            AddFolderSheet()
                .environmentObject(syncManager)
        }
        .sheet(isPresented: $showingAddAccountSheet) {
            AddAccountSheet()
                .environmentObject(syncManager)
        }
        .sheet(item: $selectedFolder) { folder in
            EditFolderSheet(folder: folder)
                .environmentObject(syncManager)
        }
    }
}

struct FolderSettingsRow: View {
    let folder: SyncFolder
    let onEdit: () -> Void
    @EnvironmentObject var syncManager: SyncManager
    
    @State private var showingErrorPopover = false
    
    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            // Status Icon
            Button {
                if folder.lastSyncStatus == .error {
                    showingErrorPopover = true
                }
            } label: {
                Group {
                    switch folder.lastSyncStatus {
                    case .idle:
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .foregroundStyle(.tertiary)
                    case .syncing:
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .foregroundStyle(.blue)
                    case .success:
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    case .error:
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }
                .font(.system(size: 16))
                .frame(width: 20)
            }
            .buttonStyle(.plain)
            .pointingHandCursor()
            .popover(isPresented: $showingErrorPopover) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Sync Failed")
                        .font(.headline)
                        .foregroundStyle(.red)
                    
                    if let error = folder.lastError {
                        ScrollView {
                            Text(error)
                                .font(.caption)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 200)
                    } else {
                        Text("Unknown error occurred.")
                            .font(.caption)
                    }
                }
                .padding()
                .frame(width: 300)
            }

            // Folder info (takes available space)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(folder.displayName)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)

                    Text(folder.syncMode == .bisync ? "Two-way" : "One-way")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.12))
                        .clipShape(Capsule())
                }

                Text(folder.localPath)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                
                Text(folder.fullRemotePath.trimmingCharacters(in: CharacterSet(charactersIn: ":")))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            
            Spacer(minLength: 8)
            
            // Controls (fixed width)
            HStack(spacing: 12) {
                Toggle("", isOn: Binding(
                    get: { folder.isEnabled },
                    set: { newValue in
                        var updated = folder
                        updated.isEnabled = newValue
                        syncManager.updateFolder(updated)
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                
                Button {
                    onEdit()
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
                
                Button {
                    syncManager.removeFolder(folder)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.05))
        .cornerRadius(8)
    }
}

// MARK: - Add Folder Sheet

struct AddFolderSheet: View {
    @EnvironmentObject var syncManager: SyncManager
    @Environment(\.dismiss) private var dismiss

    @State private var localPath: String = ""
    @State private var selectedRemote: RcloneRemote?
    @State private var remotePath: String = ""
    @State private var ignoredPatternsText: String = ""
    @State private var syncMode: SyncMode = .sync
    @State private var largeScan: LargeFolderScan?
    @State private var isScanningFolder = false
    @State private var approvedLargeFolder = false
    @State private var scanTask: Task<Void, Never>?
    
    var body: some View {
        VStack(spacing: 20) {
            Text("Add Sync Folder")
                .font(.headline)
            
            Form {
                Section {
                    HStack {
                        TextField("Local Folder", text: $localPath)
                            .textFieldStyle(.roundedBorder)
                        
                        Button("Browse...") {
                            selectFolder()
                        }
                        .pointingHandCursor()
                    }
                }
                
                Section {
                    Picker("Remote Account", selection: $selectedRemote) {
                        Text("Select...").tag(nil as RcloneRemote?)
                        ForEach(syncManager.availableRemotes) { remote in
                            Text(remote.displayName).tag(remote as RcloneRemote?)
                        }
                    }
                    
                    TextField("Destination Folder (optional)", text: $remotePath)
                        .textFieldStyle(.roundedBorder)
                    
                    Text("Leave empty to sync to the root.\nOr type a folder path (e.g. 'Backups/MyMac').")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                Section {
                    Toggle(
                        "Two-way sync",
                        isOn: Binding(
                            get: {
                                syncMode == .bisync
                            },
                            set: { enabled in
                                syncMode = enabled ? .bisync : .sync
                            }
                        )
                    )

                    Text(
                        syncMode == .bisync
                        ? "Changes on both the local and remote side are synchronized."
                        : "The remote folder is mirrored from the local folder."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)

                } header: {
                    Text("Sync Mode")
                }

                Section {
                    TextEditor(text: $ignoredPatternsText)
                        .frame(height: 80)
                        .font(.system(.body, design: .monospaced))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                        )
                    Text("Enter patterns to ignore (one per line). e.g., 'node_modules/**' or '.git/**'")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Ignored Files/Folders")
                }

                if isScanningFolder {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Checking folder size...")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let scan = largeScan, scan.requiresApproval {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("This folder is very large", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)

                            Text("It \(scan.summary)\(scan.heavyDirectories.isEmpty ? "" : " (found \(scan.heavyDirectories.joined(separator: ", ")))"). Syncing it could take hours or days.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)

                            Button("Add node_modules, .venv and venv to ignored patterns") {
                                appendLargeFolderExcludes(scan.heavyDirectories)
                            }
                            .controlSize(.small)

                            Toggle(
                                "I understand and want to sync this folder anyway",
                                isOn: $approvedLargeFolder
                            )
                        }
                    } header: {
                        Text("Large Folder Warning")
                    }
                }

                if let scan = largeScan, !scan.heavyDirectories.isEmpty, !scan.requiresApproval {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Heavy folders detected", systemImage: "folder.badge.minus")
                                .foregroundStyle(.orange)
                            Text("Found \(scan.heavyDirectories.joined(separator: ", ")). Ignoring them keeps syncs fast.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Add them to ignored patterns") {
                                appendLargeFolderExcludes(scan.heavyDirectories)
                            }
                            .controlSize(.small)
                        }
                    } header: {
                        Text("Suggested Exclusions")
                    }
                }
            }
            .formStyle(.grouped)
            
            HStack {
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .pointingHandCursor()
                
                Spacer()
                
                Button("Add") {
                    if let remote = selectedRemote {
                        let parsedPatterns = ignoredPatternsText
                            .components(separatedBy: .newlines)
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                            
                        let folder = SyncFolder(
                            localPath: localPath,
                            remoteName: remote.name,
                            remotePath: remotePath,
                            ignoredPatterns: parsedPatterns,
                            syncMode: syncMode,
                            largeFolderApproved: approvedLargeFolder
                        )
                        syncManager.folders.append(folder)
                        syncManager.saveFolders()
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(
                    localPath.isEmpty
                    || selectedRemote == nil
                    || (largeScan?.requiresApproval == true && !approvedLargeFolder)
                )
                .pointingHandCursor()
            }
        }
        .padding()
        .frame(width: 450, height: 450)
        .onChange(of: localPath) { _, _ in
            approvedLargeFolder = false
            scheduleLargeFolderScan()
        }
        .onChange(of: ignoredPatternsText) { _, _ in
            scheduleLargeFolderScan()
        }
    }

    private func selectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        
        if panel.runModal() == .OK, let url = panel.url {
            localPath = url.path
        }
    }

    private func scheduleLargeFolderScan() {
        scanTask?.cancel()
        guard !localPath.isEmpty else {
            largeScan = nil
            isScanningFolder = false
            return
        }
        isScanningFolder = true
        let path = localPath
        let patterns = ignoredPatternsText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        scanTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            let result = await syncManager.scanLargeFolder(path: path, ignoring: patterns)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if localPath == path {
                    largeScan = result
                    isScanningFolder = false
                }
            }
        }
    }

    private func appendLargeFolderExcludes(_ names: [String]) {
        let patterns = names.isEmpty
            ? ["node_modules", ".venv", "venv", "__pycache__", ".git", "Pods", "DerivedData", ".build"]
            : names
        var lines = ignoredPatternsText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        for pattern in patterns where !pattern.isEmpty && !lines.contains(pattern) {
            lines.append(pattern)
        }
        ignoredPatternsText = lines.filter { !$0.isEmpty }.joined(separator: "\n")
        approvedLargeFolder = false
        scheduleLargeFolderScan()
    }
}

// MARK: - Edit Folder Sheet

struct EditFolderSheet: View {
    let folder: SyncFolder
    @EnvironmentObject var syncManager: SyncManager
    @Environment(\.dismiss) private var dismiss

    @State private var localPath: String = ""
    @State private var selectedRemote: RcloneRemote?
    @State private var remotePath: String = ""
    @State private var ignoredPatternsText: String = ""
    @State private var syncMode: SyncMode = .sync
    @State private var largeScan: LargeFolderScan?
    @State private var isScanningFolder = false
    @State private var approvedLargeFolder = false
    @State private var scanTask: Task<Void, Never>?
    
    var body: some View {
        VStack(spacing: 20) {
            Text("Edit Sync Folder")
                .font(.headline)
            
            Form {
                Section {
                    HStack {
                        TextField("Local Folder", text: $localPath)
                            .textFieldStyle(.roundedBorder)
                        
                        Button("Browse...") {
                            selectFolder()
                        }
                        .pointingHandCursor()
                    }
                }
                
                Section {
                    Picker("Remote Account", selection: $selectedRemote) {
                        Text("Select...").tag(nil as RcloneRemote?)
                        ForEach(syncManager.availableRemotes) { remote in
                            Text(remote.displayName).tag(remote as RcloneRemote?)
                        }
                    }
                    
                    TextField("Remote Path", text: $remotePath)
                        .textFieldStyle(.roundedBorder)
                }

                Section {
                    Toggle(
                        "Two-way sync",
                        isOn: Binding(
                            get: {
                                syncMode == .bisync
                            },
                            set: { enabled in
                                syncMode = enabled ? .bisync : .sync
                            }
                        )
                    )

                    Text(
                        syncMode == .bisync
                        ? "Changes on both the local and remote side are synchronized."
                        : "The remote folder is mirrored from the local folder."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)

                } header: {
                    Text("Sync Mode")
                }
                
                Section {
                    TextEditor(text: $ignoredPatternsText)
                        .frame(height: 80)
                        .font(.system(.body, design: .monospaced))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                        )
                    Text("Enter patterns to ignore (one per line). e.g., 'node_modules/**' or '.git/**'")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Ignored Files/Folders")
                }

                if isScanningFolder {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Checking folder size...")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let scan = largeScan, scan.requiresApproval {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("This folder is very large", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)

                            Text("It \(scan.summary)\(scan.heavyDirectories.isEmpty ? "" : " (found \(scan.heavyDirectories.joined(separator: ", ")))"). Syncing it could take hours or days.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)

                            Button("Add node_modules, .venv and venv to ignored patterns") {
                                appendLargeFolderExcludes(scan.heavyDirectories)
                            }
                            .controlSize(.small)

                            Toggle(
                                "I understand and want to sync this folder anyway",
                                isOn: $approvedLargeFolder
                            )
                        }
                    } header: {
                        Text("Large Folder Warning")
                    }
                }

                if let scan = largeScan, !scan.heavyDirectories.isEmpty, !scan.requiresApproval {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Heavy folders detected", systemImage: "folder.badge.minus")
                                .foregroundStyle(.orange)
                            Text("Found \(scan.heavyDirectories.joined(separator: ", ")). Ignoring them keeps syncs fast.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Add them to ignored patterns") {
                                appendLargeFolderExcludes(scan.heavyDirectories)
                            }
                            .controlSize(.small)
                        }
                    } header: {
                        Text("Suggested Exclusions")
                    }
                }
            }
            .formStyle(.grouped)
            
            HStack {
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .pointingHandCursor()
                
                Spacer()
                
                Button("Save") {
                    if let remote = selectedRemote {
                        var updated = folder
                        updated.localPath = localPath
                        updated.remoteName = remote.name
                        updated.remotePath = remotePath
                        updated.syncMode = syncMode
                        
                        updated.ignoredPatterns = ignoredPatternsText
                            .components(separatedBy: .newlines)
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }

                        updated.largeFolderApproved =
                            (folder.localPath == localPath && folder.largeFolderApproved)
                            || approvedLargeFolder

                        syncManager.updateFolder(updated)
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(
                    localPath.isEmpty
                    || selectedRemote == nil
                    || (largeScan?.requiresApproval == true && !approvedLargeFolder)
                )
                .pointingHandCursor()
            }
        }
        .padding()
        .frame(width: 450, height: 450)
        .onAppear {
            localPath = folder.localPath
            remotePath = folder.remotePath
            selectedRemote = syncManager.availableRemotes.first { $0.name == folder.remoteName }
            ignoredPatternsText = folder.ignoredPatterns.joined(separator: "\n")
            syncMode = folder.syncMode
            approvedLargeFolder = folder.largeFolderApproved
            if !folder.largeFolderApproved {
                scheduleLargeFolderScan()
            }
        }
        .onChange(of: localPath) { _, _ in
            approvedLargeFolder = false
            scheduleLargeFolderScan()
        }
        .onChange(of: ignoredPatternsText) { _, _ in
            scheduleLargeFolderScan()
        }
    }

    private func selectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false

        if panel.runModal() == .OK, let url = panel.url {
            localPath = url.path
        }
    }

    private func scheduleLargeFolderScan() {
        scanTask?.cancel()
        guard !localPath.isEmpty else {
            largeScan = nil
            isScanningFolder = false
            return
        }
        isScanningFolder = true
        let path = localPath
        let patterns = ignoredPatternsText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        scanTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            let result = await syncManager.scanLargeFolder(path: path, ignoring: patterns)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if localPath == path {
                    largeScan = result
                    isScanningFolder = false
                }
            }
        }
    }

    private func appendLargeFolderExcludes(_ names: [String]) {
        let patterns = names.isEmpty
            ? ["node_modules", ".venv", "venv", "__pycache__", ".git", "Pods", "DerivedData", ".build"]
            : names
        var lines = ignoredPatternsText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        for pattern in patterns where !pattern.isEmpty && !lines.contains(pattern) {
            lines.append(pattern)
        }
        ignoredPatternsText = lines.filter { !$0.isEmpty }.joined(separator: "\n")
        approvedLargeFolder = false
        scheduleLargeFolderScan()
    }
}

// MARK: - Accounts Tab

struct AccountsSettingsView: View {
    @EnvironmentObject var syncManager: SyncManager
    @State private var showingAddAccountSheet = false
    @State private var showingRenameSheet = false
    @State private var accountToRename: RcloneRemote?
    @State private var reconnectRemote: String?
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Connected Accounts")
                .font(.headline)
            
            if syncManager.availableRemotes.isEmpty {
                VStack(spacing: 16) {
                    Spacer()
                    
                    Image(systemName: "cloud.fill")
                        .font(.system(size: 50))
                        .foregroundStyle(.blue)
                    
                    Text("No accounts connected")
                        .font(.title3)
                    
                    Button {
                        showingAddAccountSheet = true
                    } label: {
                        Label("Connect Account", systemImage: "link")
                    }
                    .buttonStyle(.borderedProminent)
                    .pointingHandCursor()
                    
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(syncManager.availableRemotes) { remote in
                    HStack {
                        Image(systemName: syncManager.accountsNeedingReconnect.contains(remote.name)
                              ? "exclamationmark.circle.fill"
                              : "checkmark.circle.fill")
                            .foregroundStyle(syncManager.accountsNeedingReconnect.contains(remote.name)
                                             ? Color.orange
                                             : Color.green)
                        
                        VStack(alignment: .leading) {
                            Text(remote.name)
                                .font(.body)
                            Text(remote.type)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                        
                        if syncManager.accountsNeedingReconnect.contains(remote.name) {
                            Button("Reconnect") {
                                reconnectRemote = remote.name
                            }
                            .controlSize(.small)
                            .pointingHandCursor()
                            
                            Text("Sign-in expired")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else {
                            Text("Connected")
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    }
                    .padding(.vertical, 4)
                    .contextMenu {
                        Button {
                            reconnectRemote = remote.name
                        } label: {
                            Label("Reconnect...", systemImage: "arrow.triangle.2.circlepath")
                        }
                        
                        Divider()
                        
                        Button {
                            accountToRename = remote
                            showingRenameSheet = true
                        } label: {
                            Label("Rename...", systemImage: "pencil")
                        }
                        
                        Divider()
                        
                        Button(role: .destructive) {
                            Task {
                                await syncManager.deleteRemote(name: remote.name)
                            }
                        } label: {
                            Label("Remove Account", systemImage: "trash")
                        }
                    }
                }
                .listStyle(.inset)
                
                Divider()
                
                HStack {
                    Button {
                        showingAddAccountSheet = true
                    } label: {
                        Label("Add Another Account", systemImage: "plus")
                    }
                    .pointingHandCursor()
                    
                    Spacer()
                    
                    Button("Refresh") {
                        Task {
                            await syncManager.refreshRemotes()
                        }
                    }
                    .pointingHandCursor()
                }
            }
        }
        .padding()
        .sheet(isPresented: $showingAddAccountSheet) {
            AddAccountSheet()
                .environmentObject(syncManager)
        }
        .sheet(isPresented: $showingRenameSheet) {
            if let remote = accountToRename {
                RenameAccountSheet(currentName: remote.name)
                    .environmentObject(syncManager)
            }
        }
        .sheet(isPresented: Binding(
            get: { reconnectRemote != nil },
            set: { presented in
                if !presented { reconnectRemote = nil }
            }
        )) {
            if let remote = reconnectRemote {
                AddAccountSheet(mode: .reconnect(remote: remote))
                    .environmentObject(syncManager)
            }
        }
        .onAppear {
            Task {
                await syncManager.refreshRemotes()
            }
            openPendingReconnect()
        }
        .onChange(of: syncManager.requestedReconnectRemote) { _, remote in
            if remote != nil {
                openPendingReconnect()
            }
        }
    }
    
    private func openPendingReconnect() {
        guard let remote = syncManager.takeReconnectRequest() else { return }
        reconnectRemote = remote
    }
}

// MARK: - Rename Account Sheet

struct RenameAccountSheet: View {
    @EnvironmentObject var syncManager: SyncManager
    @Environment(\.dismiss) private var dismiss
    
    let currentName: String
    @State private var newName: String = ""
    @State private var isProcessing = false
    @State private var errorMessage: String?
    
    var body: some View {
        VStack(spacing: 20) {
            Text("Rename Account")
                .font(.headline)
            
            VStack(alignment: .leading, spacing: 8) {
                Text("Current name: \(currentName)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                
                TextField("New name", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 280)
            }
            
            if let error = errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            
            HStack(spacing: 16) {
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .pointingHandCursor()
                
                Button {
                    renameAccount()
                } label: {
                    if isProcessing {
                        ProgressView()
                            .controlSize(.small)
                            .padding(.horizontal)
                    } else {
                        Text("Rename")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(sanitizedName.isEmpty || sanitizedName == currentName || isProcessing)
                .keyboardShortcut(.defaultAction)
                .pointingHandCursor()
            }
        }
        .padding(30)
        .frame(width: 350)
        .onAppear {
            newName = currentName
        }
    }
    
    private func renameAccount() {
        isProcessing = true
        errorMessage = nil
        
        Task {
            let success = await syncManager.renameRemote(from: currentName, to: sanitizedName)
            
            if success {
                dismiss()
            } else {
                errorMessage = "Failed to rename account"
                isProcessing = false
            }
        }
    }
    
    private var sanitizedName: String {
        let trimmed = newName.trimmingCharacters(in: .whitespaces)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_@.-"))
        return String(trimmed.unicodeScalars.filter { allowed.contains($0) })
            .replacingOccurrences(of: " ", with: "_")
    }
}

// MARK: - General Tab

struct GeneralSettingsView: View {
    @EnvironmentObject var syncManager: SyncManager
    @EnvironmentObject var updater: UpdaterController

    var body: some View {
        Form {
            Section {
                Picker("Sync Interval", selection: $syncManager.settings.syncInterval) {
                    ForEach(SyncInterval.allCases, id: \.self) { interval in
                        Text(interval.displayName).tag(interval)
                    }
                }
                
                // Show time picker only when "Once a Day" is selected
                if case .daily = syncManager.settings.syncInterval {
                    DatePicker(
                        "Sync Time",
                        selection: $syncManager.settings.dailySyncTime,
                        displayedComponents: .hourAndMinute
                    )
                }
                
                Toggle("Sync when app launches", isOn: $syncManager.settings.syncOnLaunch)

                Toggle("Pause automatic syncs", isOn: $syncManager.settings.pauseScheduledSyncs)
                Toggle("Pause automatic syncs on battery", isOn: $syncManager.settings.pauseOnBattery)
            } header: {
                Text("Sync Schedule")
            }
            
            Section {
                Toggle("Show notifications after sync", isOn: $syncManager.settings.showNotifications)
                
                Toggle("Notify on Error", isOn: $syncManager.settings.notifyOnError)
                
                Toggle("Launch at login", isOn: $syncManager.settings.launchAtLogin)
            } header: {
                Text("App Behavior")
            }

            Section {
                Toggle("Limit bandwidth", isOn: $syncManager.settings.bandwidthLimitEnabled)
                if syncManager.settings.bandwidthLimitEnabled {
                    Stepper(
                        "Maximum \(syncManager.settings.bandwidthLimitMBps) MB/s",
                        value: $syncManager.settings.bandwidthLimitMBps,
                        in: 1...1000
                    )
                }

                Toggle("Guard bulk deletions", isOn: $syncManager.settings.deleteGuardEnabled)
                if syncManager.settings.deleteGuardEnabled {
                    Stepper(
                        "Maximum deletions per sync: \(syncManager.settings.deleteThreshold)",
                        value: $syncManager.settings.deleteThreshold,
                        in: 1...10000
                    )
                }
            } header: {
                Text("Limits")
            }

            Section {
                Toggle(
                    "Automatically check for updates",
                    isOn: Binding(
                        get: { syncManager.settings.checkUpdatesAutomatically },
                        set: { newValue in
                            syncManager.settings.checkUpdatesAutomatically = newValue
                            syncManager.saveSettings()
                            updater.updater.automaticallyChecksForUpdates = newValue
                        }
                    )
                )

                Button {
                    updater.checkForUpdates()
                } label: {
                    Text("Check for Updates")
                }
                .pointingHandCursor()

                HStack {
                    Text("Version")
                    Spacer()
                    Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")")
                        .foregroundStyle(.secondary)
                }
                
            } header: {
                Text("About")
            }
            
            Section {
                HStack(spacing: 0) {
                    supportButton(
                        title: "GitHub",
                        systemImage: "chevron.left.forwardslash.chevron.right",
                        iconColor: .primary,
                        urlString: "https://github.com/dhdtech/GoogleDriveSync"
                    )

                    Divider()
                        .frame(height: 18)

                    supportButton(
                        title: "Donate",
                        systemImage: "heart.fill",
                        iconColor: .pink,
                        urlString: "https://ko-fi.com/saihgupr"
                    )
                }
            } header: {
                Text("Support")
            }
        }
        .formStyle(.grouped)
        .padding()
        .onChange(of: syncManager.settings) { _, _ in
            syncManager.saveSettings()
        }
    }

    private func supportButton(
        title: String,
        systemImage: String,
        iconColor: Color,
        urlString: String
    ) -> some View {
        Button {
            if let url = URL(string: urlString) {
                NSWorkspace.shared.open(url)
            }
        } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: systemImage)
                    .foregroundStyle(iconColor)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
    }
}
