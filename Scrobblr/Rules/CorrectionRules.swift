//
//  CorrectionRules.swift
//  Scroblrr
//
//  Created by Renan Martins on 7/26/26.
//

import Foundation
import SwiftData
import os

enum CorrectionRules {
    static func applyCorrections(for value: String, type: CorrectionEntity, album: String? = nil, artist: String? = nil, in context: ModelContext) -> CorrectedEntity {
        let effectiveArtist = type == .artist ? value : (artist ?? "")
        return applyCorrections(for: value, type: type, album: album, artist: artist, rules: enabledRules(in: context), manual: manualCorrections(artist: effectiveArtist, in: context))
    }

    // lets one track reuse a single fetch of the rules and overrides for its title, album and artist
    static func applyCorrections(for value: String, type: CorrectionEntity, album: String? = nil, artist: String? = nil, rules: [Correction], manual: [ManualCorrection]) -> CorrectedEntity {
        if let manual = manualOverride(for: value, type: type, album: album, artist: artist, in: manual) {
            guard let replacement = manual.replacement else {
                return .skip(original: value, reason: "Manual override")
            }
            return CorrectedEntity(originalTitle: value, correctedTitle: replacement, reason: "Manual override", shouldScrobble: true)
        }

        return apply(rules.filter { $0.entities.contains(type) }, to: value)
    }

    private static func manualOverride(for value: String, type: CorrectionEntity, album: String?, artist: String?, in manual: [ManualCorrection]) -> ManualCorrection? {
        let effectiveTrack = type == .track ? value : ""
        let effectiveAlbum = type == .album ? value : album
        let effectiveArtist = type == .artist ? value : (artist ?? "")
        return manual.first { $0.artistName == effectiveArtist && $0.kind == type && $0.matches(track: effectiveTrack, album: effectiveAlbum, artist: effectiveArtist) }
    }

    static func manualCorrections(artist: String, in context: ModelContext) -> [ManualCorrection] {
        (try? context.fetch(FetchDescriptor<ManualCorrection>(predicate: #Predicate { $0.artistName == artist }))) ?? []
    }

    static func enabledRules(in context: ModelContext) -> [Correction] {
        (try? context.fetch(FetchDescriptor<Correction>(predicate: #Predicate { $0.isEnabled == true }))) ?? []
    }

    static func apply(_ rules: [Correction], to value: String) -> CorrectedEntity {
        var result = value.trimmingCharacters(in: .whitespaces)
        var matchedTitle: String?
        var spent = Set<Int>()

        var strippedSomething = true
        while strippedSomething {
            strippedSomething = false
            for (index, rule) in rules.enumerated() where !spent.contains(index) {
                guard let regex = RegexCache.shared.regex(for: rule.pattern) else { continue }
                guard let match = try? regex.firstMatch(in: result) else { continue }

                guard let replacement = rule.replacement else {
                    return .skip(original: value, reason: rule.title)
                }

                let candidate = (result[..<match.range.lowerBound] + replacement + result[match.range.upperBound...])
                    .trimmingCharacters(in: .whitespaces)
                // an unchanged or empty candidate means this match was a no-op or ate the whole title, skip it
                guard candidate != result, !candidate.isEmpty else { continue }

                if candidate.count >= result.count { spent.insert(index) }
                result = candidate
                matchedTitle = matchedTitle ?? rule.title
                strippedSomething = true
                break
            }
        }

        guard let matchedTitle, result != value else { return .from(original: value) }
        Logger.rules.debug("Matched “\(matchedTitle, privacy: .public)” for “\(value, privacy: .public)”")
        return CorrectedEntity(originalTitle: value, correctedTitle: result, reason: matchedTitle, shouldScrobble: true)
    }
}
