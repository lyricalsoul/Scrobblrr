//
//  RecentHistoryTests.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/4/26.
//

import Testing
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import Scrobblr

func historyItem(_ title: String = "Song", artist: String = "Artist", at seconds: TimeInterval = 1_000_000, nowPlaying: Bool = false, playCount: Int = 3, unresolved: Bool? = nil, trackID: String = "t") -> EpistolaresRecentTracks.Item {
    EpistolaresRecentTracks.Item(
        nowPlaying: nowPlaying,
        playedAt: nowPlaying ? nil : Date(timeIntervalSince1970: seconds),
        unresolved: unresolved,
        track: .init(id: trackID, name: title, cover: nil, listeners: 0, scrobbles: 0, tags: [], userScrobbles: .init(playCount: playCount, loved: false)),
        album: .init(id: "al", name: "Album", cover: nil, listeners: 0, scrobbles: 0, userScrobbles: nil),
        artist: .init(id: "ar", name: artist, cover: nil, listeners: 0, scrobbles: 0, userScrobbles: nil)
    )
}

@Suite struct HistoryEntryTests {
    @Test func nowPlayingIsDropped() {
        #expect(HistoryEntry(historyItem(nowPlaying: true)) == nil)
    }

    @Test func unresolvedFlagHidesIDs() throws {
        let entry = try #require(HistoryEntry(historyItem(unresolved: true)))
        #expect(entry.trackID == nil && entry.albumID == nil && entry.artistID == nil)
    }

    @Test func zeroPlayCountCountsAsUnresolved() throws {
        #expect(try #require(HistoryEntry(historyItem(playCount: 0))).trackID == nil)
    }

    @Test func resolvedKeepsIDs() throws {
        let entry = try #require(HistoryEntry(historyItem()))
        #expect(entry.trackID == "t" && entry.albumID == "al" && entry.artistID == "ar")
    }

    @Test func idIgnoresServerIDs() {
        #expect(HistoryEntry(historyItem(trackID: "a"))?.id == HistoryEntry(historyItem(trackID: "b"))?.id)
    }

    @Test func mergeDropsDuplicates() {
        let (a, b, c) = (HistoryEntry(historyItem("a", at: 1))!, HistoryEntry(historyItem("b", at: 2))!, HistoryEntry(historyItem("c", at: 3))!)
        #expect(HistoryEntries.merge([c, b], [b, a]) == [c, b, a])
    }

    @Test func daysGroupsNewestFirst() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let dec4 = Date(timeIntervalSince1970: 1_796_342_400) // 2026-12-04 00:00 utc
        let entries = [10.0, 9.0, -1.0].map { HistoryEntry(historyItem("s\($0)", at: dec4.timeIntervalSince1970 + $0 * 3600))! }
        let days = HistoryEntries.days(entries, calendar: calendar)
        #expect(days.count == 2)
        #expect(days.first?.entries.count == 2)
        #expect(days.first?.day == dec4)
    }
}

@MainActor @Suite struct RecentHistoryModelTests {
    private func page(_ number: Int, of total: Int, _ items: [EpistolaresRecentTracks.Item]) -> Result<EpistolaresRecentTracks, Error> {
        .success(EpistolaresRecentTracks(page: number, totalPages: total, total: items.count, items: items))
    }

    private func model(_ api: FakeEpistolares, username: String? = "u") -> RecentHistoryModel {
        RecentHistoryModel(api: api, username: { username })
    }

    @Test func refreshLoadsFirstPage() async {
        let api = FakeEpistolares()
        api.state.mutate { $0.recentPages[1] = page(1, of: 3, [historyItem("b", at: 2), historyItem("a", at: 1)]) }
        let history = model(api)
        await history.refresh()
        #expect(history.entries.map(\.title) == ["b", "a"])
        #expect(history.hasMore)
        #expect(api.state.value.requestedPages == [1])
    }

    @Test func loadMoreAppendsNextPage() async {
        let api = FakeEpistolares()
        api.state.mutate {
            $0.recentPages[1] = page(1, of: 2, [historyItem("c", at: 3)])
            $0.recentPages[2] = page(2, of: 2, [historyItem("b", at: 2)])
        }
        let history = model(api)
        await history.refresh()
        await history.loadMore()
        #expect(history.entries.map(\.title) == ["c", "b"])
        #expect(api.state.value.requestedPages == [1, 2])
        #expect(!history.hasMore)
    }

