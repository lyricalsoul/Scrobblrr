//
//  SilentAudioKeeper.swift
//  Scroblrr
//
//  Created by Renan Martins on 6/18/26.
//
//

#if os(iOS)
import AVFoundation
import Sentry
import os

@MainActor
final class SilentAudioKeeper {
    private var player: AVAudioPlayer?
    private var observers: [NSObjectProtocol] = []
    private var isActive = false

    init() {
        let center = NotificationCenter.default

        // after interruption, keep playing empty audio
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated { self?.handleInterruption(note) }
        })

        // rebuild media services after timeout or reset
        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.player = nil
                guard self.isActive else { return }
                Logger.playback.error("Audio media services were reset, rebuilding keeper")
                SentrySDK.capture(message: "AVAudioSession media services were reset")
                self.configureAndPlay()
            }
        })
    }

    func start() {
        isActive = true
        configureAndPlay()
    }

    func ensurePlaying() {
        guard isActive, player?.isPlaying != true else { return }
        Logger.playback.info("Silent keeper not playing, restarting")
        configureAndPlay()
    }

    func stop() {
        isActive = false
        guard player != nil else { return }
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func cycleSession() {
        Logger.playback.info("Attempting MusicKit reconnect")
        player?.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard isActive else { return }
            configureAndPlay()
        }
    }

    private func configureAndPlay() {
        guard let url = Bundle.main.url(forResource: "silence", withExtension: "mp3") else {
            assertionFailure("silence.mp3 not found in bundle")
            Logger.playback.error("silence.mp3 not found in bundle?")
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: .mixWithOthers)
            try session.setActive(true)
        } catch {
            Logger.playback.error("Audio session setup failed: \(error.localizedDescription, privacy: .public)")
            return
        }

        if player == nil {
            player = try? AVAudioPlayer(contentsOf: url)
            player?.numberOfLoops = -1
            player?.volume = 0
        }
        player?.play()
    }

    private func handleInterruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw),
              type == .ended, isActive else { return }

        try? AVAudioSession.sharedInstance().setActive(true)
        player?.play()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }
}
#endif
