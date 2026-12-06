//
//  IntentFailure.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/5/26.
//

import Foundation

enum IntentFailure: Error, CustomLocalizedStringResourceConvertible {
    case signedOut, nothingPlaying, noPlayCount

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .signedOut: "Sign in to Last.fm in Scrobblrr first."
        case .nothingPlaying: "Nothing is scrobbling right now."
        case .noPlayCount: "I don't have a play count for this track yet."
        }
    }
}
