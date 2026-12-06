//
//  WidgetSync.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/5/26.
//

import Foundation
import WidgetKit

// shared with the widget
nonisolated enum WidgetSync {
    static let kind = "Listening"

    // team-prefixed groups need no provisioning on macOS
    #if os(macOS)
    private static let appGroup = "9BJLQFBQT9.io.lyricalsoul.Scrobblrr"
    #else
    private static let appGroup = "group.io.lyricalsoul.Scrobblrr"
    #endif

    private static let usernameKey = "username"
    private static let lovedKey = "loved"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    static var username: String? { defaults?.string(forKey: usernameKey) }

    static var lovedChanges: [LovedChange] {
        guard let data = defaults?.data(forKey: lovedKey), let changes = try? JSONDecoder().decode([LovedChange].self, from: data) else { return [] }
        return changes.filter(\.isTrusted)
    }

    static func update(username: String?) {
        if username == nil { defaults?.removeObject(forKey: lovedKey) }
        defaults?.set(username, forKey: usernameKey)
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }

    static func setLoved(_ change: LovedChange) {
        defaults?.set(try? JSONEncoder().encode(lovedChanges.adding(change)), forKey: lovedKey)
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }
}
