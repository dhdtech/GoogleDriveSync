import Foundation

actor SyncHistoryStore {
    struct Configuration: Sendable {
        var maxSummaries: Int = 5_000
        var maxAge: TimeInterval = 7 * 24 * 60 * 60
        var maxLogBytes: Int64 = 200 * 1024 * 1024
    }

    nonisolated let baseDirectory: URL
    nonisolated let historyDirectory: URL
    nonisolated let logsDirectory: URL

    private let detailsDirectory: URL
    private let runsFile: URL
    private let fileManager: FileManager
    private let now: () -> Date
    private let configuration: Configuration

    init(
        baseDirectory: URL? = nil,
        configuration: Configuration = Configuration(),
        fileManager: FileManager = .default,
        now: @escaping () -> Date = Date.init
    ) {
        let root = baseDirectory ?? Self.defaultBaseDirectory(fileManager: fileManager)
        self.baseDirectory = root
        self.historyDirectory = root.appendingPathComponent("History", isDirectory: true)
        self.logsDirectory = root.appendingPathComponent("Logs", isDirectory: true)
        self.detailsDirectory = self.historyDirectory.appendingPathComponent("details", isDirectory: true)
        self.runsFile = self.historyDirectory.appendingPathComponent("runs.jsonl")
        self.fileManager = fileManager
        self.now = now
        self.configuration = configuration
    }

    private static func defaultBaseDirectory(fileManager: FileManager) -> URL {
        let appSupport = fileManager
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first
            ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("GoogleDriveSync", isDirectory: true)
    }

    nonisolated func logURL(for runID: UUID) -> URL? {
        let url = logsDirectory.appendingPathComponent("\(runID.uuidString).log")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func record(
        _ summary: SyncRunSummary,
        events: [SyncFileEvent],
        rawLogText: String?
    ) throws {
        try ensureDirectories()

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var line = try encoder.encode(summary)
        line.append(0x0A)

        if fileManager.fileExists(atPath: runsFile.path) {
            let handle = try FileHandle(forWritingTo: runsFile)
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
            try handle.close()
        } else {
            try line.write(to: runsFile)
        }

        if !events.isEmpty {
            let details = DetailsFile(events: events)
            let detailsURL = detailsDirectory
                .appendingPathComponent("\(summary.id.uuidString).json")
            try encoder.encode(details).write(to: detailsURL, options: .atomic)
        }

        if !events.isEmpty || summary.outcome == .failed {
            if let rawLogText, !rawLogText.isEmpty {
                let logURL = logsDirectory
                    .appendingPathComponent("\(summary.id.uuidString).log")
                try rawLogText.write(to: logURL, atomically: true, encoding: .utf8)
            }
        } else {
            let logURL = logsDirectory
                .appendingPathComponent("\(summary.id.uuidString).log")
            try? fileManager.removeItem(at: logURL)
        }

        try prune()
    }

    func recent(limit: Int, filter: HistoryFilter = .all) throws -> [SyncRunSummary] {
        let summaries = try readSummaries()
        let filtered = summaries.filter { summary in
            switch filter {
            case .all: return true
            case .failed: return summary.outcome == .failed
            case .changes: return summary.hasDetails
            }
        }
        return Array(filtered.suffix(limit).reversed())
    }

    func details(for runID: UUID) throws -> [SyncFileEvent] {
        let url = detailsDirectory.appendingPathComponent("\(runID.uuidString).json")
        guard fileManager.fileExists(atPath: url.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(DetailsFile.self, from: Data(contentsOf: url)).events
    }

    func pruneIfNeeded() throws {
        try prune()
    }

    private struct DetailsFile: Codable {
        let events: [SyncFileEvent]
    }

    private func ensureDirectories() throws {
        try fileManager.createDirectory(at: historyDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: detailsDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: logsDirectory, withIntermediateDirectories: true)
    }

    private func readSummaries() throws -> [SyncRunSummary] {
        guard fileManager.fileExists(atPath: runsFile.path) else { return [] }
        let data = try Data(contentsOf: runsFile)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data
            .split(separator: 0x0A)
            .compactMap { try? decoder.decode(SyncRunSummary.self, from: Data($0)) }
    }

    private func prune() throws {
        try ensureDirectories()
        let all = try readSummaries()
        let cutoff = now().addingTimeInterval(-configuration.maxAge)
        var kept = all.filter { $0.finishedAt >= cutoff }
        if kept.count > configuration.maxSummaries {
            kept = Array(kept.suffix(configuration.maxSummaries))
        }

        if kept.count != all.count {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            var data = Data()
            for summary in kept {
                data.append(try encoder.encode(summary))
                data.append(0x0A)
            }
            try data.write(to: runsFile, options: .atomic)
        }

        let keptIDs = Set(kept.map { $0.id.uuidString })

        let detailFiles = (try? fileManager.contentsOfDirectory(
            at: detailsDirectory,
            includingPropertiesForKeys: nil
        )) ?? []
        for url in detailFiles {
            let id = url.deletingPathExtension().lastPathComponent
            if !keptIDs.contains(id) {
                try? fileManager.removeItem(at: url)
            }
        }

        let runDates = Dictionary(
            uniqueKeysWithValues: kept.map { ($0.id.uuidString, $0.finishedAt) }
        )
        let logFiles = (try? fileManager.contentsOfDirectory(
            at: logsDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []
        var keptLogs: [(url: URL, size: Int64, date: Date)] = []
        for url in logFiles {
            let id = url.deletingPathExtension().lastPathComponent
            if !keptIDs.contains(id) {
                try? fileManager.removeItem(at: url)
                continue
            }
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            keptLogs.append((
                url,
                Int64(values?.fileSize ?? 0),
                runDates[id] ?? .distantPast
            ))
        }

        var total = keptLogs.reduce(Int64(0)) { $0 + $1.size }
        for log in keptLogs.sorted(by: { $0.date < $1.date }) where total > configuration.maxLogBytes {
            try? fileManager.removeItem(at: log.url)
            total -= log.size
        }
    }
}
