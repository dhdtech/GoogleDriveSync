import Foundation

struct LargeFolderScan: Equatable, Sendable {
    let fileCount: Int
    let exceededThreshold: Bool
    let heavyDirectories: [String]
    let timedOut: Bool

    var requiresApproval: Bool { exceededThreshold || timedOut }

    var summary: String {
        if timedOut {
            return "contains too many files to count quickly"
        }
        return "contains at least \(fileCount.formatted()) files"
    }
}

enum LargeFolderGuard {
    static let threshold = 10_000
    static let timeLimit: TimeInterval = 3
    static let heavyDirectoryNames: Set<String> = [
        "node_modules", ".venv", "venv", "site-packages",
        "__pycache__", ".git", "Pods", "DerivedData", ".build",
    ]

    static func ignoredDirectoryNames(from patterns: [String]) -> Set<String> {
        Set(patterns.compactMap { raw in
            var pattern = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pattern.isEmpty, !pattern.hasPrefix("#") else { return nil }
            if pattern.hasSuffix("/**") {
                pattern = String(pattern.dropLast(3))
            } else if pattern.hasSuffix("/") {
                pattern = String(pattern.dropLast())
            }
            return pattern.contains("/") ? nil : pattern
        })
    }

    static func scan(
        path: String,
        ignoring patterns: [String] = [],
        threshold: Int = threshold,
        timeLimit: TimeInterval = timeLimit
    ) -> LargeFolderScan {
        let empty = LargeFolderScan(
            fileCount: 0, exceededThreshold: false,
            heavyDirectories: [], timedOut: false
        )
        guard FileManager.default.fileExists(atPath: path) else { return empty }

        let root = URL(fileURLWithPath: path, isDirectory: true)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else {
            return empty
        }

        let ignored = ignoredDirectoryNames(from: patterns)
        let deadline = Date().addingTimeInterval(timeLimit)
        var count = 0
        var heavy = Set<String>()
        var timedOut = false

        for case let url as URL in enumerator {
            if Date() >= deadline {
                timedOut = true
                break
            }

            let values = try? url.resourceValues(forKeys: keys)
            let name = url.lastPathComponent

            if values?.isDirectory == true {
                if ignored.contains(name) {
                    enumerator.skipDescendants()
                    continue
                }
                if heavyDirectoryNames.contains(name) {
                    heavy.insert(name)
                }
                continue
            }

            if values?.isRegularFile == true {
                count += 1
                if count >= threshold { break }
            }
        }

        return LargeFolderScan(
            fileCount: count,
            exceededThreshold: count >= threshold,
            heavyDirectories: heavy.sorted(),
            timedOut: timedOut
        )
    }
}
