//
//  ScrobblingEndToEndTests.swift
//  Scroblrr
//
//  Created by Renan Martins on 11/2/26.
//

import Testing
import Foundation
import SwiftData
import LastFM
@testable import Scrobblr

@Suite @MainActor struct ScrobblingEndToEndTests {
    let container: ModelContainer
    let settings: Settings
    let transport = FakeLastFMTransport()
    let epistolares = FakeEpistolares()
    let credentials = MemoryCredentials(LastFMScrobblerTests.signedIn)
    let sleeper = ManualSleeper()
    let queueSleeper = ManualSleeper()
    let lastFM: LastFMScrobbler

    init() throws {
        container = try makeContainer()
        Correction.seedDefaultsIfNeeded(in: container.mainContext)
        settings = Settings.shared(in: container.mainContext)
        settings.useArtistFix = false
        lastFM = LastFMScrobbler(transport: transport, epistolares: epistolares, credentials: credentials.store)
    }

    var context: ModelContext { container.mainContext }
    var items: [QueuedScrobble] { (try? context.fetch(FetchDescriptor<QueuedScrobble>())) ?? [] }
    var scrobbled: [Scrobble] { transport.state.value.scrobbled.map(\.scrobble) }

    func make() -> ScrobblerManager {
        let queue = ScrobbleQueue(modelContainer: container, services: { [lastFM] in [lastFM] }, sleep: queueSleeper.sleep)
        return ScrobblerManager(
            modelContainer: container, settings: settings, lastFM: lastFM, trackInfo: epistolares,
            queue: queue, presence: fakePresence(settings: settings, lastFM: lastFM), sleep: sleeper.sleep, now: { Date(timeIntervalSince1970: 1_000_000) }
        )
    }

    func playToThreshold(_ manager: ScrobblerManager, _ value: GenericPlaybackInfo = info(duration: 200)) async {
        manager.update(value)
        await manager.settle()
        _ = await waitUntil { sleeper.waiting == 1 }
        sleeper.advance()
        _ = await waitUntil { scrobbled.count == 1 }
    }

    func failThenQueue(_ error: Error) async -> ScrobblerManager {
        transport.state.mutate { $0.scrobbleError = error }
        let manager = make()
        await playToThreshold(manager)
        _ = await waitUntil { items.count == 1 && queueSleeper.waiting == 1 }
        return manager
    }

    func retryNow(_ manager: ScrobblerManager) async -> TimeInterval? {
        items.forEach { $0.nextAttempt = .distantPast }
        return await manager.queue.processDue()
    }

    @Test func scrobbleRefreshesTheCurrentTrackInfo() async {
        let manager = make()
        await playToThreshold(manager)
        #expect(await waitUntil { epistolares.state.value.cacheInvalidations == 1 })
        #expect(await waitUntil { epistolares.state.value.trackInfoCalls.count == 2 })
    }

    @Test func olderTrackInfoDoesNotReplaceNewer() async throws {
        let gate = Gate()
        let calls = Locked(0)
        let old = try trackInfo("Old"), new = try trackInfo("New")
        epistolares.state.mutate {
            $0.trackInfoHandler = { _ in
                guard calls.mutate({ $0 += 1; return $0 }) == 1 else { return new }
                await gate.wait()
                return old
            }
        }
        let manager = make()
        await playToThreshold(manager)
        #expect(await waitUntil { manager.displayTrackInfo?.track.name == "New" })
        gate.open()
        #expect(await !waitUntil(timeout: .milliseconds(200)) { manager.displayTrackInfo?.track.name == "Old" })
    }

