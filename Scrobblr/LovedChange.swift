//
//  LovedChange.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/5/26.
//

import Foundation

nonisolated struct LovedChange: Codable, Equatable, Sendable {
    let track, artist: String
    let loved: Bool
    var at = Date.now

    // epistolares caches scrobble data for 5 minutes, so a recent change wins over it
    static let trustedFor: TimeInterval = 10 * 60

    var isTrusted: Bool { Date.now.timeIntervalSince(at) < Self.trustedFor }

    func matches(track: String, artist: String) -> Bool {
        self.track.caseInsensitiveCompare(track) == .orderedSame && self.artist.caseInsensitiveCompare(artist) == .orderedSame
    }
}

// keeps one trusted change per track, newest last
nonisolated extension [LovedChange] {
    func adding(_ change: LovedChange) -> [LovedChange] {
        filter { $0.isTrusted && !$0.matches(track: change.track, artist: change.artist) } + [change]
    }

    func loved(track: String, artist: String) -> Bool? {
        last { $0.isTrusted && $0.matches(track: track, artist: artist) }?.loved
    }
}
