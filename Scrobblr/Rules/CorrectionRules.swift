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
        if let manual = manualOverride(for: value, type: type, album: album, artist: artist, in: context) {
            guard let replacement = manual.replacement else {
                return .skip(original: value, reason: "Manual override")
            }
            return CorrectedEntity(originalTitle: value, correctedTitle: replacement, reason: "Manual override", shouldScrobble: true)
        }

        return apply(enabledRules(for: type, in: context), to: value)
    }

    private static func manualOverride(for value: String, type: CorrectionEntity, album: String?, artist: String?, in context: ModelContext) -> ManualCorrection? {
        let effectiveTrack = type == .track ? value : ""
        let effectiveAlbum = type == .album ? value : album
        let effectiveArtist = type == .artist ? value : (artist ?? "")

        let descriptor = FetchDescriptor<ManualCorrection>(predicate: #Predicate { $0.artistName == effectiveArtist })
        let rules = (try? context.fetch(descriptor)) ?? []
        return rules.first { $0.kind == type && $0.matches(track: effectiveTrack, album: effectiveAlbum, artist: effectiveArtist) }
    }

    private static func enabledRules(for type: CorrectionEntity, in context: ModelContext) -> [Correction] {
        let descriptor = FetchDescriptor<Correction>(predicate: #Predicate { $0.isEnabled == true })
        let rules = (try? context.fetch(descriptor)) ?? []
        return rules.filter { $0.entities.contains(type) }
    }

    static func apply(_ rules: [Correction], to value: String) -> CorrectedEntity {
        var result = value.trimmingCharacters(in: .whitespaces)
        var matchedTitle: String?
        // a rule that doesn't shorten the title runs once, so every pass shrinks it or spends a rule and the loop ends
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
