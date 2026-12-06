//
//  MediaModelIOSTests.swift
//  Scroblrr
//
//  Created by Renan Martins on 11/2/26.
//

#if os(iOS)
import Foundation
import SwiftData
import Testing
@testable import Scrobblr

@MainActor @Suite struct MediaModelIOSTests {
    @Test func attachObserversIsIdempotent() throws {
        let container = try makeContainer()
        let settings = Settings()
        let manager = ScrobblerManager(modelContainer: container, settings: settings)
        let model = MediaModel(manager: manager, settings: settings, modelContainer: container)
        model.attachObservers()
        let count = model.observerCount
        model.attachObservers()
        #expect(model.isObserving)
        #expect(model.observerCount == count)
        #expect(count > 0)
    }

    @Test func simultaneousLookupsShareOneFetch() async throws {
        let container = try makeContainer()
        let settings = Settings()
        let model = MediaModel(manager: ScrobblerManager(modelContainer: container, settings: settings), settings: settings, modelContainer: container)
        let calls = Locked(0)
        let fetch: @Sendable () async -> String? = {
            calls.mutate { $0 += 1 }
            try? await Task.sleep(for: .milliseconds(50))
            return "Artist"
        }
        async let first = model.resolveArtist(songID: "1", fetch: fetch)
        async let second = model.resolveArtist(songID: "1", fetch: fetch)
        #expect(await [first, second] == ["Artist", "Artist"])
        #expect(calls.value == 1)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<CachedArtist>()) == 1)
    }
}
#endif
