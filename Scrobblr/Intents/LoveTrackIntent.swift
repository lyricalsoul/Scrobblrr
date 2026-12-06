//
//  LoveTrackIntent.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/5/26.
//

import AppIntents

nonisolated protocol TrackLoving: Sendable {
    func setLoved(_ loved: Bool, artist: String, track: String) async throws
}

// shared with the widget, but always runs in the app, which holds the last.fm session
@available(iOS 27, macOS 27, visionOS 27, *)
struct LoveTrackIntent: AppIntent {
    static let title: LocalizedStringResource = "Love Track"
    static var isDiscoverable: Bool { false }
    static var supportedModes: IntentModes { .background }
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "Track") var track: String
    @Parameter(title: "Artist") var artist: String
    @Parameter(title: "Loved") var loved: Bool

    @Dependency private var lover: any TrackLoving

    init() {}

    init(track: String, artist: String, loved: Bool) {
        self.track = track
        self.artist = artist
        self.loved = loved
    }

    func perform() async throws -> some IntentResult {
        try await lover.setLoved(loved, artist: artist, track: track)
        return .result()
    }
}
