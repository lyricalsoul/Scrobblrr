//
//  PlaybackTracker.swift
//  Scroblrr
//
//  Created by Renan Martins on 11/2/26.
//

import Foundation

enum PlaybackChange: Equatable {
    case none, newTrack, resumed, paused, seeked, restarted
}

struct PlaybackTracker {
    static let seekTolerance = 5

    private var last: (id: String, isPlaying: Bool, elapsed: Int, at: Date)?

    mutating func observe(_ info: GenericPlaybackInfo, at date: Date, didScrobble: Bool) -> PlaybackChange {
        // paused readings can be `0` if the player is paused, so we need to keep the last elapsed time when paused
        let keepsPausedPosition = last?.id == info.id && last?.isPlaying == false && !info.isPlaying
        defer { last = (info.id, info.isPlaying, keepsPausedPosition ? last!.elapsed : info.elapsedTimeSeconds, date) }
        guard let last, last.id == info.id else { return .newTrack }
        guard info.isPlaying else { return last.isPlaying ? .paused : .none }
        let drift = info.elapsedTimeSeconds - (position(at: date) ?? 0)
        if drift < -Self.seekTolerance, didScrobble { return .restarted }
        if !last.isPlaying { return .resumed }
        return abs(drift) > Self.seekTolerance ? .seeked : .none
    }

    /// the last observed position extrapolated to `date` while playing
    func position(at date: Date) -> Int? {
        guard let last else { return nil }
        return last.isPlaying ? last.elapsed + Int(date.timeIntervalSince(last.at).rounded()) : last.elapsed
    }

    mutating func reset() {
        last = nil
    }
}
