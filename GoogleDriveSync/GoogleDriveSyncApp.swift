//
//  GoogleDriveSyncApp.swift
//  GoogleDriveSync
//
//  Created by saihgupr on 2024-12-11.
//

import SwiftUI
import ServiceManagement
import UserNotifications

@main
struct GoogleDriveSyncApp: App {
    @StateObject private var syncManager = SyncManager()
    @StateObject private var updater = UpdaterController()
    @Environment(\.openSettings) private var openSettings
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environmentObject(syncManager)
                .environmentObject(updater)
        } label: {
            Image(nsImage: syncManager.menuBarImage)
        }
        .menuBarExtraStyle(.window)
        
        Settings {
            SettingsView()
                .environmentObject(syncManager)
                .environmentObject(updater)
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        
        // Register notification categories
        let errorAction = UNNotificationAction(identifier: "SHOW_LOGS", title: "Show Logs", options: .foreground)
        let errorCategory = UNNotificationCategory(
            identifier: "SYNC_ERROR",
            actions: [errorAction],
            intentIdentifiers: [],
            hiddenPreviewsBodyPlaceholder: "",
            options: .customDismissAction
        )
        
        UNUserNotificationCenter.current().setNotificationCategories([errorCategory])
        
        // Request authorization
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            if let error = error {
                print("Notification permission error: \(error)")
            } else {
                print("Notification permission granted: \(granted)")
            }
        }
    }
    
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Show banner and play sound even if app is in foreground
        completionHandler([.banner, .sound])
    }
    
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        // Handle notification tap
        if response.notification.request.content.categoryIdentifier == "SYNC_ERROR" {
            Task { @MainActor in
                AppRouter.shared.openSettingsTab(3)
                NSApp.activate(ignoringOtherApps: true)
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
        }
        completionHandler()
    }
}