    func trackInfo(_ name: String) throws -> EpistolaresTrackInfo {
        try JSONDecoder().decode(EpistolaresTrackInfo.self, from: Data(#"{"track":{"name":"\#(name)","listeners":1,"scrobbles":2,"tags":[]},"artist":{"name":"A","listeners":1,"scrobbles":2}}"#.utf8))
    }

    @Test func failedScrobbleKeepsTheCache() async {
        transport.state.mutate { $0.scrobbleError = URLError(.notConnectedToInternet) }
        let manager = make()
        manager.update(info(duration: 200))
        await manager.settle()
        _ = await waitUntil { sleeper.waiting == 1 }
        sleeper.advance()
        _ = await waitUntil { !items.isEmpty }
        #expect(epistolares.state.value.cacheInvalidations == 0)
    }

    @Test func playToThresholdCallsTransportScrobble() async {
        await playToThreshold(make())
        let call = transport.state.value.scrobbled.first
        #expect(call?.scrobble.track == "Song")
        #expect(call?.scrobble.timestamp == Date(timeIntervalSince1970: 1_000_000))
        #expect(call?.sessionKey == "sk")
        #expect(items.isEmpty)
    }

    @Test func nowPlayingReachesTransport() async {
        let manager = make()
        manager.update(info(duration: 200))
        await manager.settle()
        #expect(transport.state.value.nowPlaying.map(\.scrobble.track) == ["Song"])
        #expect(transport.state.value.nowPlaying.first?.sessionKey == "sk")
    }

    @Test func serviceOfflineQueuesThenRetrySucceeds() async {
        let manager = await failThenQueue(LastFMError.LastFMServiceError(.ServiceOffline, "offline"))
        #expect(items.count == 1)
        transport.state.mutate { $0.scrobbleError = nil }
        #expect(await retryNow(manager) == nil)
        #expect(items.isEmpty)
        #expect(scrobbled.count == 2)
    }

    @Test func rateLimitRetriesWithBackoff() async throws {
        let manager = await failThenQueue(LastFMError.LastFMServiceError(.RateLimitExceeded, "slow down"))
        let delay = try #require(await retryNow(manager))
        #expect(abs(delay - 60) < 5)
        #expect(items.first?.attempt == 1)
        transport.state.mutate { $0.scrobbleError = nil }
        #expect(await retryNow(manager) == nil)
        #expect(items.isEmpty)
        #expect(scrobbled.count == 3)
    }

    @Test func invalidSessionKeyDropsWithoutQueue() async {
        transport.state.mutate { $0.scrobbleError = LastFMError.LastFMServiceError(.InvalidSessionKey, "bad key") }
        let manager = make()
        await playToThreshold(manager)
        #expect(scrobbled.count == 1)
        #expect(!(await waitUntil(timeout: .milliseconds(200)) { !items.isEmpty }))
    }

    @Test func noDataQueues() async {
        _ = await failThenQueue(LastFMError.NoData)
        #expect(items.count == 1)
    }

    @Test func urlErrorQueues() async {
        _ = await failThenQueue(URLError(.notConnectedToInternet))
        #expect(items.count == 1)
    }

    @Test func keepsRetryingWhileOffline() async {
        let manager = await failThenQueue(URLError(.notConnectedToInternet))
        for _ in 0..<20 {
            _ = await retryNow(manager)
        }
        #expect(items.count == 1)
        #expect(scrobbled.count == 21)
    }

    @Test func queueSurvivesManagerRecreation() async {
        _ = await failThenQueue(LastFMError.NoData)
        transport.state.mutate { $0.scrobbleError = nil }
        items.forEach { $0.nextAttempt = .distantPast }
        let recreated = ScrobblerManager(modelContainer: container, settings: settings, lastFM: lastFM, trackInfo: epistolares, presence: fakePresence(settings: settings, lastFM: lastFM), sleep: sleeper.sleep)
        #expect(await waitUntil { scrobbled.count == 2 && items.isEmpty })
        #expect(transport.state.value.scrobbled.last?.sessionKey == "sk")
        withExtendedLifetime(recreated) {}
    }

    @Test func signOutDuringInFlightCommitDoesNotEnqueueFailure() async {
        let manager = make()
        manager.update(info(duration: 200))
        await manager.settle()
        let gate = Gate()
        transport.state.mutate {
            $0.scrobbleError = URLError(.timedOut)
            $0.gate = { await gate.wait() }
        }
        _ = await waitUntil { sleeper.waiting == 1 }
        sleeper.advance()
        #expect(await waitUntil { scrobbled.count == 1 })
        manager.signOut()
        gate.open()
        #expect(!(await waitUntil(timeout: .milliseconds(200)) { !items.isEmpty }))
    }

    @Test func signOutThenSignInDoesNotReplayOldQueue() async throws {
        let manager = await failThenQueue(URLError(.timedOut))
        manager.signOut()
        #expect(items.isEmpty)
        #expect(!lastFM.isAuthenticated)
        try await lastFM.completeAuthentication(token: "token")
        #expect(lastFM.isAuthenticated)
        transport.state.mutate { $0.scrobbleError = nil }
        #expect(await retryNow(manager) == nil)
        #expect(scrobbled.count == 1)
    }

    @Test func correctedMetadataIsWhatReachesTransport() async {
        await playToThreshold(make(), info("Song (Remastered 2011)", album: "Album (Remastered)", duration: 200))
        #expect(transport.state.value.nowPlaying.first?.scrobble.track == "Song")
        #expect(scrobbled.first?.track == "Song")
        #expect(scrobbled.first?.album == "Album")
    }

    @Test func shortenedArtistSendsOriginalCreditAsAlbumArtist() async {
        context.insert(Correction(title: "feat", pattern: " & .*", replacement: "", entities: [.artist]))
        let manager = make()
        manager.update(info(artist: "Mefjus & Kate McGill"))
        await manager.settle()
        #expect(await waitUntil { epistolares.state.value.trackInfoAlbumArtists == ["Mefjus & Kate McGill"] })
    }

    @Test func unchangedArtistSendsNoAlbumArtist() async {
        let manager = make()
        manager.update(info())
        await manager.settle()
        #expect(await waitUntil { epistolares.state.value.trackInfoAlbumArtists == [nil] })
    }

    @Test func lovingOverridesFetchedState() async throws {
        let manager = make()
        let track = info()
        #expect(!manager.isLoved(track))
        try await manager.setLoved(true, artist: track.artist, track: track.title)
        #expect(manager.isLoved(track))
        #expect(transport.state.value.loved.map(\.loved) == [true])
    }

    @Test func lovingAnotherTrackKeepsTheFirst() async throws {
        let manager = make()
        let first = info("First"), second = info("Second")
        try await manager.setLoved(true, artist: first.artist, track: first.title)
        try await manager.setLoved(true, artist: second.artist, track: second.title)
        #expect(manager.isLoved(first))
        #expect(manager.isLoved(second))
    }

    @Test func failedLoveRestoresTheEarlierState() async throws {
        let manager = make()
        let track = info()
        try await manager.setLoved(true, artist: track.artist, track: track.title)
        transport.state.mutate { $0.loveError = LastFMError.LastFMServiceError(LastFMServiceErrorType(rawValue: 6)!, "invalid") }
        await #expect(throws: (any Error).self) { try await manager.setLoved(true, artist: track.artist, track: track.title) }
        #expect(manager.isLoved(track))
    }

    @Test func signingOutForgetsLoves() async throws {
        let manager = make()
        let track = info()
        try await manager.setLoved(true, artist: track.artist, track: track.title)
        manager.signOut()
        #expect(!manager.isLoved(track))
    }

    #if os(macOS)
    @Test func trackWithoutTrackInfoStillReachesDiscord() async {
        let discord = FakeDiscord()
        let manager = ScrobblerManager(modelContainer: container, settings: settings, lastFM: lastFM, trackInfo: epistolares, presence: fakePresence(settings: settings, lastFM: lastFM, discord: discord), sleep: sleeper.sleep)
        manager.update(info())
        await manager.settle()
        #expect(await waitUntil { discord.updates.last?.info?.title == "Song" })
    }
    #endif

    @Test func skippingPastTracksOnlyAnnouncesTheLatest() async {
        let gate = Gate()
        transport.state.mutate { $0.gate = { await gate.wait() } }
        let manager = make()
        manager.update(info("A"))
        _ = await waitUntil { transport.state.value.nowPlaying.count == 1 }
        manager.update(info("B"))
        manager.update(info("C"))
        _ = await waitUntil { manager.current?.title == "C" }
        gate.open()
        await manager.settle()
        #expect(transport.state.value.nowPlaying.map(\.scrobble.track) == ["A", "C"])
    }

    @Test func seekUpdatesThePosition() async {
        let manager = make()
        manager.update(info(elapsed: 0))
        await manager.settle()
        manager.update(info(elapsed: 120))
        await manager.settle()
        #expect(manager.presence.current?.elapsedTimeSeconds == 120)
    }

    @Test func resumeUpdatesThePosition() async {
        let manager = make()
        manager.update(info(elapsed: 0))
        await manager.settle()
        manager.update(info(elapsed: 40, playing: false))
        await manager.settle()
        manager.update(info(elapsed: 40))
        await manager.settle()
        #expect(manager.presence.current?.elapsedTimeSeconds == 40)
    }

    @Test func rejectedLoveReverts() async {
        transport.state.mutate { $0.loveError = LastFMError.LastFMServiceError(LastFMServiceErrorType(rawValue: 6)!, "invalid") }
        let manager = make()
        let track = info()
        await #expect(throws: (any Error).self) { try await manager.setLoved(true, artist: track.artist, track: track.title) }
        #expect(!manager.isLoved(track))
        #expect(manager.queue.pendingLoves.isEmpty)
    }

    @Test func laterChangeCancelsTheQueuedLove() async throws {
        transport.state.mutate { $0.loveError = URLError(.notConnectedToInternet) }
        let manager = make()
        let track = info()
        try await manager.setLoved(true, artist: track.artist, track: track.title)
        transport.state.mutate { $0.loveError = nil }
        try await manager.setLoved(false, artist: track.artist, track: track.title)
        #expect(manager.queue.pendingLoves.isEmpty)
        manager.queue.retryNow()
        _ = await manager.queue.processDue()
        #expect(transport.state.value.loved.last?.loved == false)
        #expect(!manager.isLoved(track))
    }

    @Test func offlineLoveIsQueuedAndKept() async throws {
        transport.state.mutate { $0.loveError = URLError(.notConnectedToInternet) }
        let manager = make()
        let track = info()
        try await manager.setLoved(true, artist: track.artist, track: track.title)
        #expect(manager.isLoved(track))
        #expect(manager.queue.pendingLoves.count == 1)
        transport.state.mutate { $0.loveError = nil }
        manager.queue.retryNow()
        _ = await manager.queue.processDue()
        #expect(manager.queue.pendingLoves.isEmpty)
        #expect(transport.state.value.loved.last?.loved == true)
    }

    @Test func lastFMChangesNotifyWithUsername() async {
        let manager = make()
        let updates = Locked<[String?]>([])
        manager.onLastFMChange = { username in updates.mutate { $0.append(username) } }
        await playToThreshold(manager)
        #expect(await waitUntil { updates.value.count == 2 })
        #expect(updates.value.allSatisfy { $0 == lastFM.username })
        manager.signOut()
        #expect(updates.value.last == .some(nil))
    }

    @Test func lovedChangesNotifyIncludingReverts() async {
        transport.state.mutate { $0.loveError = LastFMError.LastFMServiceError(LastFMServiceErrorType(rawValue: 6)!, "invalid") }
        let manager = make()
        let changes = Locked<[LovedChange]>([])
        manager.onLovedChange = { change in changes.mutate { $0.append(change) } }
        _ = try? await manager.setLoved(true, artist: "Artist", track: "Song")
        #expect(changes.value.map(\.loved) == [true, false])
        #expect(changes.value.allSatisfy { $0.track == "Song" && $0.artist == "Artist" })
    }

    @Test func failedLoveDoesNotUndoALaterChange() async throws {
        let (release, releaser) = AsyncStream<Void>.makeStream()
        let held = Locked(false)
        transport.state.mutate { $0.loveGate = { loved in
            guard loved, !held.mutate({ let was = $0; $0 = true; return was }) else { return }
            for await _ in release { break }
            throw URLError(.timedOut)
        } }
        let manager = make()
        let track = info()
        let slow = Task { try? await manager.setLoved(true, artist: track.artist, track: track.title) }
        _ = await waitUntil { transport.state.value.loved.count == 1 }
        try await manager.setLoved(false, artist: track.artist, track: track.title)
        try await manager.setLoved(true, artist: track.artist, track: track.title)
        releaser.yield()
        await slow.value
        #expect(manager.isLoved(track))
    }

    @Test func lovedMatchesIgnoringCase() async throws {
        let manager = make()
        try await manager.setLoved(true, artist: "ARTIST", track: "song")
        #expect(manager.isLoved(info()))
    }

    @Test func repeatedNowPlayingNotifiesOnce() async {
        let manager = make()
        let updates = Locked(0)
        manager.onLastFMChange = { _ in updates.mutate { $0 += 1 } }
        let scrobble = Scrobble(artist: "Artist", track: "Song", album: nil, durationSeconds: 200, timestamp: .now)
        await manager.sendNowPlaying(scrobble)
        await manager.sendNowPlaying(scrobble)
        #expect(updates.value == 1)
        await manager.commit(scrobble)
        #expect(updates.value == 2)
        await manager.sendNowPlaying(scrobble)
        #expect(updates.value == 3)
    }
}
