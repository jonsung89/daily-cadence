//
//  DailyCadenceApp.swift
//  DailyCadence
//
//  Created by Jon Sung on 4/24/26.
//

import SwiftUI
import TipKit
import UserNotifications

@main
struct DailyCadenceApp: App {
    init() {
        FontLoader.registerAll()
        // TipKit needs to be configured once, as early as possible.
        // `.immediate` means tips show as soon as their rules pass —
        // we already gate `CardActionsTip` on a "user has used the
        // menu" event, so per-tip rules drive frequency, not the
        // global rate limiter. `.applicationDefault` persists tip
        // state in the app's group container.
        try? Tips.configure([
            .displayFrequency(.immediate),
            .datastoreLocation(.applicationDefault),
        ])
        // Reminders v1 — wire the foreground-presentation + tap delegate
        // before any notifications can fire. Setting the delegate is
        // required for in-app notification presentation; without it the
        // OS silently delivers and reminders go invisible while the user
        // is using the app.
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        // Kick off the auth bootstrap. First access to `.shared`
        // creates the store, which in turn spawns the listener task
        // for `authStateChanges` and (if no Keychain session exists)
        // signs in anonymously.
        _ = AuthStore.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}
