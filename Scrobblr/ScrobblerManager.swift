//
//  ScrobblerManager.swift
//  Scroblrr
//
//  Created by Renan Martins on 6/17/26.
//

import Foundation
import SwiftData
import os
import SwiftUI

@Observable
final class ScrobblerManager {
    private(set) var current: GenericPlaybackInfo?
    private(set) var rawCurrent: GenericPlaybackInfo?
    private(set) var coverImageUrl: URL? = nil
    @ObservationIgnored private var coverLookupDone = false

    private(set) var currentInfo: EpistolaresTrackInfo?
    private(set) var scrobblesCommitted = 0
    private(set) var lovedOverride: LovedChange?
    private var lovedChanges: [LovedChange] = []

    #if os(macOS)
    var displayInfo: GenericPlaybackInfo? { presence.displayInfo }
    var displayCoverURL: URL? { presence.displayCoverURL }
    var displayDeviceName: String? { presence.displayDeviceName }
    var displayTrackInfo: EpistolaresTrackInfo? { presence.isLocalIdle ? presence.relay.trackInfo : currentInfo }
    #else
    var displayTrackInfo: EpistolaresTrackInfo? { currentInfo }
    #endif

    #if os(macOS)
    var nowScrobbling: GenericPlaybackInfo? { displayInfo }
    #else
    var nowScrobbling: GenericPlaybackInfo? { current }
    #endif

    var currentTrackScrobbles: Int? { displayTrackInfo?.track.userScrobbles?.playCount }
    var currentAlbumScrobbles: Int? { displayTrackInfo?.album?.userScrobbles?.playCount }
    var currentArtistScrobbles: Int? { displayTrackInfo?.artist.userScrobbles?.playCount }
    var currentArtistCoverURL: URL? { displayTrackInfo?.artist.cover?.url() }
    var albumOnlyCoverURL: URL? {
        displayTrackInfo?.album?.cover?.url() ?? displayTrackInfo?.track.cover?.url() ?? currentArtistCoverURL
    }

    #if os(macOS)
    @ObservationIgnored let discordPresence = DiscordPresence()
    #endif
    @ObservationIgnored let presence: PresenceCoordinator

    @ObservationIgnored let lastFM: LastFMScrobbler
    @ObservationIgnored var onLastFMChange: (String?) -> Void = { _ in }
    @ObservationIgnored var onLovedChange: (LovedChange) -> Void = { _ in }
    @ObservationIgnored private var announcedNowPlaying: String?
    @ObservationIgnored let queue: ScrobbleQueue
    @ObservationIgnored private let trackInfo: any EpistolaresAPI
    @ObservationIgnored private let services: [any Scrobbable]
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let corrector: ScrobbleCorrector
    @ObservationIgnored private let sleep: (Duration) async throws -> Void
    @ObservationIgnored private let now: () -> Date

    @ObservationIgnored private var tracker = PlaybackTracker()
    @ObservationIgnored private var playGeneration = 0
    @ObservationIgnored private var pendingScrobble: Scrobble?
    @ObservationIgnored private var didScrobbleCurrent = false
    @ObservationIgnored private var lastScrobbled: (id: String, start: Date, threshold: TimeInterval)?
    @ObservationIgnored private var scrobbleTask: Task<Void, Never>?
    @ObservationIgnored private var nowPlayingTask: Task<Void, Never>?

    private enum Event {
        case playback(GenericPlaybackInfo?, at: Date), refreshCorrections(at: Date), barrier(CheckedContinuation<Void, Never>)
    }

    @ObservationIgnored private let events: AsyncStream<Event>.Continuation

