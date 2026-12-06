//
//  ScrobbleQueue.swift
//  Scroblrr
//
//  Created by Renan Martins on 11/2/26.
//

import Foundation
import Network
import SwiftData
import LastFM
import os

// retryable scrobbles and loves are kept until they go through, however long the network is down
@MainActor @Observable
final class ScrobbleQueue {
    private static let baseDelay: TimeInterval = 30
    private static let maxDelay: TimeInterval = 60 * 60

    private(set) var pendingCount = 0
    private(set) var pendingLoves: [LovedChange] = []
    private(set) var isFailing = false

    @ObservationIgnored var love: (Bool, String, String) async throws -> Void = { _, _, _ in }
    // once per batch, so the widget and play counts catch up with scrobbles that were waiting
    @ObservationIgnored var onSent: () -> Void = {}
    @ObservationIgnored private var sentThisPass = false

    @ObservationIgnored private let modelContainer: ModelContainer
    @ObservationIgnored private let services: () -> [any Scrobbable]
    @ObservationIgnored private let sleep: (Duration) async throws -> Void
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var nap: Task<Void, Error>?
    @ObservationIgnored private var isProcessing = false
    @ObservationIgnored private var monitor: NWPathMonitor?

    private var context: ModelContext { modelContainer.mainContext }

    init(modelContainer: ModelContainer, services: @escaping () -> [any Scrobbable], sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.modelContainer = modelContainer
        self.services = services
        self.sleep = sleep
        refreshCount()
        startLoop()
    }

