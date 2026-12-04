//
//  OverviewView.swift
//  Scrobblr
//
//  Created by Renan Martins on 6/29/26.
//

import SwiftUI
import SwiftData
import CachedAsyncImage

struct OverviewView: View {
    let manager: ScrobblerManager
    @State private var correctionsTrack: GenericPlaybackInfo?
    @State private var lovedOverride: (title: String, artist: String, loved: Bool)?
    @State private var history: RecentHistoryModel
    #if os(macOS)
    @State private var size = CGSize.zero
    #else
    @State private var wideCoverSide: CGFloat?
    #endif

    init(manager: ScrobblerManager) {
        self.manager = manager
        _history = State(initialValue: RecentHistoryModel(username: { manager.lastFM.username }, setLoved: { try await manager.lastFM.setLoved($0, artist: $1, track: $2) }))
    }

    var body: some View {
        content
            .navigationTitle("Your Music")
            .task(id: manager.lastFM.username) { await history.refreshIfNeeded() }
            .task(id: manager.scrobblesCommitted) { if manager.scrobblesCommitted > 0 { await history.mergeLatest() } }
            .sheet(item: $correctionsTrack) { track in
                CorrectionQuickEditSheet(track: track, manager: manager)
            }
    }

    @ViewBuilder
    private var content: some View {
        #if os(macOS)
        historyList(inset: 28) {
            if let track = manager.displayInfo {
                macCard(for: track, in: size)
            } else {
                nothingPlaying
            }
        }
        .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
        #else
        Group {
            if let track = manager.current, let wideCoverSide {
                wideColumns(for: track, side: wideCoverSide)
            } else {
                historyList(inset: 24, maxWidth: 520) {
                    if let track = manager.current {
                        iosCard(for: track)
                    } else {
                        nothingPlaying
                    }
                }
            }
        }
        // only the wide layout depends on size, so collapsing the title mid-scroll doesn't re-render the page
        .onGeometryChange(for: CGFloat?.self) { InfoMetrics.isWide($0.size) ? InfoMetrics.macCoverSide(for: $0.size) : nil } action: { wideCoverSide = $0 }
        #endif
    }

    // a native list, because a lazy stack re-measures rows and leaves the large title expanded over the content
    private func historyList(inset: CGFloat, maxWidth: CGFloat = .infinity, @ViewBuilder top: () -> some View) -> some View {
        GlassEffectContainer {
        List {
            Group {
                top()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                HistorySections(model: history, inset: inset, onCorrect: correct) { entry in
                    Task { await history.setLoved(!entry.loved, title: entry.title, artist: entry.artist) }
                }
            }
            .frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await history.refresh() }
        }
    }

    // hstacks instead of labels, a list restyles labels with a fixed icon column
    private var nothingPlaying: some View {
        HStack(spacing: 6) {
            Image(systemName: "music.note")
            Text("Nothing playing right now")
        }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
    }

    private func isLoved(_ track: GenericPlaybackInfo) -> Bool {
        if let lovedOverride, lovedOverride.title == track.title, lovedOverride.artist == track.artist { return lovedOverride.loved }
        return manager.displayTrackInfo?.track.userScrobbles?.loved ?? false
    }

    private func toggleLoved(_ track: GenericPlaybackInfo, loved: Bool) {
        lovedOverride = (track.title, track.artist, loved)
        Task {
            if await !history.setLoved(loved, title: track.title, artist: track.artist) {
                lovedOverride = (track.title, track.artist, !loved)
            }
        }
    }

    private func correct(_ entry: HistoryEntry) {
        correctionsTrack = GenericPlaybackInfo(title: entry.title, artist: entry.artist, album: entry.album, durationSeconds: 0, elapsedTimeSeconds: 0, isPlaying: false, coverURL: entry.coverURL)
    }

    // MARK: - Cards

    #if os(macOS)
    private func macCard(for track: GenericPlaybackInfo, in size: CGSize) -> some View {
        let side = InfoMetrics.macCoverSide(for: size)

        return HStack(alignment: .top, spacing: 28) {
            albumArtImage
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(radius: 18, y: 10)

            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    if let device = manager.displayDeviceName {
                        HStack(spacing: 4) {
                            Image(systemName: track.isPlaying ? "iphone" : "pause.fill")
                            Text(track.isPlaying ? "Playing on \(device)" : "Paused on \(device)")
                        }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    header(for: track)
                }
                Spacer(minLength: 16)
                statsCard(for: track)
            }
            .frame(maxWidth: .infinity, minHeight: side, maxHeight: side, alignment: .topLeading)
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
    #else
    private func wideColumns(for track: GenericPlaybackInfo, side: CGFloat) -> some View {
        HStack(spacing: 28) {
            albumArtImage
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(radius: 18, y: 10)

            historyList(inset: 0) {
                VStack(alignment: .leading, spacing: 32) {
                    header(for: track, leading: true, large: true)
                    statsCard(for: track)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.vertical, 16)
            }
        }
        .padding(.horizontal, 28)
        .frame(maxHeight: .infinity)
    }

    private func iosCard(for track: GenericPlaybackInfo) -> some View {
        VStack(spacing: 24) {
            albumArtImage
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 360)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(radius: 16, y: 10)

            header(for: track)
            statsCard(for: track)
        }
        .padding(24)
    }
    #endif

