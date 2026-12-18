import Foundation

/// Supplies the rclone config encryption password to child processes via
/// `RCLONE_CONFIG_PASS`, reading it from the macOS Keychain.
///
/// The password is cached in memory for the lifetime of the process and is
/// never logged or placed in a command line.
public enum RcloneConfigPassword {
    public static let keychainService = "rclone-config"
    public static let environmentKey = "RCLONE_CONFIG_PASS"
    public static let keychainPath = "/usr/bin/security"

    private static let cacheLock = NSLock()
    /// `nil` means "not loaded yet"; `.some(nil)` means "loaded, not found".
    private static var cachedValue: String??

    /// Returns the cached config password, loading it from the Keychain once.
    public static func current() -> String? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let cachedValue {
            return cachedValue
        }
        let value = loadFromKeychain()
        cachedValue = value
        return value
    }

    /// Clears the in-memory cache (used by tests).
    public static func resetCache() {
        cacheLock.lock()
        cachedValue = nil
        cacheLock.unlock()
    }

    /// Reads `service=rclone-config`, `account=$USER` from the login Keychain
    /// through `/usr/bin/security find-generic-password -w`.
    static func loadFromKeychain(
        account: String = NSUserName(),
        warn: (String) -> Void = { print($0) }
    ) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: keychainPath)
        process.arguments = [
            "find-generic-password",
            "-a", account,
            "-s", keychainService,
            "-w",
        ]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
            let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            _ = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            guard process.terminationStatus == 0 else {
                warn("Warning: rclone config password not in Keychain (service \(keychainService), account \(account)); continuing without \(environmentKey).")
                return nil
            }

            let password = (String(data: data, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !password.isEmpty else {
                warn("Warning: rclone config password in Keychain (service \(keychainService), account \(account)) is empty; continuing without \(environmentKey).")
                return nil
            }
            return password
        } catch {
            warn("Warning: could not read rclone config password from Keychain: \(error.localizedDescription); continuing without \(environmentKey).")
            return nil
        }
    }

    /// Builds the child environment: starts from `base`, applies `overrides`,
    /// then sets `RCLONE_CONFIG_PASS` when a password is available.
    public static func environment(
        base: [String: String],
        overrides: [String: String] = [:],
        password: String?
    ) -> [String: String] {
        var env = base
        for (key, value) in overrides {
            env[key] = value
        }
        if let password, !password.isEmpty {
            env[environmentKey] = password
        }
        return env
    }
}
