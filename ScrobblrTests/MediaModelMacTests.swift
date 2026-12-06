//
//  MediaModelMacTests.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/5/26.
//

#if os(macOS)
import Foundation
import MediaRemoteAdapter
import Testing
@testable import Scrobblr

@MainActor
struct MediaModelMacTests {
    func payload(_ json: String) throws -> TrackInfo.Payload {
        try JSONDecoder().decode(TrackInfo.Payload.self, from: Data(json.utf8))
    }

    @Test func musicTrackIsRead() throws {
        let info = MediaModel.playback(from: try payload(#"{"title":"Song","artist":"Artist","album":"Album","bundleIdentifier":"com.apple.Music","isPlaying":true,"durationMicros":180000000}"#))
        #expect(info?.title == "Song")
        #expect(info?.durationSeconds == 180)
        #expect(info?.isPlaying == true)
    }

    @Test func otherAppClearsTheTrack() throws {
        #expect(MediaModel.playback(from: try payload(#"{"title":"Video","artist":"Channel","bundleIdentifier":"com.apple.Safari","isPlaying":true}"#)) == nil)
    }

    @Test func missingTitleClearsTheTrack() throws {
        #expect(MediaModel.playback(from: try payload(#"{"artist":"Artist","bundleIdentifier":"com.apple.Music"}"#)) == nil)
    }
}
#endif