    // MARK: - Header (title + artist)

    private func header(for track: GenericPlaybackInfo, leading: Bool = InfoMetrics.titleAlignment == .leading, large: Bool = false) -> some View {
        VStack(alignment: leading ? .leading : .center, spacing: 4) {
            #if os(iOS)
            if !track.isPlaying {
                HStack(spacing: 4) {
                    Image(systemName: "pause.fill")
                    Text("Paused")
                }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            #endif
            Text(track.title)
                .font((large ? Font.largeTitle : .title).weight(.bold))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .textSelection(.enabled)

            HStack(spacing: 6) {
                Text(track.artist)
                    .font(large ? .title2 : .title3)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .textSelection(.enabled)

                Button {
                    correctionsTrack = (track.id == manager.current?.id) ? (manager.rawCurrent ?? track) : track
                } label: {
                    Image(systemName: "pencil.circle")
                        .font(large ? .title2 : .title3)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                let loved = isLoved(track)
                Button {
                    toggleLoved(track, loved: !loved)
                } label: {
                    Image(systemName: loved ? "heart.fill" : "heart")
                        .font(large ? .title2 : .title3)
                        .foregroundStyle(loved ? AnyShapeStyle(.pink) : AnyShapeStyle(.secondary))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loved ? "Unlove" : "Love")
            }
        }
        .multilineTextAlignment(leading ? .leading : .center)
        .frame(maxWidth: .infinity, alignment: leading ? .leading : .center)
    }

    // MARK: - Stats card

    private func statsCard(for track: GenericPlaybackInfo) -> some View {
        VStack(spacing: 0) {
            StatRow(
                leading: iconBadge("music.note"),
                title: track.title,
                count: manager.currentTrackScrobbles
            )
            .infoLink(manager.displayTrackInfo?.track.id.map { .track(id: $0, name: track.title) })

            if let album = track.album, !album.isEmpty {
                rowDivider
                StatRow(
                    leading: coverThumb(size: 34),
                    title: album,
                    count: manager.currentAlbumScrobbles
                )
                .infoLink(manager.displayTrackInfo?.album?.id.map { .album(id: $0, name: album) })
            }

            rowDivider
            StatRow(
                leading: artistPhoto(size: 34),
                title: track.artist,
                count: manager.currentArtistScrobbles
            )
            .infoLink(manager.displayTrackInfo?.artist.id.map { .artist(id: $0, name: track.artist) })
        }
        .glassEffect(in: .rect(cornerRadius: 14))
    }

    private var rowDivider: some View {
        Divider().padding(.leading, 60)
    }

    // MARK: - Pieces

    private var resolvedCoverURL: URL? {
        #if os(macOS)
        manager.displayCoverURL
        #else
        manager.coverImageUrl
        #endif
    }

    /// raw cover image, callers apply the frame and clip they need
    private var albumArtImage: some View {
        CachedAsyncImage(url: resolvedCoverURL) { image in
            image
                .resizable()
                .aspectRatio(contentMode: .fill)
        } placeholder: {
            Rectangle()
                .fill(.quaternary)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: 56))
                        .foregroundStyle(.secondary)
                )
        }
        .id(resolvedCoverURL)
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.4), value: resolvedCoverURL)
    }

    private func coverThumb(size: CGFloat) -> some View {
        RemoteThumbnail(url: manager.albumOnlyCoverURL, side: size) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.tint.opacity(0.15))
                .overlay(Image(systemName: "square.stack").foregroundStyle(.tint))
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func iconBadge(_ symbol: String) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(.tint.opacity(0.15))
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.tint)
            )
            .frame(width: 34, height: 34)
    }

    private func artistPhoto(size: CGFloat) -> some View {
        RemoteThumbnail(url: manager.currentArtistCoverURL, side: size) {
            Circle()
                .fill(.quaternary)
                .overlay(Image(systemName: "person.fill").foregroundStyle(.secondary))
        }
        .clipShape(Circle())
    }
}

// MARK: - Stat row

private struct StatRow<Leading: View>: View {
    let leading: Leading
    let title: String
    let count: Int?

    var body: some View {
        HStack(spacing: 12) {
            leading
            Text(title)
                .font(.body)
                .lineLimit(1)
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 0) {
                Text(count?.formatted(.number) ?? "—")
                    .font(.body.weight(.semibold).monospacedDigit())
                Text("scrobbles")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

#if DEBUG
#Preview {
    let track = GenericPlaybackInfo(
        title: "Underdressed at the Symphony",
        artist: "Faye Webster",
        album: "Underdressed at the Symphony",
        durationSeconds: 200,
        elapsedTimeSeconds: 42,
        isPlaying: true
    )
    let cover = URL(string: "https://m.media-amazon.com/images/I/91RKxwbtb8L._UF1000,1000_QL80_.jpg")

    OverviewView(manager: .preview(current: track, coverImageUrl: cover))
        .preferredColorScheme(.dark)
}
#endif
