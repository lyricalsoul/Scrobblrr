//
//  ListeningWidget.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/5/26.
//

import AppIntents
import SwiftUI
import Synchronization
import WidgetKit

struct WidgetTrack: Hashable {
    let title, artist: String
    var playedAt: Date?
    var artwork: Data?
    var loved = false

    var key: String { "\(title)|\(artist)|\(playedAt?.timeIntervalSince1970 ?? 0)" }
}

struct ListeningEntry: TimelineEntry {
    var date = Date.now
    var isSignedIn = true
    let nowPlaying: WidgetTrack?
    let recent: [WidgetTrack]
}

extension ListeningEntry {
    static let mock = ListeningEntry(
        nowPlaying: WidgetTrack(title: "Weightless", artist: "Mefjus & Kate McGill", loved: true),
        recent: [
            WidgetTrack(title: "Hear Me", artist: "Mefjus", playedAt: .now.addingTimeInterval(-4 * 60)),
            WidgetTrack(title: "Sientelo", artist: "Mefjus & Camo & Krooked", playedAt: .now.addingTimeInterval(-9 * 60)),
            WidgetTrack(title: "Blizzard", artist: "Fauxliage", playedAt: .now.addingTimeInterval(-15 * 60)),
            WidgetTrack(title: "Glue", artist: "Bicep", playedAt: .now.addingTimeInterval(-21 * 60)),
            WidgetTrack(title: "Opus", artist: "Eric Prydz", playedAt: .now.addingTimeInterval(-30 * 60)),
            WidgetTrack(title: "Strobe", artist: "deadmau5", playedAt: .now.addingTimeInterval(-41 * 60)),
        ]
    )
    static let idle = ListeningEntry(nowPlaying: nil, recent: mock.recent)
    static let signedOut = ListeningEntry(isSignedIn: false, nowPlaying: nil, recent: [])
}

struct ListeningProvider: TimelineProvider {
    func placeholder(in context: Context) -> ListeningEntry { .mock }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (ListeningEntry) -> Void) {
        guard !context.isPreview else { return completion(.mock) }
        Task { completion(await RecentTracksLoader.entry()) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<ListeningEntry>) -> Void) {
        Task {
            let entry = await RecentTracksLoader.entry()
            completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(15 * 60))))
        }
    }
}