    // retries everything as soon as the device gets back online
    func watchNetwork() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in self?.retryNow() }
        }
        monitor.start(queue: .main)
        self.monitor = monitor
    }

    func retryNow() {
        let scrobbles = (try? context.fetch(FetchDescriptor<QueuedScrobble>())) ?? []
        let loves = (try? context.fetch(FetchDescriptor<QueuedLove>())) ?? []
        guard !scrobbles.isEmpty || !loves.isEmpty else { return }
        for item in scrobbles { item.nextAttempt = .now }
        for item in loves { item.nextAttempt = .now }
        try? context.save()
        nap?.cancel()
        startLoop()
    }

    private func refreshCount() {
        pendingCount = (try? context.fetchCount(FetchDescriptor<QueuedScrobble>())) ?? 0
        pendingLoves = ((try? context.fetch(FetchDescriptor<QueuedLove>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []).map(\.change)
        if pendingCount == 0, pendingLoves.isEmpty { isFailing = false }
    }

    private var isEmpty: Bool {
        ((try? context.fetchCount(FetchDescriptor<QueuedScrobble>())) ?? 0) + ((try? context.fetchCount(FetchDescriptor<QueuedLove>())) ?? 0) == 0
    }

    // only the latest love or unlove of a track is worth sending
    func enqueueLove(_ loved: Bool, artist: String, track: String) {
        deleteLoves(artist: artist, track: track)
        context.insert(QueuedLove(track: track, artist: artist, loved: loved, nextAttempt: Date(timeIntervalSinceNow: Self.backoff(forAttempt: 1))))
        try? context.save()
        isFailing = true
        refreshCount()
        Logger.queue.info("Enqueued \(loved ? "love" : "unlove", privacy: .public) for \(artist, privacy: .public) - \(track, privacy: .public)")
        nap?.cancel()
        startLoop()
    }

    func enqueue(_ scrobble: Scrobble, for serviceName: String) {
        let next = Date(timeIntervalSinceNow: Self.backoff(forAttempt: 1))
        guard let item = try? QueuedScrobble(serviceName: serviceName, scrobble: scrobble, nextAttempt: next, createdAt: Date()) else { return }
        context.insert(item)
        try? context.save()
        isFailing = true
        refreshCount()
        Logger.queue.info("Enqueued scrobble for \(serviceName, privacy: .public), next attempt at \(next, privacy: .public)")
        nap?.cancel()
        startLoop()
    }

    func cancelLove(artist: String, track: String) {
        guard pendingLoves.contains(where: { $0.matches(track: track, artist: artist) }) else { return }
        deleteLoves(artist: artist, track: track)
        try? context.save()
        refreshCount()
    }

    private func deleteLoves(artist: String, track: String) {
        for item in (try? context.fetch(FetchDescriptor<QueuedLove>())) ?? [] where item.change.matches(track: track, artist: artist) {
            context.delete(item)
        }
    }

    func clear(serviceName: String? = nil) {
        for item in (try? context.fetch(FetchDescriptor<QueuedScrobble>())) ?? [] where serviceName == nil || item.serviceName == serviceName {
            context.delete(item)
        }
        if serviceName == nil {
            for item in (try? context.fetch(FetchDescriptor<QueuedLove>())) ?? [] { context.delete(item) }
        }
        try? context.save()
        refreshCount()
    }

    private func startLoop() {
        guard loop == nil, !isEmpty else { return }
        loop = Task { [weak self, sleep] in
            while let delay = await self?.processDue() {
                let nap = Task { try await sleep(.seconds(delay)) }
                self?.nap = nap
                _ = await nap.result
                self?.nap = nil
            }
            self?.loop = nil
        }
    }

    /// returns the delay until the next item, or `nil` when the queue is empty
    func processDue() async -> TimeInterval? {
        let descriptor = FetchDescriptor<QueuedScrobble>(sortBy: [SortDescriptor(\.nextAttempt)])
        if !isProcessing {
            isProcessing = true
            defer { isProcessing = false }
            let due = ((try? context.fetch(descriptor)) ?? []).filter { $0.nextAttempt <= Date() }
            if !due.isEmpty {
                Logger.queue.info("Processing \(due.count) queued scrobble(s)")
            }
            sentThisPass = false
            for item in due {
                await process(item)
            }
            let dueLoves = ((try? context.fetch(FetchDescriptor<QueuedLove>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []).filter { $0.nextAttempt <= Date() }
            for item in dueLoves {
                await process(item)
            }
            if sentThisPass { onSent() }
        }
        let soonest = [
            try? context.fetch(descriptor).first?.nextAttempt,
            try? context.fetch(FetchDescriptor<QueuedLove>(sortBy: [SortDescriptor(\.nextAttempt)])).first?.nextAttempt,
        ].compactMap { $0 }.min()
        guard let soonest else { return nil }
        return max(5, soonest.timeIntervalSinceNow)
    }

    private func process(_ item: QueuedLove) async {
        let (loved, artist, track) = (item.loved, item.artist, item.track)
        var failure: Error?
        do {
            try await love(loved, artist, track)
        } catch {
            failure = error
        }
        guard item.modelContext != nil, !item.isDeleted else { return } // cleared or replaced while sending
        if let error = failure {
            if Self.isCancellation(error), Task.isCancelled { return }
            if Self.isRetryable(error) {
                isFailing = true
                item.attempt += 1
                item.nextAttempt = Date(timeIntervalSinceNow: Self.backoff(forAttempt: item.attempt + 1))
            } else {
                Logger.queue.error("Dropping queued love, it can't succeed: \(error.localizedDescription, privacy: .public)")
                context.delete(item)
            }
        } else {
            isFailing = false
            context.delete(item)
        }
        try? context.save()
        refreshCount()
    }

    private func process(_ item: QueuedScrobble) async {
        guard item.modelContext != nil else { return }
        guard let service = services().first(where: { $0.name == item.serviceName }), let scrobble = item.scrobble else {
            context.delete(item) // unknown service or undecodable payload, can't succeed
            try? context.save()
            refreshCount()
            return
        }

        var failure: Error?
        do {
            try await service.scrobble(scrobble)
        } catch {
            failure = error
        }
        guard item.modelContext != nil, !item.isDeleted else { return } // cleared while submitting

        if let error = failure {
            if Self.isCancellation(error), Task.isCancelled { return } // a real cancel, not a failing request
            if Self.isRetryable(error) {
                isFailing = true
                item.attempt += 1
                item.nextAttempt = Date(timeIntervalSinceNow: Self.backoff(forAttempt: item.attempt + 1))
                Logger.queue.error("Retry \(item.attempt) failed for \(item.serviceName, privacy: .public), next at \(item.nextAttempt, privacy: .public): \(error.localizedDescription, privacy: .public)")
            } else {
                Logger.queue.error("Dropping queued scrobble for \(item.serviceName, privacy: .public), it can't succeed: \(error.localizedDescription, privacy: .public)")
                context.delete(item)
            }
        } else {
            isFailing = false
            sentThisPass = true
            context.delete(item)
            Logger.queue.info("Retry succeeded for \(service.name, privacy: .public): \(scrobble.artist, privacy: .public) - \(scrobble.track, privacy: .public)")
        }
        try? context.save()
        refreshCount()
    }

    static func backoff(forAttempt attempt: Int) -> TimeInterval {
        min(baseDelay * pow(2, Double(max(0, attempt - 1))), maxDelay)
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if case LastFMError.OtherError(let inner) = error { return isCancellation(inner) }
        return error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    static func isRetryable(_ error: Error) -> Bool {
        switch error {
        case is URLError:
            return true
        case ScrobblerError.notAuthenticated:
            return false
        case let lastFM as LastFMError:
            switch lastFM {
            case .NoData:
                return true
            case .OtherError(let inner):
                return inner is URLError
            case .LastFMServiceError(let type, _):
                switch type {
                case .ServiceOffline, .TemporaryProcessingError, .RateLimitExceeded, .OperationFailed:
                    return true
                default:
                    return false // bad params, invalid session key, etc.
                }
            }
        default:
            return true // unknown: prefer not to lose the scrobble
        }
    }
}
