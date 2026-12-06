//
//  LoveCurrentTrackIntent.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/5/26.
//

import AppIntents

struct LoveCurrentTrackIntent: AppIntent {
    static let title: LocalizedStringResource = "Love Current Track"
    static let description = IntentDescription("Loves or unloves the track that's scrobbling on Last.fm.")
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Loved", default: true) var loved: Bool

    @Dependency private var manager: ScrobblerManager

    init() {}

    init(loved: Bool) {
        self.loved = loved
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard manager.lastFM.isAuthenticated else { throw IntentFailure.signedOut }
        guard let track = manager.nowScrobbling else { throw IntentFailure.nothingPlaying }
        try await manager.setLoved(loved, artist: track.artist, track: track.title)
        return .result(dialog: loved ? "Loved \(track.title) by \(track.artist)." : "Unloved \(track.title) by \(track.artist).")
    }
}
