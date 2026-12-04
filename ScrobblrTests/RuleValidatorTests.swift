//
//  RuleValidatorTests.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/3/26.
//

import Testing
@testable import Scrobblr

@Suite struct RuleValidatorTests {
    private func validate(_ kind: RuleKind, _ keywords: [String], example: String, matching: [String] = [], unchanged: String = "Plain Title") -> RuleReport {
        let form = RuleGenerator.form(from: proposal(kind, keywords))!
        return RuleValidator.validate(form, example: example, keywords: keywords, matchingTitles: matching, unchangedTitle: unchanged)
    }

    @Test func correctRulePasses() {
        let report = validate(.removeTag, ["live"], example: "Song (Live at Wembley)", matching: ["Hello (Live)", "Yesterday - Live"], unchanged: "Live Wire")
        #expect(report.passed)
        #expect(report.checks.count == 4)
        #expect(report.checks.last?.title == "Song")
        #expect(report.checks.last?.verdict == .passed)
    }

    @Test func exampleUnchangedFails() {
        let report = validate(.removeTag, ["acoustic"], example: "Song (Live)")
        #expect(report.failures == [#"The example "Song (Live)" must change, but the rule didn't match it."#])
    }

    @Test func matchingMissIsNotAFailure() {
        let report = validate(.removeTag, ["live at"], example: "Song (Live at Wembley)", matching: ["Song (Live)", "Hello (Live at Home)"], unchanged: "Alive")
        #expect(report.checks[1].verdict == .notMatched)
        #expect(report.passed)
    }

    @Test func skipRulePassesAndDropsSwappedUnchanged() {
        let report = validate(.skipTrack, ["intro"], example: "Intro", unchanged: "Intro Song")
        #expect(report.passed)
        #expect(!report.checks.contains { $0.role == .unchanged })
    }

    @Test func unchangedThatChangesFails() {
        var form = CorrectionForm()
        form.title = "rename"
        form.pattern = "Song"
        form.replacement = "X"
        let report = RuleValidator.validate(form, example: "Song", keywords: ["zzz"], matchingTitles: [], unchangedTitle: "Song Two")
        #expect(report.failures.contains { $0.contains(#"must stay the same, but the rule changed it to "X Two""#) })
    }

    @Test func exampleWithSurroundingSpacesStillChanges() {
        let report = validate(.removeTag, ["live"], example: "  Song (Live)  ")
        #expect(report.checks.first?.verdict == .passed)
    }

    @Test func invalidPatternOnlyReportsCompileFailure() {
        var form = CorrectionForm()
        form.pattern = "(oops"
        let report = RuleValidator.validate(form, example: "Song", keywords: [], matchingTitles: [], unchangedTitle: "Other")
        #expect(report.checks.isEmpty)
        #expect(report.failures == ["The expression doesn't compile."])
    }

    @Test func feedbackEndsWithFixTheRule() {
        #expect(RuleValidator.feedback(["a", "b"]) == "a\nb\nFix the rule.")
    }
}
