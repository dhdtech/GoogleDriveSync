import Foundation

enum SyncTrigger: String, Codable, CaseIterable, Sendable {
    case scheduled, manual, retry, check
}

enum SyncOutcome: String, Codable, CaseIterable, Sendable {
    case success, failed, cancelled, checkComplete
}

enum SyncFileAction: String, Codable, CaseIterable, Sendable {
    case copied, deleted, renamed, failed
    case pendingUpload, pendingDelete, pendingRename
}

struct SyncFileEvent: Codable, Equatable, Sendable, Identifiable {
    let path: String
    let action: SyncFileAction
    let size: Int64?
    let message: String?

    var id: String {
        "\(action.rawValue)|\(path)|\(message ?? "")|\(size ?? 0)"
    }
}

struct SyncRunSummary: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let folderID: UUID
    let folderName: String
    let startedAt: Date
    let finishedAt: Date
    let trigger: SyncTrigger
    let attempt: Int
    let outcome: SyncOutcome
    let filesTransferred: Int
    let bytesTransferred: Int64
    let errorSummary: String?
    let hasDetails: Bool
    let logFile: String?
}

enum HistoryFilter: String, CaseIterable, Hashable, Sendable {
    case all, failed, changes
}

struct ParsedLog: Equatable, Sendable {
    var events: [SyncFileEvent] = []
    var bytes: Int64 = 0
    var transfers: Int = 0
    var deletes: Int = 0
    var errors: Int = 0
    var errorSummary: String?

    var hasMeaningfulEvents: Bool {
        !events.isEmpty || errorSummary != nil
    }
}