    @Test func loadMoreStopsAtLastPage() async {
        let api = FakeEpistolares()
        api.state.mutate { $0.recentPages[1] = page(1, of: 1, [historyItem()]) }
        let history = model(api)
        await history.refresh()
        await history.loadMore()
        #expect(api.state.value.requestedPages == [1])
    }

    @Test func firstPageFailureSetsFailure() async {
        let api = FakeEpistolares()
        let history = model(api)
        await history.refresh()
        #expect(history.failure == .firstPage)
        #expect(history.entries.isEmpty)
    }

    @Test func nextPageFailureKeepsEntries() async {
        let api = FakeEpistolares()
        api.state.mutate { $0.recentPages[1] = page(1, of: 2, [historyItem()]) }
        let history = model(api)
        await history.refresh()
        await history.loadMore()
        #expect(history.failure == .nextPage)
        #expect(history.entries.count == 1)
    }

    @Test func scrobbleRefreshKeepsLoadedPages() async {
        let api = FakeEpistolares()
        api.state.mutate {
            $0.recentPages[1] = page(1, of: 2, [historyItem("c", at: 3)])
            $0.recentPages[2] = page(2, of: 2, [historyItem("b", at: 2)])
        }
        let history = model(api)
        await history.refresh()
        await history.loadMore()
        api.state.mutate { $0.recentPages[1] = page(1, of: 2, [historyItem("d", at: 4), historyItem("c", at: 3)]) }
        await history.mergeLatest()
        #expect(history.entries.map(\.title) == ["d", "c", "b"])
    }

    @Test func noUsernameMakesNoRequest() async {
        let api = FakeEpistolares()
        let history = model(api, username: nil)
        await history.refresh()
        #expect(api.state.value.requestedPages.isEmpty)
        #expect(history.failure == nil)
        #expect(history.entries.isEmpty)
    }

    @Test func cancelledFetchSetsNoFailure() async {
        let api = FakeEpistolares()
        api.state.mutate {
            $0.recentPages[1] = page(1, of: 2, [historyItem()])
            $0.recentPages[2] = .failure(URLError(.cancelled))
        }
        let history = model(api)
        await history.refresh()
        await history.loadMore()
        #expect(history.failure == nil)
    }

    @Test func refreshDuringLoadMoreDropsStalePage() async {
        let api = FakeEpistolares()
        let gate = Gate()
        api.state.mutate {
            $0.recentPages[1] = page(1, of: 5, [historyItem("c", at: 3)])
            $0.recentPages[2] = page(2, of: 5, [historyItem("b", at: 2)])
        }
        let history = model(api)
        await history.refresh()
        api.state.mutate { $0.recentGate = { page in if page == 2 { await gate.wait() } } }
        let slow = Task { await history.loadMore() }
        while gate.entered == 0 { await Task.yield() }
        await history.refresh()
        gate.open()
        await slow.value
        #expect(history.page == 1)
        #expect(history.entries.map(\.title) == ["c"])
    }

    @Test func signOutClearsEntries() async {
        let api = FakeEpistolares()
        api.state.mutate { $0.recentPages[1] = page(1, of: 2, [historyItem()]) }
        var name: String? = "u"
        let history = RecentHistoryModel(api: api, username: { name })
        await history.refresh()
        name = nil
        await history.refreshIfNeeded()
        #expect(history.entries.isEmpty)
        #expect(!history.hasMore)
    }

    @Test func usernameChangeRefreshes() async {
        let api = FakeEpistolares()
        api.state.mutate { $0.recentPages[1] = page(1, of: 1, [historyItem()]) }
        var name: String? = "u"
        let history = RecentHistoryModel(api: api, username: { name })
        await history.refreshIfNeeded()
        await history.refreshIfNeeded()
        name = "v"
        await history.refreshIfNeeded()
        #expect(api.state.value.requestedPages == [1, 1])
    }

    @Test func duplicatePageStillAdvances() async {
        let api = FakeEpistolares()
        api.state.mutate {
            $0.recentPages[1] = page(1, of: 3, [historyItem()])
            $0.recentPages[2] = page(2, of: 3, [historyItem()])
        }
        let history = model(api)
        await history.refresh()
        await history.loadMore()
        #expect(history.page == 2)
    }

