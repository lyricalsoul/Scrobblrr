//
//  PlayCountIntent.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/5/26.
//

import AppIntents

struct PlayCountIntent: AppIntent {
    static let title: LocalizedStringResource = "Play Count"
    static let description = IntentDescription("Tells you how many times you've scrobbled the current track.")
    static var supportedModes: IntentModes { .background }

    @Dependency private var manager: ScrobblerManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let track = manager.nowScrobbling else { throw IntentFailure.nothingPlaying }
        guard let count = manager.currentTrackScrobbles else { throw IntentFailure.noPlayCount }
        return .result(dialog: count == 1 ? "You've scrobbled \(track.title) once." : "You've scrobbled \(track.title) \(count) times.")
    }
}
