//
//  AppSettings.swift
//  DriveSync
//
//  Created by saihgupr on 2024-12-11.
//

import Foundation

struct AppSettings: Codable, Equatable {
    var syncInterval: SyncInterval
    var rclonePath: String
    var showNotifications: Bool
    var notifyOnError: Bool
    var launchAtLogin: Bool
    var syncOnLaunch: Bool
    var dailySyncTime: Date  // Time of day for daily syncs (only hour/minute matter)
    var checkUpdatesAutomatically: Bool
    var pauseScheduledSyncs: Bool
    var pauseOnBattery: Bool
    var bandwidthLimitEnabled: Bool
    var bandwidthLimitMBps: Int
    var deleteGuardEnabled: Bool
    var deleteThreshold: Int

    static let defaultRclonePath = "/opt/homebrew/bin/rclone"
    static let intelRclonePath = "/usr/local/bin/rclone"
    
    /// Default sync time: 9:00 AM
    static var defaultDailySyncTime: Date {
        var components = DateComponents()
        components.hour = 9
        components.minute = 0
        return Calendar.current.date(from: components) ?? Date()
    }
    
    init(
        syncInterval: SyncInterval = .hourly,
        rclonePath: String = AppSettings.defaultRclonePath,
        showNotifications: Bool = true,
        notifyOnError: Bool = true,
        launchAtLogin: Bool = false,
        syncOnLaunch: Bool = true,
        dailySyncTime: Date? = nil,
        checkUpdatesAutomatically: Bool = true,
        pauseScheduledSyncs: Bool = false,
        pauseOnBattery: Bool = false,
        bandwidthLimitEnabled: Bool = false,
        bandwidthLimitMBps: Int = 10,
        deleteGuardEnabled: Bool = true,
        deleteThreshold: Int = 100
    ) {
        self.syncInterval = syncInterval
        self.rclonePath = rclonePath
        self.showNotifications = showNotifications
        self.notifyOnError = notifyOnError
        self.launchAtLogin = launchAtLogin
        self.syncOnLaunch = syncOnLaunch
        self.dailySyncTime = dailySyncTime ?? AppSettings.defaultDailySyncTime
        self.checkUpdatesAutomatically = checkUpdatesAutomatically
        self.pauseScheduledSyncs = pauseScheduledSyncs
        self.pauseOnBattery = pauseOnBattery
        self.bandwidthLimitEnabled = bandwidthLimitEnabled
        self.bandwidthLimitMBps = bandwidthLimitMBps
        self.deleteGuardEnabled = deleteGuardEnabled
        self.deleteThreshold = deleteThreshold
    }

    enum CodingKeys: String, CodingKey {
        case syncInterval
        case rclonePath
        case showNotifications
        case notifyOnError
        case launchAtLogin
        case syncOnLaunch
        case dailySyncTime
        case checkUpdatesAutomatically
        case pauseScheduledSyncs
        case pauseOnBattery
        case bandwidthLimitEnabled
        case bandwidthLimitMBps
        case deleteGuardEnabled
        case deleteThreshold
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        syncInterval = try container.decodeIfPresent(SyncInterval.self, forKey: .syncInterval) ?? .hourly
        rclonePath = try container.decodeIfPresent(String.self, forKey: .rclonePath) ?? AppSettings.defaultRclonePath
        showNotifications = try container.decodeIfPresent(Bool.self, forKey: .showNotifications) ?? true
        notifyOnError = try container.decodeIfPresent(Bool.self, forKey: .notifyOnError) ?? true
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        syncOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .syncOnLaunch) ?? true
        dailySyncTime = try container.decodeIfPresent(Date.self, forKey: .dailySyncTime) ?? AppSettings.defaultDailySyncTime
        checkUpdatesAutomatically = try container.decodeIfPresent(Bool.self, forKey: .checkUpdatesAutomatically) ?? true
        pauseScheduledSyncs = try container.decodeIfPresent(Bool.self, forKey: .pauseScheduledSyncs) ?? false
        pauseOnBattery = try container.decodeIfPresent(Bool.self, forKey: .pauseOnBattery) ?? false
        bandwidthLimitEnabled = try container.decodeIfPresent(Bool.self, forKey: .bandwidthLimitEnabled) ?? false
        bandwidthLimitMBps = try container.decodeIfPresent(Int.self, forKey: .bandwidthLimitMBps) ?? 10
        deleteGuardEnabled = try container.decodeIfPresent(Bool.self, forKey: .deleteGuardEnabled) ?? true
        deleteThreshold = try container.decodeIfPresent(Int.self, forKey: .deleteThreshold) ?? 100
    }

    static func detectRclonePath() -> String? {
        // 1. Check for bundled rclone (Preferred)
        if let bundledPath = Bundle.main.path(forResource: "rclone", ofType: nil) {
            return bundledPath
        }
        
        // 2. Check common system locations
        let paths = [
            intelRclonePath,        // Intel Homebrew
            "/usr/bin/rclone",      // System
            "/opt/local/bin/rclone" // MacPorts
        ]
        
        for path in paths {
            if FileManager.default.fileExists(atPath: path) {
                return path
            }
        }
        
        // Try which command
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        process.arguments = ["rclone"]
        
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        
        do {
            try process.run()
            process.waitUntilExit()
            
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !path.isEmpty {
                return path
            }
        } catch {
            // Ignore
        }
        
        return nil
    }
}
