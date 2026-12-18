//
//  ProcessRunner.swift
//  DriveSync
//
//  Created by saihgupr on 2024-12-11.
//

import Foundation
#if canImport(DriveSyncCore)
import DriveSyncCore
#endif

struct ProcessResult {
    let stdout: String
    let stderr: String
    let exitCode: Int32
    let wasCancelled: Bool
    let timedOut: Bool
    
    var isSuccess: Bool { exitCode == 0 && !wasCancelled && !timedOut }
    
    init(stdout: String, stderr: String, exitCode: Int32, wasCancelled: Bool = false, timedOut: Bool = false) {
        self.stdout = stdout
        self.stderr = stderr
        self.exitCode = exitCode
        self.wasCancelled = wasCancelled
        self.timedOut = timedOut
    }
}

/// A handle to a running process that lets another task terminate it
/// without going through the shared "current sync" slot.
final class ProcessHandle: @unchecked Sendable {
    private let process: Process
    private let lock = NSLock()
    private var terminated = false
    
    fileprivate init(process: Process) {
        self.process = process
    }
    
    /// True once `terminate()` has been called (by the user or a timeout).
    var wasTerminated: Bool {
        lock.lock(); defer { lock.unlock() }
        return terminated
    }
    
    func terminate() {
        lock.lock()
        terminated = true
        lock.unlock()
        if process.isRunning {
            process.terminate()
        }
    }
}

