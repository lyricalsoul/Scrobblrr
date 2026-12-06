//
//  MediaModel (macOS).swift
//  Scroblrr
//
//  Created by Renan Martins on 6/17/26.
//

#if os(macOS)
import MediaRemoteAdapter
import SwiftData
import SwiftUI
import os

@Observable
@MainActor
final class MediaModel {
    let manager: ScrobblerManager

    @ObservationIgnored private let mediaController = MediaController()

    init(manager: ScrobblerManager, settings: Settings, modelContainer: ModelContainer) {
        self.manager = manager

        mediaController.onTrackInfoReceived = { [weak self] trackInfo in
            self?.manager.update(trackInfo.flatMap { Self.playback(from: $0.payload) })
        }

        mediaController.onListenerTerminated = { [weak self] in
            self?.manager.update(nil)
        }

        mediaController.startListening()
    }

    // another app taking over now playing means music has stopped being the source
    static func playback(from payload: TrackInfo.Payload) -> GenericPlaybackInfo? {
        guard payload.bundleIdentifier == "com.apple.Music", let title = payload.title, let artist = payload.artist else { return nil }
        return GenericPlaybackInfo(
            title: title,
            artist: artist,
            album: payload.album,
            durationSeconds: Int((payload.durationMicros ?? 0) / 1_000_000),
            elapsedTimeSeconds: Int(payload.currentElapsedTime ?? (payload.elapsedTimeMicros ?? 0) / 1_000_000),
            isPlaying: payload.isPlaying ?? false
        )
    }

    deinit {
        mediaController.stopListening()
    }
}
#endif
