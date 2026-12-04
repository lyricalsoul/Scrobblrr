//
//  HistorySections.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/4/26.
//

import SwiftUI

struct HistorySections: View {
    let model: RecentHistoryModel
    var inset: CGFloat = 0
    let onCorrect: (HistoryEntry) -> Void
    var onLove: (HistoryEntry) -> Void = { _ in }
    @Environment(\.openInfo) private var openInfo
    @Namespace private var glass

    var body: some View {
        ForEach(model.days) { day in
            Text(Self.title(for: day.day))
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .historyRow(inset: inset, bottom: 10)
            // one row per track so long-press picks a single track; each row draws its slice of the card
            ForEach(day.entries) { entry in
                let isFirst = entry.id == day.entries.first?.id
                let isLast = entry.id == day.entries.last?.id
                let shape = UnevenRoundedRectangle(topLeadingRadius: isFirst ? 14 : 0, bottomLeadingRadius: isLast ? 14 : 0, bottomTrailingRadius: isLast ? 14 : 0, topTrailingRadius: isFirst ? 14 : 0)
                VStack(spacing: 0) {
                    if !isFirst { Divider().padding(.leading, 60) }
                    HistoryRow(entry: entry)
                        .infoLink(entry.trackID.map { .track(id: $0, name: entry.title) })
                }
                #if os(iOS)
                .contentShape(.contextMenuPreview, shape)
                #endif
                // must come before the glass or it never fires
                .contextMenu { menu(for: entry) }
                .glassEffect(.regular, in: .rect(cornerRadius: 14))
                .glassEffectUnion(id: day.day, namespace: glass)
                .historyRow(inset: inset, bottom: isLast ? 24 : 0)
            }
        }

        if let failure = model.failure {
            VStack(alignment: .leading, spacing: 8) {
                Text("Couldn't load your history.").foregroundStyle(.secondary)
                Button("Try Again") {
                    Task { failure == .firstPage ? await model.refresh() : await model.loadMore() }
                }
            }
            .historyRow(inset: inset)
        } else if model.hasMore || (model.isLoading && model.entries.isEmpty) {
            ProgressView()
                .frame(maxWidth: .infinity)
                .historyRow(inset: inset)
                .task(id: model.page) { await model.loadMore() }
        }
    }

    @ViewBuilder
    private func menu(for entry: HistoryEntry) -> some View {
        if let id = entry.trackID {
            Button("Track Info", systemImage: "music.note") { openInfo?(.track(id: id, name: entry.title)) }
        }
        if let id = entry.albumID, let album = entry.album {
            Button("Go to Album", systemImage: "square.stack") { openInfo?(.album(id: id, name: album)) }
        }
        if let id = entry.artistID {
            Button("Go to Artist", systemImage: "music.mic") { openInfo?(.artist(id: id, name: entry.artist)) }
        }
        Button(entry.loved ? "Unlove" : "Love", systemImage: entry.loved ? "heart.slash" : "heart") { onLove(entry) }
        Divider()
        Button("Add Correction", systemImage: "pencil") { onCorrect(entry) }
    }

    static func title(for day: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(day) { return String(localized: "Today") }
        if calendar.isDateInYesterday(day) { return String(localized: "Yesterday") }
        return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry

    var body: some View {
        HStack(spacing: 12) {
            RemoteThumbnail(url: entry.coverURL, side: 34) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.tint.opacity(0.15))
                    .overlay(Image(systemName: "music.note").foregroundStyle(.tint))
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(entry.title).font(.body).lineLimit(1)
                    if entry.loved {
                        Image(systemName: "heart.fill").font(.caption2).foregroundStyle(.pink)
                    }
                }
                Text([entry.artist, entry.album].compactMap(\.self).joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            Text(entry.playedAt, format: .dateTime.hour().minute())
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(.rect)
    }
}

extension View {
    func historyRow(inset: CGFloat, bottom: CGFloat = 24) -> some View {
        padding(.horizontal, inset)
            .padding(.bottom, bottom)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}
