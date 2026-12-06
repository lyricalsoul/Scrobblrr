//
//  ScrobblrApp.swift
//  Scroblrr
//
//  Created by Renan Martins on 11/2/26.
//

import AppIntents
import SwiftUI
import SwiftData
import Sentry

@main struct MyApp: App {
    @State private var manager: ScrobblerManager
    @State private var model: MediaModel
    @State private var webAuth = WebAuthCoordinator()
    #if os(macOS)
    @State private var updater = SparkleUpdater()
    @Environment(\.openWindow) private var openWindow
    #endif

    #if !os(macOS)
    @Environment(\.scenePhase) private var scenePhase
    #endif
    private let modelContainer: ModelContainer
    private let settings: Settings

    init() {
        SentrySDK.start { options in
            options.dsn = "https://dcb7bad1545563d59006da73925fa1d9@o1160503.ingest.us.sentry.io/4511828284276736"
            options.tracesSampleRate = 0
            options.enableLogs = true
            // no showing third-party requests in sentry
            options.failedRequestTargets = ["musicorum.cloud"]
        }
        SentrySDK.logger.info("App launched")

        let container: ModelContainer
        do {
            container = try AppModelContainer.make()
        } catch {
            fatalError("Failed to create ModelContainer: \(error)")
        }

        Correction.seedDefaultsIfNeeded(in: container.mainContext)
        CachedArtist.dedupe(in: container.mainContext)

        let settings = Settings.shared(in: container.mainContext)
        let manager = ScrobblerManager(modelContainer: container, settings: settings, services: TestPlayback.isEnabled ? [] : nil)
        if !TestPlayback.isEnabled {
            manager.onLastFMChange = WidgetSync.update
            manager.onLovedChange = WidgetSync.setLoved
            AppDependencyManager.shared.add(dependency: manager as any TrackLoving)
            AppDependencyManager.shared.add(dependency: manager)
            WidgetSync.update(username: manager.lastFM.username)
            manager.queue.watchNetwork()
        }
        #if DEBUG
        if TestPlayback.isEnabled { Task { await TestPlayback.run(on: manager) } }
        #endif

        modelContainer = container
        self.settings = settings

        _manager = State(initialValue: manager)
        _model = State(initialValue: MediaModel(manager: manager, settings: settings, modelContainer: container))
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            #if os(macOS)
            RootView(manager: manager, settings: settings, updater: updater)
            #else
            RootView(manager: manager, settings: settings, model: model)
                .task { if !TestPlayback.isEnabled { await model.start() } }
                // reloads from the foreground skip the widget budget, which background reloads use up
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active, !TestPlayback.isEnabled { WidgetSync.update(username: manager.lastFM.username) }
                }
            #endif
        }
        #if os(macOS)
        .defaultLaunchBehavior(.suppressed)
        #endif
        .modelContainer(modelContainer)

        #if os(macOS)
        MenuBarExtra(
            "Scrobblrr",
            systemImage: (manager.displayInfo != nil) ? "music.note" : "music.note.slash"
        ) {
            let scrobbler = manager.lastFM
            if scrobbler.isAuthenticated {
                Text("Signed in as \(scrobbler.username ?? "—")")
            } else {
                Button("Sign In to Last.fm…") {
                    Task { await webAuth.signIn(scrobbler) }
                }
            }
            Divider()

            if settings.showNowPlayingInMenu {
                if let device = manager.displayDeviceName {
                    Text("\(manager.displayInfo?.displayName ?? "No playback detected") · \(manager.displayInfo?.isPlaying == false ? "Paused on \(device)" : device)")
                } else {
                    Text(manager.displayInfo?.displayName ?? "No playback detected")
                }
                if settings.discordPresenceEnabled {
                    discordStatusLabel
                }
                Divider()
            }

            if manager.queue.pendingCount > 0 || !manager.queue.pendingLoves.isEmpty {
                Text(PendingScrobblesBanner.title(for: manager.queue))
                if manager.queue.isFailing { Text("Can't reach Last.fm, retrying") }
                Button("Retry Now", systemImage: "arrow.clockwise") { manager.queue.retryNow() }
                Divider()
            }

            if scrobbler.isAuthenticated, let track = manager.displayInfo {
                let loved = manager.isLoved(track)
                Button(loved ? "Unlove This Track" : "Love This Track", systemImage: loved ? "heart.slash" : "heart") {
                    Task { try? await manager.setLoved(!loved, artist: track.artist, track: track.title) }
                }
                Divider()
            }

            Button("Open Scrobblrr") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }

            Button("Check for Updates…") {
                updater.checkForUpdates()
            }
            .disabled(!updater.canCheckForUpdates)

            SettingsLink {
                Text("Settings…")
            }
            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        }

        SwiftUI.Settings {
            SettingsView(settings: settings, scrobbler: manager.lastFM, updater: updater, onSignOut: { manager.signOut() })
                .modelContainer(modelContainer)
        }
        #endif
    }

    #if os(macOS)
    @ViewBuilder
    private var discordStatusLabel: some View {
        switch manager.discordPresence.status {
        case .disabled:
            Label("Discord integration disabled", systemImage: "circle")
        case .connecting:
            Label("Connecting to Discord...", systemImage: "circle.dotted")
        case .connected:
            Label("Broadcasting to Discord", systemImage: "checkmark.circle.fill")
        case .error(let message):
            Label("Discord: \(message)", systemImage: "exclamationmark.circle.fill")
        }
    }
    #endif
}
