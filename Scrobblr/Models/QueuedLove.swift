//
//  QueuedLove.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/5/26.
//

import Foundation
import SwiftData

@Model
final class QueuedLove {
    var track: String
    var artist: String
    var loved: Bool
    var attempt = 0
    var nextAttempt: Date
    var createdAt: Date

    init(track: String, artist: String, loved: Bool, nextAttempt: Date, createdAt: Date = .now) {
        self.track = track
        self.artist = artist
        self.loved = loved
        self.nextAttempt = nextAttempt
        self.createdAt = createdAt
    }

    var change: LovedChange { LovedChange(track: track, artist: artist, loved: loved, at: createdAt) }
}
