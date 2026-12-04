//
//  CorrectionForm.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/3/26.
//

import Foundation

nonisolated enum TitleOutcome: Equatable, Sendable {
    case changed(String), skipped, unchanged, invalid
}

struct CorrectionForm: Equatable, Sendable {
    nonisolated enum Action: Equatable, Sendable { case replace, skip }

    var title = ""
    var pattern = ""
    var action: Action = .replace
    var replacement = ""
    var entities: Set<CorrectionEntity> = [.track]

    init() {}

    init(_ rule: Correction) {
        title = rule.title
        pattern = rule.pattern
        action = rule.replacement == nil ? .skip : .replace
        replacement = rule.replacement ?? ""
        entities = Set(rule.entities)
    }

    var storedReplacement: String? {
        action == .skip ? nil : replacement
    }

    var compiles: Bool {
        !pattern.isEmpty && RegexCache.shared.regex(for: pattern) != nil
    }

    var canSave: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && compiles && !entities.isEmpty
    }

    func outcome(for value: String) -> TitleOutcome {
        guard compiles else { return .invalid }
        let rule = Correction(title: title, pattern: pattern, replacement: storedReplacement, entities: Array(entities))
        let result = CorrectionRules.apply([rule], to: value)
        if !result.shouldScrobble { return .skipped }
        return result.reason == nil ? .unchanged : .changed(result.title)
    }
}