    init(modelContainer: ModelContainer, settings: Settings, lastFM: LastFMScrobbler = LastFMScrobbler(), services: [any Scrobbable]? = nil, trackInfo: any EpistolaresAPI = Epistolares(), corrector: ScrobbleCorrector? = nil, queue: ScrobbleQueue? = nil, presence: PresenceCoordinator? = nil, sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }, now: @escaping () -> Date = Date.init) {
        let services = services ?? [lastFM]
        self.settings = settings
        self.lastFM = lastFM
        self.services = services
        self.trackInfo = trackInfo
        self.sleep = sleep
        self.now = now
        self.queue = queue ?? ScrobbleQueue(modelContainer: modelContainer, services: { services }, sleep: sleep)
        self.queue.love = { [lastFM] in try await lastFM.setLoved($0, artist: $1, track: $2) }
        #if os(macOS)
        self.presence = presence ?? .live(settings: settings, discord: discordPresence, lastFM: lastFM, trackInfo: trackInfo)
        let intelligence = AutoCorrector(modelContainer: modelContainer)
        let fixArtist: ((String) async -> CorrectedEntity)? = { await intelligence.correct(artist: $0) }
        #else
        self.presence = presence ?? PresenceCoordinator(settings: settings, lastFM: lastFM)
        let fixArtist: ((String) async -> CorrectedEntity)? = nil
        #endif
        self.corrector = corrector ?? ScrobbleCorrector(context: modelContainer.mainContext, settings: settings, fixArtist: fixArtist)

        let (stream, events) = AsyncStream.makeStream(of: Event.self)
        self.events = events
        Task { [weak self] in
            for await event in stream {
                await self?.handle(event)
            }
        }

        self.queue.onSent = { [weak self] in
            guard let self else { return }
            self.trackInfo.invalidateTrackInfoCache()
            self.onLastFMChange(self.lastFM.username)
        }
    }

    deinit {
        events.finish()
        scrobbleTask?.cancel()
    }

    // MARK: - Main

    func sendNowPlaying(_ scrobble: Scrobble) async {
        for service in services where service.isAuthenticated {
            do {
                try await service.updateNowPlaying(scrobble)
                Logger.scrobbler.info("Sent NP to \(service.name, privacy: .public): \(scrobble.artist, privacy: .public) - \(scrobble.track, privacy: .public)")
            } catch {
                Logger.scrobbler.error("Now playing \(service.name, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        // a resume repeats now playing, which shouldn't spend a widget reload
        let key = "\(lastFM.username ?? "")|\(scrobble.artist)|\(scrobble.track)"
        guard key != announcedNowPlaying else { return }
        announcedNowPlaying = key
        onLastFMChange(lastFM.username)
    }

    func commit(_ scrobble: Scrobble) async {
        var sentToLastFM = false
        for service in services where service.isAuthenticated {
            let sent = await submit(scrobble, to: service)
            if service.name == lastFM.name { sentToLastFM = sent }
        }
        if sentToLastFM { refreshPlayCounts(after: scrobble) }
        scrobblesCommitted += 1
        announcedNowPlaying = nil
        onLastFMChange(lastFM.username)
    }

    func refreshCurrentTrackCorrections() {
        events.yield(.refreshCorrections(at: now()))
    }

    func signOut() {
        lastFM.signOut()
        queue.clear()
        announcedNowPlaying = nil
        lovedChanges = []
        lovedOverride = nil
        onLastFMChange(nil)
    }

    // MARK: - Submission

    // play counts are cached for minutes, so a fresh scrobble would otherwise not show
    private func refreshPlayCounts(after scrobble: Scrobble) {
        trackInfo.invalidateTrackInfoCache()
        guard let rawCurrent, pendingScrobble?.track == scrobble.track, pendingScrobble?.artist == scrobble.artist else { return }
        fetchTrackInfo(for: rawCurrent, scrobble: pendingScrobble)
    }

    private func submit(_ scrobble: Scrobble, to service: any Scrobbable) async -> Bool {
        do {
            try await service.scrobble(scrobble)
            Logger.scrobbler.info("Scrobbled to \(service.name, privacy: .public): \(scrobble.artist, privacy: .public) - \(scrobble.track, privacy: .public)")
            return true
        } catch {
            if ScrobbleQueue.isRetryable(error), service.isAuthenticated { // signed out meanwhile: don't replay into the next session
                queue.enqueue(scrobble, for: service.name)
                Logger.scrobbler.error("Scrobble to \(service.name, privacy: .public) failed, queued: \(error.localizedDescription, privacy: .public)")
            } else {
                Logger.scrobbler.error("Scrobble to \(service.name, privacy: .public) dropped: \(error.localizedDescription, privacy: .public)")
            }
            return false
        }
    }

    // MARK: - Event handling

    /// `nil` when playback stops
    func update(_ info: GenericPlaybackInfo?) {
        events.yield(.playback(info, at: now()))
    }

    private func handle(_ event: Event) async {
        switch event {
        case .playback(let info?, let date):
            guard await handle(info, at: date) else { return }
        case .playback(nil, _):
            stop()
        case .refreshCorrections(let date):
            await refreshCorrections(at: date)
        case .barrier(let continuation):
            return continuation.resume()
        }
        broadcast()
    }

    // presence gets the live position so a resume or seek moves the progress bar
    private func broadcast() {
        let position = tracker.position(at: now())
        presence.broadcast(current: current.map { $0.withElapsedTimeSeconds(position ?? $0.elapsedTimeSeconds) }, coverURL: coverImageUrl, coverLookupDone: coverLookupDone)
    }

    /// returns false when nothing changed
    private func handle(_ info: GenericPlaybackInfo, at date: Date) async -> Bool {
        switch tracker.observe(info, at: date, didScrobble: didScrobbleCurrent) {
        case .none:
            return false
        case .newTrack:
            scrobbleTask?.cancel()
            playGeneration += 1
            didScrobbleCurrent = isSamePlay(info, at: date)
            let scrobble = await corrector.corrected(from: info, at: date)
            pendingScrobble = scrobble
            currentInfo = nil
            coverImageUrl = nil
            coverLookupDone = false
            current = scrobble.map(info.withMetadata(from:)) ?? info
            rawCurrent = info
            fetchTrackInfo(for: info, scrobble: scrobble)
            Logger.playback.info("New track (playing: \(info.isPlaying)): \(info.displayName, privacy: .public)")
            if info.isPlaying { announceAndSchedule(info) }
        case .resumed, .paused:
            Logger.playback.info("\(info.isPlaying ? "Resumed" : "Paused", privacy: .public) \(info.displayName, privacy: .public)")
            current = current?.withPlaying(info.isPlaying)
            rawCurrent = rawCurrent?.withPlaying(info.isPlaying)
            scrobbleTask?.cancel()
            if info.isPlaying, !didScrobbleCurrent {
                movePendingStart(to: date, elapsed: info.elapsedTimeSeconds)
                announceAndSchedule(info)
            }
        case .seeked:
            scheduleCommit(for: info)
        case .restarted:
            Logger.playback.info("Restarted \(info.displayName, privacy: .public)")
            current = current?.withPlaying(true)
            rawCurrent = rawCurrent?.withPlaying(true)
            playGeneration += 1
            didScrobbleCurrent = false
            movePendingStart(to: date, elapsed: info.elapsedTimeSeconds)
            announceAndSchedule(info)
        }
        return true
    }

    private func movePendingStart(to date: Date, elapsed: Int) {
        let timestamp = date.addingTimeInterval(-Double(elapsed))
        pendingScrobble = pendingScrobble.map { Scrobble(artist: $0.artist, track: $0.track, album: $0.album, durationSeconds: $0.durationSeconds, timestamp: timestamp) }
    }

    /// a replay can only start after the previous play crossed its threshold, so anything earlier is the same play
    private func isSamePlay(_ info: GenericPlaybackInfo, at date: Date) -> Bool {
        guard let lastScrobbled, lastScrobbled.id == info.id else { return false }
        let start = date.addingTimeInterval(-Double(info.elapsedTimeSeconds))
        return start < lastScrobbled.start.addingTimeInterval(lastScrobbled.threshold)
    }

    private func refreshCorrections(at date: Date) async {
        guard let rawCurrent else { return }
        let info = rawCurrent.withElapsedTimeSeconds(tracker.position(at: date) ?? rawCurrent.elapsedTimeSeconds)
        let scrobble = await corrector.corrected(from: info, at: date)
        pendingScrobble = scrobble
        current = scrobble.map(rawCurrent.withMetadata(from:)) ?? rawCurrent
        fetchTrackInfo(for: rawCurrent, scrobble: scrobble)
        if info.isPlaying, !didScrobbleCurrent { announceAndSchedule(info) }
    }

    private func stop() {
        announcedNowPlaying = nil
        scrobbleTask?.cancel()
        trackInfoTask?.cancel()
        tracker.reset()
        playGeneration += 1
        pendingScrobble = nil
        didScrobbleCurrent = false
        current = nil
        rawCurrent = nil
        currentInfo = nil
        coverImageUrl = nil
        coverLookupDone = false
    }

    func isLoved(_ track: GenericPlaybackInfo) -> Bool {
        lovedChanges.loved(track: track.title, artist: track.artist)
            ?? queue.pendingLoves.last { $0.matches(track: track.title, artist: track.artist) }?.loved
            ?? displayTrackInfo?.track.userScrobbles?.loved
            ?? false
    }

    func setLoved(_ loved: Bool, artist: String, track: String) async throws {
        let change = LovedChange(track: track, artist: artist, loved: loved)
        // siri and the widget can send the state a track already has, so a failure restores what was there
        let playing = nowScrobbling.flatMap { change.matches(track: $0.title, artist: $0.artist) ? $0 : nil }
        let previous = playing.map(isLoved) ?? lovedChanges.loved(track: track, artist: artist) ?? !loved
        record(change)
        do {
            try await lastFM.setLoved(loved, artist: artist, track: track)
            queue.cancelLove(artist: artist, track: track)
        } catch where ScrobbleQueue.isRetryable(error) && lastFM.isAuthenticated {
            queue.enqueueLove(loved, artist: artist, track: track)
        } catch {
            // a newer change already replaced this one
            if lovedChanges.contains(change) { record(LovedChange(track: track, artist: artist, loved: previous)) }
            throw error
        }
    }

    private func record(_ change: LovedChange) {
        lovedChanges = lovedChanges.adding(change)
        lovedOverride = change
        onLovedChange(change)
    }

    @ObservationIgnored private var trackInfoTask: Task<Void, Never>?

    // only the latest fetch may apply, so a slow older one can't overwrite it
    private func fetchTrackInfo(for info: GenericPlaybackInfo, scrobble: Scrobble?) {
        trackInfoTask?.cancel()
        trackInfoTask = Task { [weak self] in
            guard let self else { return }
            let artist = scrobble?.artist ?? info.artist
            do {
                let fetchedInfo = try await self.trackInfo.trackInfo(
                    track: scrobble?.track ?? info.title,
                    artist: artist,
                    album: scrobble?.album ?? info.album,
                    albumArtist: artist == info.artist ? nil : info.artist,
                    username: self.lastFM.username
                )
                guard !Task.isCancelled, self.rawCurrent?.id == info.id else { return }
                self.currentInfo = fetchedInfo
                let resolvedCover = fetchedInfo.album?.cover?.url() ?? fetchedInfo.artist.cover?.url()
                if resolvedCover != self.coverImageUrl {
                    self.coverImageUrl = resolvedCover
                }
                self.coverLookupDone = true
                self.broadcast()
            } catch {
                guard !Task.isCancelled, self.rawCurrent?.id == info.id else { return }
                Logger.epistolares.error("Couldn't fetch track info: \(error.localizedDescription, privacy: .public)")
                self.coverLookupDone = true
                self.broadcast()
            }
        }
    }

    /// sends now playing in order without holding up playback events, then schedules the commit
    private func announceAndSchedule(_ info: GenericPlaybackInfo) {
        if let scrobble = pendingScrobble {
            let generation = playGeneration
            nowPlayingTask = Task { [weak self, previous = nowPlayingTask] in
                await previous?.value
                // skipped past while waiting, the newer track announces itself
                guard let self, self.playGeneration == generation else { return }
                await self.sendNowPlaying(scrobble)
            }
        }
        scheduleCommit(for: info)
    }

    /// schedules the commit for the time left until the listen threshold
    private func scheduleCommit(for info: GenericPlaybackInfo) {
        scrobbleTask?.cancel()
        guard let scrobble = pendingScrobble, info.isPlaying, !didScrobbleCurrent, info.durationSeconds > 0,
              info.durationSeconds >= settings.minTrackSeconds
        else { return }

        let target = min(Double(info.durationSeconds) * settings.scrobbleThreshold, Double(settings.maxScrobbleSeconds))
        let remaining = max(0, target - Double(info.elapsedTimeSeconds))
        let generation = playGeneration

        Logger.playback.info("Scrobble scheduled in \(Int(remaining))s for \(info.displayName, privacy: .public)")

        scrobbleTask = Task { [weak self, sleep] in
            guard (try? await sleep(.seconds(remaining))) != nil, let self, !Task.isCancelled, self.playGeneration == generation else { return }
            Logger.playback.info("Threshold reached, pushing \(scrobble.artist, privacy: .public) — \(scrobble.track, privacy: .public)")
            // marked before the request so a pause/resume while it is in flight can't schedule a second one
            self.didScrobbleCurrent = true
            self.lastScrobbled = (info.id, scrobble.timestamp, target)
            // unstructured so cancelling the schedule never cancels a request in flight
            await Task { await self.commit(scrobble) }.value
        }
    }
}

#if DEBUG
extension ScrobblerManager {
    /// returns once every event sent so far has been handled and its now playing sent
    func settle() async {
        await withCheckedContinuation { events.yield(.barrier($0)) }
        await nowPlayingTask?.value
    }

    static func preview(current: GenericPlaybackInfo? = nil, coverImageUrl: URL? = nil) -> ScrobblerManager {
        let container = try! ModelContainer(
            for: Correction.self, ManualCorrection.self, CachedArtist.self, Settings.self, QueuedScrobble.self, QueuedLove.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        let manager = ScrobblerManager(modelContainer: container, settings: Settings.shared(in: container.mainContext))
        manager.current = current
        manager.rawCurrent = current
        manager.coverImageUrl = coverImageUrl
        manager.presence.broadcast(current: current, coverURL: coverImageUrl)
        return manager
    }
}
#endif

extension ScrobblerManager: TrackLoving {}