actor ProcessRunner {
    static let shared = ProcessRunner()

    private var currentProcess: Process?
    private let configPasswordProvider: @Sendable () -> String?

    private init() {
        configPasswordProvider = { RcloneConfigPassword.current() }
    }

    /// Test hook: lets tests supply the rclone config password without
    /// touching the Keychain.
    init(configPasswordProvider: @escaping @Sendable () -> String?) {
        self.configPasswordProvider = configPasswordProvider
    }

    private func childEnvironment(overrides: [String: String]? = nil) -> [String: String] {
        RcloneConfigPassword.environment(
            base: ProcessInfo.processInfo.environment,
            overrides: overrides ?? [:],
            password: configPasswordProvider()
        )
    }
    
    /// Terminate the currently running process
    func terminateCurrentProcess() {
        if let process = currentProcess, process.isRunning {
            process.terminate()
        }
    }
    
    func run(
        _ executablePath: String,
        arguments: [String] = [],
        environment: [String: String]? = nil,
        currentDirectory: String? = nil
    ) async throws -> ProcessResult {
        let processEnvironment = childEnvironment(overrides: environment)
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = arguments
                process.environment = processEnvironment

                if let dir = currentDirectory {
                    process.currentDirectoryURL = URL(fileURLWithPath: dir)
                }
                
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                
                do {
                    try process.run()

                    // Drain both pipes while the child runs. Calling
                    // waitUntilExit() before reading deadlocks as soon as the
                    // child writes more than the pipe buffer, which is exactly
                    // what `rclone help flags` does.
                    let ioGroup = DispatchGroup()
                    var stdoutData = Data()
                    var stderrData = Data()

                    ioGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                        ioGroup.leave()
                    }
                    ioGroup.enter()
                    DispatchQueue.global(qos: .utility).async {
                        stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                        ioGroup.leave()
                    }

                    process.waitUntilExit()
                    ioGroup.wait()

                    let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
                    let stderr = String(data: stderrData, encoding: .utf8) ?? ""
                    
                    let result = ProcessResult(
                        stdout: stdout.trimmingCharacters(in: .whitespacesAndNewlines),
                        stderr: stderr.trimmingCharacters(in: .whitespacesAndNewlines),
                        exitCode: process.terminationStatus
                    )
                    
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
    
    /// Run a command with real-time output streaming (cancellable)
    func runWithProgress(
        _ executablePath: String,
        arguments: [String] = [],
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws -> ProcessResult {
        let processEnvironment = childEnvironment()
        // Create the process
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.environment = processEnvironment

        // Store reference for cancellation
        currentProcess = process
        
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                
                var allStdout = ""
                var allStderr = ""
                
                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    if let str = String(data: data, encoding: .utf8), !str.isEmpty {
                        allStdout += str
                        onOutput(str)
                    }
                }
                
                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let data = handle.availableData
                    if let str = String(data: data, encoding: .utf8), !str.isEmpty {
                        allStderr += str
                    }
                }
                
                do {
                    try process.run()
                    process.waitUntilExit()
                    
                    // Clean up handlers
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    
                    // Check if it was terminated (cancelled)
                    let wasCancelled = process.terminationReason == .uncaughtSignal
                    
                    let result = ProcessResult(
                        stdout: allStdout.trimmingCharacters(in: .whitespacesAndNewlines),
                        stderr: allStderr.trimmingCharacters(in: .whitespacesAndNewlines),
                        exitCode: process.terminationStatus,
                        wasCancelled: wasCancelled
                    )
                    
                    // Clear current process reference
                    Task {
                        await self?.clearCurrentProcess()
                    }
                    
                    continuation.resume(returning: result)
                } catch {
                    Task {
                        await self?.clearCurrentProcess()
                    }
                    continuation.resume(throwing: error)
                }
            }
        }
    }
    
    /// Run a long-lived interactive command (such as `rclone authorize`) that
    /// streams stdout and stderr as they arrive, can be terminated through the
    /// `ProcessHandle` passed to `onStart`, and gives up after `timeout`.
    ///
    /// Unlike `runWithProgress`, this does not touch the shared "current sync"
    /// process slot, so cancelling an authorization never kills a running sync
    /// and vice versa.
    func runStreaming(
        _ executablePath: String,
        arguments: [String] = [],
        timeout: TimeInterval? = nil,
        onStart: (@Sendable (ProcessHandle) -> Void)? = nil,
        onStdout: (@Sendable (String) -> Void)? = nil,
        onStderr: (@Sendable (String) -> Void)? = nil
    ) async throws -> ProcessResult {
        let processEnvironment = childEnvironment()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.environment = processEnvironment
        let handle = ProcessHandle(process: process)
        
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                
                let outputLock = NSLock()
                var allStdout = ""
                var allStderr = ""
                
                stdoutPipe.fileHandleForReading.readabilityHandler = { fileHandle in
                    let data = fileHandle.availableData
                    guard let str = String(data: data, encoding: .utf8), !str.isEmpty else { return }
                    outputLock.lock(); allStdout += str; outputLock.unlock()
                    onStdout?(str)
                }
                
                stderrPipe.fileHandleForReading.readabilityHandler = { fileHandle in
                    let data = fileHandle.availableData
                    guard let str = String(data: data, encoding: .utf8), !str.isEmpty else { return }
                    outputLock.lock(); allStderr += str; outputLock.unlock()
                    onStderr?(str)
                }
                
                var timeoutWork: DispatchWorkItem?
                var timedOut = false
                let timeoutLock = NSLock()
                
                do {
                    try process.run()
                    onStart?(handle)
                    
                    if let timeout {
                        let work = DispatchWorkItem {
                            timeoutLock.lock(); timedOut = true; timeoutLock.unlock()
                            handle.terminate()
                        }
                        timeoutWork = work
                        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: work)
                    }
                    
                    process.waitUntilExit()
                    timeoutWork?.cancel()
                    
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    
                    // Drain anything that arrived between the last handler call and exit.
                    let restOut = String(data: stdoutPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    let restErr = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    
                    outputLock.lock()
                    allStdout += restOut
                    allStderr += restErr
                    let stdout = allStdout
                    let stderr = allStderr
                    outputLock.unlock()
                    
                    timeoutLock.lock(); let didTimeOut = timedOut; timeoutLock.unlock()
                    let wasCancelled = handle.wasTerminated && !didTimeOut
                    
                    let result = ProcessResult(
                        stdout: stdout.trimmingCharacters(in: .whitespacesAndNewlines),
                        stderr: stderr.trimmingCharacters(in: .whitespacesAndNewlines),
                        exitCode: process.terminationStatus,
                        wasCancelled: wasCancelled,
                        timedOut: didTimeOut
                    )
                    continuation.resume(returning: result)
                } catch {
                    timeoutWork?.cancel()
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        }
    }
    
    private func clearCurrentProcess() {
        currentProcess = nil
    }
}
