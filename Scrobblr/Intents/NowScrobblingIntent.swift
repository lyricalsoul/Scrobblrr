//
//  NowScrobblingIntent.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/5/26.
//

import AppIntents

struct NowScrobblingIntent: AppIntent {
    static let title: LocalizedStringResource = "Now Scrobbling"
    static let description = IntentDescription("Tells you which track is scrobbling on Last.fm.")
    static var supportedModes: IntentModes { .background }

    @Dependency private var manager: ScrobblerManager

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let track = manager.nowScrobbling else { throw IntentFailure.nothingPlaying }
        return .result(dialog: "\(track.title) by \(track.artist).")
    }
}
