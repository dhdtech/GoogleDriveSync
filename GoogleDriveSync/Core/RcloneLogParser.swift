import Foundation

enum RcloneLogParser {
    private struct Line: Decodable {
        let level: String?
        let msg: String?
        let object: String?
        let size: Int64?
        let skipped: String?
        let stats: Stats?
    }

    private struct Stats: Decodable {
        let bytes: Int64?
        let transfers: Int?
        let deletes: Int?
        let errors: Int?
    }

    static func parse(_ text: String) -> ParsedLog {
        var parsed = ParsedLog()
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let data = rawLine.data(using: .utf8),
                  let line = try? JSONDecoder().decode(Line.self, from: data) else {
                continue
            }
            apply(line, to: &parsed)
        }
        return parsed
    }

    private static func apply(_ line: Line, to parsed: inout ParsedLog) {
        if let stats = line.stats {
            parsed.bytes = max(parsed.bytes, stats.bytes ?? 0)
            parsed.transfers = max(parsed.transfers, stats.transfers ?? 0)
            parsed.deletes = max(parsed.deletes, stats.deletes ?? 0)
            parsed.errors = max(parsed.errors, stats.errors ?? 0)
        }

        guard let msg = line.msg else { return }

        if let skipped = line.skipped, let object = line.object {
            let action: SyncFileAction
            switch skipped {
            case "copy": action = .pendingUpload
            case "delete": action = .pendingDelete
            case "move", "rename": action = .pendingRename
            default: return
            }
            parsed.events.append(
                SyncFileEvent(path: object, action: action, size: line.size, message: nil)
            )
            return
        }

        if line.level == "error", let object = line.object {
            parsed.errors += 1
            parsed.events.append(
                SyncFileEvent(path: object, action: .failed, size: line.size, message: msg)
            )
            return
        }

        if msg.hasPrefix("Failed to sync with") {
            parsed.errorSummary = msg
            return
        }

        if (line.level == "error" || line.level == "critical"), line.object == nil {
            if parsed.errorSummary == nil {
                parsed.errorSummary = msg
            }
            return
        }

        guard let object = line.object else { return }

        if msg.hasPrefix("Copied") {
            parsed.transfers += 1
            parsed.events.append(
                SyncFileEvent(path: object, action: .copied, size: line.size, message: nil)
            )
        } else if msg.hasPrefix("Deleted") {
            parsed.deletes += 1
            parsed.events.append(
                SyncFileEvent(path: object, action: .deleted, size: line.size, message: nil)
            )
        } else if msg.hasPrefix("Renamed") || msg.hasPrefix("Moved") {
            parsed.events.append(
                SyncFileEvent(path: object, action: .renamed, size: line.size, message: nil)
            )
        }
    }
}