    @Test func setLovedFlipsEveryPlayOfTheTrack() async {
        let api = FakeEpistolares()
        api.state.mutate { $0.recentPages[1] = page(1, of: 1, [historyItem("a", at: 3), historyItem("b", at: 2), historyItem("a", at: 1)]) }
        let calls = Locked<[Bool]>([])
        let history = RecentHistoryModel(api: api, username: { "u" }, setLoved: { loved, _, _ in calls.value.append(loved) })
        await history.refresh()
        let first = try! #require(history.entries.first)
        #expect(await history.setLoved(true, title: first.title, artist: first.artist))
        #expect(history.entries.map(\.loved) == [true, false, true])
        #expect(history.days.flatMap(\.entries).map(\.loved) == [true, false, true])
        #expect(calls.value == [true])
    }

    @Test func applyMarksPlaysLovedElsewhere() async {
        let api = FakeEpistolares()
        api.state.mutate { $0.recentPages[1] = page(1, of: 1, [historyItem("a", at: 2), historyItem("b", at: 1)]) }
        let history = model(api)
        await history.refresh()
        let first = try! #require(history.entries.first)
        history.apply(LovedChange(track: first.title.uppercased(), artist: first.artist.uppercased(), loved: true))
        #expect(history.entries.map(\.loved) == [true, false])
    }

    @Test func refreshKeepsARecentLoveOverStaleData() async {
        let api = FakeEpistolares()
        api.state.mutate { $0.recentPages[1] = page(1, of: 1, [historyItem("a", at: 1)]) }
        let history = model(api)
        await history.refresh()
        let entry = try! #require(history.entries.first)
        history.apply(LovedChange(track: entry.title, artist: entry.artist, loved: true))
        await history.refresh()
        #expect(history.entries.first?.loved == true)
    }

    @Test func refreshKeepsEveryRecentLove() async {
        let api = FakeEpistolares()
        api.state.mutate { $0.recentPages[1] = page(1, of: 1, [historyItem("a", at: 2), historyItem("b", at: 1)]) }
        let history = model(api)
        await history.refresh()
        for entry in history.entries { history.apply(LovedChange(track: entry.title, artist: entry.artist, loved: true)) }
        await history.refresh()
        #expect(history.entries.map(\.loved) == [true, true])
    }

    @Test func setLovedRevertsWhenLastFMFails() async {
        let api = FakeEpistolares()
        api.state.mutate { $0.recentPages[1] = page(1, of: 1, [historyItem("a", at: 1)]) }
        let history = RecentHistoryModel(api: api, username: { "u" }, setLoved: { _, _, _ in throw URLError(.notConnectedToInternet) })
        await history.refresh()
        let entry = try! #require(history.entries.first)
        #expect(await !history.setLoved(true, title: entry.title, artist: entry.artist))
        #expect(history.entries.first?.loved == false)
        #expect(history.loveFailed)
    }

    @Test func daysFollowEntries() async {
        let api = FakeEpistolares()
        api.state.mutate { $0.recentPages[1] = page(1, of: 1, [historyItem("b", at: 2), historyItem("a", at: 1)]) }
        let history = model(api)
        await history.refresh()
        #expect(history.days.flatMap(\.entries).map(\.title) == ["b", "a"])
    }
}

@Suite struct ThumbnailsTests {
    @Test func downsampleShrinksToMaxPixel() throws {
        let context = try #require(CGContext(data: nil, width: 1000, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        let thumb = try #require(Thumbnails.downsample(data as Data, maxPixel: 100))
        #expect(max(thumb.width, thumb.height) == 100)
    }

    @Test func blurredSoftensEdges() throws {
        let context = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 64))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 32, y: 0, width: 32, height: 64))
        let image = try #require(context.makeImage())
        let blurred = try #require(Thumbnails.blurred(image))
        #expect(blurred.width == 64 && blurred.height == 64)
        let probe = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 64 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        probe.draw(blurred, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        let pixels = try #require(probe.data).assumingMemoryBound(to: UInt8.self)
        let red = Int(pixels[(32 * 64 + 31) * 4])
        #expect((40...215).contains(red))
    }
}
