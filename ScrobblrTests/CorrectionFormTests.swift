//
//  CorrectionFormTests.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/3/26.
//

import Testing
@testable import Scrobblr

@Suite struct CorrectionFormTests {
    private let livePattern = #"\s*\(Live[^)]*\)$"#

    @Test func nilReplacementRoundTripsAsSkip() {
        let form = CorrectionForm(Correction(title: "skip", pattern: "x", replacement: nil, entities: [.track]))
        #expect(form.action == .skip)
        #expect(form.storedReplacement == nil)
    }

    @Test func emptyReplacementRoundTripsAsReplaceWithNothing() {
        let form = CorrectionForm(Correction(title: "strip", pattern: "x", replacement: "", entities: [.album]))
        #expect(form.action == .replace)
        #expect(form.storedReplacement == "")
        #expect(form.entities == [.album])
    }

    @Test func outcomeChangesSkipsAndMisses() {
        var form = CorrectionForm()
        form.title = "live"
        form.pattern = livePattern
        #expect(form.outcome(for: "Song (Live)") == .changed("Song"))
        #expect(form.outcome(for: "Live Wire") == .unchanged)
        form.action = .skip
        #expect(form.outcome(for: "Song (Live)") == .skipped)
    }

    @Test func invalidPatternBlocksSave() {
        var form = CorrectionForm()
        form.title = "broken"
        form.pattern = "(Live"
        #expect(form.outcome(for: "Song (Live)") == .invalid)
        #expect(!form.canSave)
    }
}
