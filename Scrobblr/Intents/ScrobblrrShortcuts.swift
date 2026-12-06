//
//  ScrobblrrShortcuts.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/5/26.
//

import AppIntents

// "last.fm" is registered as an alternative app name, so these read "…on last.fm"
struct ScrobblrrShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LoveCurrentTrackIntent(loved: true),
            phrases: [
                "Love this song on \(.applicationName)",
                "Love this track on \(.applicationName)",
                "Love what's playing on \(.applicationName)",
                "Like this song on \(.applicationName)",
                "Like this track on \(.applicationName)",
            ],
            shortTitle: "Love Song",
            systemImageName: "heart"
        )
        AppShortcut(
            intent: LoveCurrentTrackIntent(loved: false),
            phrases: [
                "Unlove this song on \(.applicationName)",
                "Unlove this track on \(.applicationName)",
                "Unlike this song on \(.applicationName)",
            ],
            shortTitle: "Unlove Song",
            systemImageName: "heart.slash"
        )
        AppShortcut(
            intent: NowScrobblingIntent(),
            phrases: [
                "What's scrobbling on \(.applicationName)",
                "What am I scrobbling on \(.applicationName)",
            ],
            shortTitle: "Now Scrobbling",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: PlayCountIntent(),
            phrases: [
                "How many times have I played this on \(.applicationName)",
                "How many times have I scrobbled this on \(.applicationName)",
            ],
            shortTitle: "Play Count",
            systemImageName: "number"
        )
        AppShortcut(
            intent: TopChartIntent(kind: .artists),
            phrases: [
                "Show my week on \(.applicationName)",
                "Who are my top artists \(\.$period) on \(.applicationName)",
                "Who have I listened to the most \(\.$period) on \(.applicationName)",
                "Who are my top artists on \(.applicationName)",
            ],
            shortTitle: "Top Artists",
            systemImageName: "music.mic"
        )
        AppShortcut(
            intent: TopChartIntent(kind: .albums),
            phrases: [
                "What are my top albums \(\.$period) on \(.applicationName)",
                "What are my top albums on \(.applicationName)",
            ],
            shortTitle: "Top Albums",
            systemImageName: "square.stack"
        )
        AppShortcut(
            intent: TopChartIntent(kind: .tracks),
            phrases: [
                "What are my top songs \(\.$period) on \(.applicationName)",
                "What are my top songs on \(.applicationName)",
            ],
            shortTitle: "Top Songs",
            systemImageName: "music.note.list"
        )
    }
}
