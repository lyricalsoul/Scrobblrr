//
//  RuleValidator.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/3/26.
//

import Foundation

struct TitleCheck: Equatable, Sendable, Identifiable {
    nonisolated enum Role: Equatable, Sendable { case example, matching, unchanged }
    nonisolated enum Verdict: Equatable, Sendable { case passed, failed, notMatched }

    let id: Int
    let title: String
    let role: Role
    let outcome: TitleOutcome

    var verdict: Verdict {
        let hit = switch outcome {
        case .changed, .skipped: true
        case .unchanged, .invalid: false
        }
        switch role {
        case .example: return hit ? .passed : .failed
        case .matching: return hit ? .passed : .notMatched
        case .unchanged: return outcome == .unchanged ? .passed : .failed
        }
    }
}

struct RuleReport: Equatable, Sendable {
    let checks: [TitleCheck]
    let failures: [String]

    var passed: Bool { failures.isEmpty }
}

enum RuleValidator {
    static func validate(_ form: CorrectionForm, example: String, keywords: [String], matchingTitles: [String], unchangedTitle: String) -> RuleReport {
        guard form.compiles else { return RuleReport(checks: [], failures: ["The expression doesn't compile."]) }

        let exampleOutcome = form.outcome(for: example)
        var titles: [(String, TitleCheck.Role, TitleOutcome)] = [(example, .example, exampleOutcome)]
        titles += matchingTitles.map { ($0, .matching, form.outcome(for: $0)) }

        // a "should stay the same" title that contains a keyword is a bad test, so the corrected example stands in
        let lowered = unchangedTitle.lowercased()
        let containsKeyword = RuleGenerator.cleanedKeywords(keywords).contains { lowered.contains($0.lowercased()) }
        if !containsKeyword {
            titles.append((unchangedTitle, .unchanged, form.outcome(for: unchangedTitle)))
        } else if case .changed(let corrected) = exampleOutcome {
            titles.append((corrected, .unchanged, form.outcome(for: corrected)))
        }

        let checks = titles.enumerated().map { TitleCheck(id: $0, title: $1.0, role: $1.1, outcome: $1.2) }
        let failures = checks.compactMap { check -> String? in
            guard check.verdict == .failed else { return nil }
            switch (check.role, check.outcome) {
            case (.unchanged, .changed(let result)):
                return "The title \"\(check.title)\" must stay the same, but the rule changed it to \"\(result)\"."
            case (.unchanged, _):
                return "The title \"\(check.title)\" must stay the same, but the rule skipped it."
            default:
                return "The example \"\(check.title)\" must change, but the rule didn't match it."
            }
        }
        return RuleReport(checks: checks, failures: failures)
    }

    static func feedback(_ failures: [String]) -> String {
        (failures + ["Fix the rule."]).joined(separator: "\n")
    }
}