struct ListeningWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSync.kind, provider: ListeningProvider()) { entry in
            ListeningView(entry: entry)
                .tint(Color("AccentColor"))
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Listening")
        .description("What you're scrobbling now and what you played recently.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct ListeningView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListeningEntry

    private var recentLimit: Int {
        switch family {
        case .systemSmall: 0
        case .systemMedium: 2
        default: 6
        }
    }

    // when idle, the last played track takes the header
    private var recent: ArraySlice<WidgetTrack> {
        (entry.nowPlaying == nil ? entry.recent.dropFirst() : entry.recent[...]).prefix(recentLimit)
    }

    var body: some View {
        if let track = entry.nowPlaying ?? entry.recent.first {
            let isPlaying = entry.nowPlaying != nil
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        Artwork(data: track.artwork, side: 52)
                        Spacer()
                        StatusGlyph(isPlaying: isPlaying)
                    }
                    Spacer(minLength: 8)
                    Text(track.artist).font(.subheadline).foregroundStyle(.tint).lineLimit(1).widgetAccentable()
                    Text(track.title).font(.title3.weight(.semibold)).lineLimit(1)
                    LoveButton(track: track, compact: false).padding(.top, 8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Artwork(data: track.artwork, side: 56)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(isPlaying ? "Now Scrobbling" : "Last Played")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isPlaying ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                .widgetAccentable()
                            Text(track.title).font(.title3.weight(.semibold)).lineLimit(1)
                            Text(track.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        LoveButton(track: track, compact: true)
                    }
                    if !recent.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(recent, id: \.key) { row($0).frame(maxHeight: .infinity) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        } else {
            Label(entry.isSignedIn ? "Nothing played yet" : "Open Scrobblrr to sign in", systemImage: "music.note")
                .font(.headline)
                .foregroundStyle(.secondary)
        }
    }

    private func row(_ track: WidgetTrack) -> some View {
        HStack(spacing: 10) {
            Artwork(data: track.artwork, side: 34)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(track.title).font(.subheadline.weight(.medium)).lineLimit(1)
                    if track.loved {
                        Image(systemName: "heart.fill").font(.caption2).foregroundStyle(.pink)
                    }
                }
                Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let playedAt = track.playedAt {
                Text(playedAt, format: .dateTime.hour().minute())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct StatusGlyph: View {
    let isPlaying: Bool

    var body: some View {
        Image(systemName: isPlaying ? "waveform" : "clock.fill")
            .font(.title3.weight(.semibold))
            .foregroundStyle(isPlaying ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .widgetAccentable()
            .accessibilityLabel(isPlaying ? "Now Scrobbling" : "Last Played")
    }
}

private struct LoveButton: View {
    let track: WidgetTrack
    let compact: Bool

    private var symbol: String { track.loved ? "heart.slash.fill" : "heart.fill" }

    var body: some View {
        Button(intent: LoveTrackIntent(track: track.title, artist: track.artist, loved: !track.loved)) {
            if compact {
                Image(systemName: symbol)
                    .font(.title3)
                    .frame(width: 40, height: 40)
            } else {
                Label(track.loved ? "Unlove" : "Love", systemImage: symbol)
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(track.loved ? AnyShapeStyle(.pink) : AnyShapeStyle(.primary))
        .background(.fill.secondary, in: .capsule)
        .contentTransition(.symbolEffect(.replace))
        .invalidatableContent()
        .accessibilityLabel(track.loved ? "Unlove" : "Love")
    }
}

private struct Artwork: View {
    let data: Data?
    let side: CGFloat

    var body: some View {
        Group {
            if let image = data.flatMap(Image.init(data:)) {
                image.resizable().widgetAccentedRenderingMode(.accentedDesaturated).scaledToFill()
            } else {
                Rectangle()
                    .fill(.fill.quaternary)
                    .overlay(Image(systemName: "music.note").font(.system(size: side * 0.4)).foregroundStyle(.secondary))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side / 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: side / 6, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
    }
}

private extension Image {
    init?(data: Data) {
        #if canImport(UIKit)
        guard let image = UIImage(data: data) else { return nil }
        self.init(uiImage: image)
        #else
        guard let image = NSImage(data: data) else { return nil }
        self.init(nsImage: image)
        #endif
    }
}

enum RecentTracksLoader {
    private struct Response: Decodable {
        let items: [Item]

        struct Item: Decodable {
            let nowPlaying: Bool
            let playedAt: Date?
            let track: Track
            let album: Named?
            let artist: Named
        }

        struct Track: Decodable {
            let name: String
            let cover: Cover?
            let userScrobbles: UserScrobbles?
        }

        struct UserScrobbles: Decodable {
            let loved: Bool?
        }

        struct Named: Decodable {
            let name: String
            let cover: Cover?
        }

        struct Cover: Decodable {
            let defaultURL: String?
            let template: String?

            var url: URL? {
                template.flatMap { URL(string: $0.replacingOccurrences(of: "{w}x{h}", with: "160x160")) } ?? defaultURL.flatMap { URL(string: $0) }
            }
        }
    }

    private struct Fetched {
        let tracks: [WidgetTrack]
        let playing: Int?
        let at: Date
    }

    // snapshots and timelines can load at the same time
    private static let last = Mutex<Fetched?>(nil)

    static func entry() async -> ListeningEntry {
        guard let username = WidgetSync.username else { return .signedOut }
        let override = WidgetSync.lovedOverride
        let cached = last.withLock { $0 }
        // a reload caused by a love only needs the new state, not a refetch
        if let cached, let override, override.at > cached.at, Date.now.timeIntervalSince(cached.at) < 5 * 60 {
            return entry(from: cached, applying: override)
        }
        guard let fetched = await fetch(username: username) else {
            return cached.map { entry(from: $0, applying: override) } ?? ListeningEntry(nowPlaying: nil, recent: [])
        }
        last.withLock { $0 = fetched }
        return entry(from: fetched, applying: override)
    }

    private static func entry(from fetched: Fetched, applying override: LovedChange?) -> ListeningEntry {
        let tracks = fetched.tracks.map { track in
            guard let override, override.matches(track: track.title, artist: track.artist) else { return track }
            var copy = track
            copy.loved = override.loved
            return copy
        }
        return ListeningEntry(
            nowPlaying: fetched.playing.map { tracks[$0] },
            recent: tracks.enumerated().filter { $0.offset != fetched.playing }.map(\.element)
        )
    }

    private static func fetch(username: String) async -> Fetched? {
        var components = URLComponents(url: Constants.epistolaresBaseURL.appendingPathComponent("/user/recent-tracks"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "username", value: username), URLQueryItem(name: "limit", value: "8")]
        do {
            let (data, _) = try await URLSession.shared.data(from: components.url!)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let items = try decoder.decode(Response.self, from: data).items
            let tracks = await withTaskGroup(of: (Int, WidgetTrack).self) { group in
                for (index, item) in items.enumerated() {
                    group.addTask {
                        let cover = item.track.cover?.url ?? item.album?.cover?.url
                        let artwork = if let cover { try? await URLSession.shared.data(from: cover).0 } else { Data?.none }
                        return (index, WidgetTrack(title: item.track.name, artist: item.artist.name, playedAt: item.playedAt, artwork: artwork, loved: item.track.userScrobbles?.loved ?? false))
                    }
                }
                return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
            }
            return Fetched(tracks: items.indices.compactMap { tracks[$0] }, playing: items.firstIndex(where: \.nowPlaying), at: .now)
        } catch {
            return nil
        }
    }
}

#Preview("Playing", as: .systemMedium) {
    ListeningWidget()
} timeline: {
    ListeningEntry.mock
}

#Preview("Small", as: .systemSmall) {
    ListeningWidget()
} timeline: {
    ListeningEntry.mock
    ListeningEntry.idle
}

#Preview("Large", as: .systemLarge) {
    ListeningWidget()
} timeline: {
    ListeningEntry.mock
    ListeningEntry.idle
    ListeningEntry.signedOut
}
