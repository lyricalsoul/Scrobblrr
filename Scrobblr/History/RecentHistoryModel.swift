//
//  RecentHistoryModel.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/4/26.
//

import Foundation
import os

@MainActor @Observable
final class RecentHistoryModel {
    enum Failure: Equatable { case firstPage, nextPage }

    private(set) var entries: [HistoryEntry] = [] { didSet { days = HistoryEntries.days(entries) } }
    private(set) var days: [HistoryDay] = []
    private(set) var failure: Failure?
    private(set) var isLoading = false
    private(set) var loveFailed = false
    private(set) var page = 0

    var hasMore: Bool { page < totalPages }

    @ObservationIgnored private let api: any EpistolaresAPI
    @ObservationIgnored private let username: () -> String?
    @ObservationIgnored private let lastFMSetLoved: (Bool, String, String) async throws -> Void
    @ObservationIgnored private let pageSize: Int
    @ObservationIgnored private var totalPages = 0
    @ObservationIgnored private var loadedUsername: String?
    @ObservationIgnored private var isLoadingMore = false
    @ObservationIgnored private var inFlight = 0
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var lovedChange: LovedChange?

    init(api: any EpistolaresAPI = Epistolares(), username: @escaping () -> String?, pageSize: Int = 50, setLoved: @escaping (Bool, String, String) async throws -> Void = { _, _, _ in }) {
        self.api = api
        self.username = username
        self.lastFMSetLoved = setLoved
        self.pageSize = pageSize
    }

    func refreshIfNeeded() async {
        guard username() == nil || username() != loadedUsername || entries.isEmpty else { return }
        await refresh()
    }

    func refresh() async {
        generation += 1
        let current = generation
        guard let name = username() else {
            (entries, page, totalPages, failure, loadedUsername) = ([], 0, 0, nil, nil)
            return
        }
        guard let response = await fetch(page: 1, as: name, failure: .firstPage), current == generation else { return }
        entries = withLovedChange(HistoryEntries.merge([], response.items.compactMap(HistoryEntry.init)))
        (page, totalPages, loadedUsername) = (1, response.totalPages, name)
    }

    func loadMore() async {
        guard !isLoadingMore, hasMore, let name = loadedUsername else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let (current, next) = (generation, page + 1)
        guard let response = await fetch(page: next, as: name, failure: .nextPage), current == generation else { return }
        entries = withLovedChange(HistoryEntries.merge(entries, response.items.compactMap(HistoryEntry.init)))
        (page, totalPages) = (next, response.totalPages)
    }

    func mergeLatest() async {
        let current = generation
        guard page > 0, let name = loadedUsername, let response = await fetch(page: 1, as: name, failure: nil), current == generation else { return }
        entries = withLovedChange(HistoryEntries.merge(entries, response.items.compactMap(HistoryEntry.init)))
    }

    @discardableResult
    func setLoved(_ loved: Bool, title: String, artist: String) async -> Bool {
        loveFailed = false
        mark(title, artist, loved: loved)
        do {
            try await lastFMSetLoved(loved, artist, title)
            return true
        } catch {
            Logger.scrobbler.error("Couldn't change loved state: \(error.localizedDescription, privacy: .public)")
            mark(title, artist, loved: !loved)
            loveFailed = true
            return false
        }
    }

    /// marks a love made elsewhere, and keeps it over stale pages while epistolares catches up
    func apply(_ change: LovedChange) {
        lovedChange = change
        entries = withLovedChange(entries)
    }

    private func mark(_ title: String, _ artist: String, loved: Bool) {
        apply(LovedChange(track: title, artist: artist, loved: loved))
    }

    private func withLovedChange(_ entries: [HistoryEntry]) -> [HistoryEntry] {
        guard let lovedChange, Date.now.timeIntervalSince(lovedChange.at) < LovedChange.trustedFor else { return entries }
        return entries.map { var copy = $0; if lovedChange.matches(track: copy.title, artist: copy.artist) { copy.loved = lovedChange.loved }; return copy }
    }

    private func fetch(page: Int, as username: String, failure: Failure?) async -> EpistolaresRecentTracks? {
        inFlight += 1
        isLoading = true
        defer { inFlight -= 1; isLoading = inFlight > 0 }
        do {
            let response = try await api.recentTracks(username: username, limit: pageSize, page: page)
            if failure != nil { self.failure = nil }
            return response
        } catch is CancellationError {
            return nil
        } catch let error as URLError where error.code == .cancelled {
            return nil
        } catch {
            Logger.epistolares.error("Couldn't fetch history page \(page): \(error.localizedDescription, privacy: .public)")
            if let failure { self.failure = failure }
            return nil
        }
    }
}
