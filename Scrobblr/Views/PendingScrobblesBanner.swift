//
//  PendingScrobblesBanner.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/5/26.
//

import SwiftUI

struct PendingScrobblesBanner: View {
    let queue: ScrobbleQueue

    static func title(for queue: ScrobbleQueue) -> LocalizedStringKey {
        switch (queue.pendingCount, queue.pendingLoves.count) {
        case (let scrobbles, 0): "^[\(scrobbles) scrobble](inflect: true) waiting to send"
        case (0, let loves): "^[\(loves) love](inflect: true) waiting to send"
        case let (scrobbles, loves): "^[\(scrobbles) scrobble](inflect: true) and ^[\(loves) love](inflect: true) waiting to send"
        }
    }

    var body: some View {
        if queue.pendingCount > 0 || !queue.pendingLoves.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: queue.isFailing ? "exclamationmark.icloud" : "icloud.and.arrow.up")
                    .font(.title3)
                    .foregroundStyle(queue.isFailing ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.title(for: queue))
                        .font(.subheadline.weight(.semibold))
                    Text(queue.isFailing ? "Can't reach Last.fm. Waiting for internet." : "Sending now…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("Retry") { queue.retryNow() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
            .padding(12)
            .glassEffect(in: .rect(cornerRadius: 14))
            .accessibilityElement(children: .combine)
        }
    }
}
