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

    // grouped once per change, not on every render
    private(set) var entries: [HistoryEntry] = [] { didSet { days = HistoryEntries.days(entries) } }
    private(set) var days: [HistoryDay] = []
    private(set) var failure: Failure?
    private(set) var isLoading = false
    private(set) var page = 0

    var hasMore: Bool { page < totalPages }

    @ObservationIgnored private let api: any EpistolaresAPI
    @ObservationIgnored private let username: () -> String?
    @ObservationIgnored private let pageSize: Int
    @ObservationIgnored private var totalPages = 0
    @ObservationIgnored private var loadedUsername: String?
    @ObservationIgnored private var isLoadingMore = false
    @ObservationIgnored private var inFlight = 0
    // bumped by refresh so a page that was already in flight can't land on the new list
    @ObservationIgnored private var generation = 0

    init(api: any EpistolaresAPI = Epistolares(), username: @escaping () -> String?, pageSize: Int = 50) {
        self.api = api
        self.username = username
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
        entries = HistoryEntries.merge([], response.items.compactMap(HistoryEntry.init))
        (page, totalPages, loadedUsername) = (1, response.totalPages, name)
    }

    func loadMore() async {
        guard !isLoadingMore, hasMore, let name = loadedUsername else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let (current, next) = (generation, page + 1)
        guard let response = await fetch(page: next, as: name, failure: .nextPage), current == generation else { return }
        entries = HistoryEntries.merge(entries, response.items.compactMap(HistoryEntry.init))
        (page, totalPages) = (next, response.totalPages)
    }

    // ponytail: only page 1 is merged, so more than a page of scrobbles between merges leaves a gap until a refresh
    func mergeLatest() async {
        let current = generation
        guard page > 0, let name = loadedUsername, let response = await fetch(page: 1, as: name, failure: nil), current == generation else { return }
        entries = HistoryEntries.merge(entries, response.items.compactMap(HistoryEntry.init))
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
