//
//  HistoryEntry.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/4/26.
//

import Foundation

nonisolated struct HistoryEntry: Identifiable, Equatable, Sendable {
    let id: String
    let title, artist: String
    let album: String?
    let coverURL: URL?
    let playedAt: Date
    let loved: Bool
    let trackID, albumID, artistID: String?

    init?(_ item: EpistolaresRecentTracks.Item) {
        guard !item.nowPlaying, let playedAt = item.playedAt else { return nil }
        // server ids are random for scrobbles it can't match, and those are also the only ones with zero plays
        let resolved = item.unresolved != true && (item.track.userScrobbles?.playCount ?? 0) > 0
        id = "\(Int(playedAt.timeIntervalSince1970))|\(item.track.name)|\(item.artist.name)"
        title = item.track.name
        artist = item.artist.name
        album = item.album?.name
        coverURL = item.track.cover?.url(size: 300) ?? item.album?.cover?.url(size: 300)
        self.playedAt = playedAt
        loved = item.track.userScrobbles?.loved ?? false
        trackID = resolved ? item.track.id : nil
        albumID = resolved ? item.album?.id : nil
        artistID = resolved ? item.artist.id : nil
    }
}

nonisolated struct HistoryDay: Identifiable, Equatable, Sendable {
    let day: Date
    let entries: [HistoryEntry]
    var id: Date { day }
}

nonisolated enum HistoryEntries {
    static func merge(_ existing: [HistoryEntry], _ incoming: [HistoryEntry]) -> [HistoryEntry] {
        var seen = Set<String>()
        return (existing + incoming).filter { seen.insert($0.id).inserted }.sorted { $0.playedAt > $1.playedAt }
    }

    static func days(_ entries: [HistoryEntry], calendar: Calendar = .current) -> [HistoryDay] {
        Dictionary(grouping: entries) { calendar.startOfDay(for: $0.playedAt) }
            .sorted { $0.key > $1.key }
            .map { HistoryDay(day: $0.key, entries: $0.value.sorted { $0.playedAt > $1.playedAt }) }
    }
}
