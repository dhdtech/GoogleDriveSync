import Foundation

enum BisyncMode: Equatable {
    case normal
    case initial
    case resync
}

enum RcloneOperation: Equatable {
    case sync(dryRun: Bool)
    case bisync(mode: BisyncMode, dryRun: Bool)
}

enum RcloneArguments {
    static let transfers = 10
    static let checkers = 16
    static let driveChunkSize = "32M"

    static func build(
        operation: RcloneOperation,
        source: String,
        destination: String,
        ignoredPatterns: [String],
        logFile: String?,
        supportsJSONLog: Bool,
        isDrive: Bool,
        bandwidthLimit: String? = nil,
        maxDeletes: Int? = nil
    ) -> [String] {
        var arguments: [String]
        var dryRun = false

        switch operation {
        case .sync(let isDryRun):
            dryRun = isDryRun
            arguments = ["sync", source, destination, "--progress", "--stats-one-line"]

        case .bisync(let mode, let isDryRun):
            dryRun = isDryRun
            arguments = [
                "bisync", source, destination,
                "--progress", "--stats-one-line",
                "--resilient", "--recover",
                "--max-lock", "2m",
                "--conflict-resolve", "newer",
            ]
            if mode == .initial || mode == .resync {
                arguments += ["--resync", "--resync-mode", "newer"]
            }
        }

        arguments += ["--transfers", String(transfers)]
        arguments += ["--checkers", String(checkers)]

        if isDrive {
            arguments += ["--drive-chunk-size", driveChunkSize]
        }

        if let bandwidthLimit {
            arguments += ["--bwlimit", bandwidthLimit]
        }

        if let maxDeletes, !dryRun {
            arguments += ["--max-delete", String(maxDeletes)]
        }

        if supportsJSONLog, let logFile {
            arguments += ["--use-json-log", "-v", "--log-file", logFile]
        }

        for pattern in ignoredPatterns {
            let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !trimmed.hasPrefix("#") {
                arguments += ["--exclude", trimmed]
            }
        }

        if dryRun {
            arguments.append("--dry-run")
        }

        return arguments
    }
}
