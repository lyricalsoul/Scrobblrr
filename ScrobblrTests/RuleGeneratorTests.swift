//
//  RuleGeneratorTests.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/3/26.
//

import Foundation
import Synchronization
import Testing
@testable import Scrobblr

func proposal(_ kind: RuleKind, _ keywords: [String], replacement: String = "", appliesTo: [CorrectionEntity] = [.track], matching: [String] = ["A (Live)", "B (Live)"], unchanged: String = "Alive") -> RuleProposal {
    RuleProposal(kind: kind, keywords: keywords, replacement: replacement, appliesTo: appliesTo, title: "Rule", explanation: "Explains.", matchingTitles: matching, unchangedTitle: unchanged)
}

@Suite struct RuleGeneratorTests {
    private func outcome(_ kind: RuleKind, _ keywords: [String], replacement: String = "", for title: String) -> TitleOutcome? {
        RuleGenerator.form(from: proposal(kind, keywords, replacement: replacement))?.outcome(for: title)
    }

    @Test func replaceTextPatternIsExact() {
        #expect(RuleGenerator.pattern(for: .replaceText, keywords: ["Pt."]) == #"(?:\bPt\.(?!\w))"#)
    }

    @Test func removeTagMatchesLongerWord() {
        #expect(outcome(.removeTag, ["remaster"], for: "Song (Remastered 2011)") == .changed("Song"))
        #expect(outcome(.removeTag, ["remaster"], for: "Song - 2011 Remaster") == .changed("Song"))
    }

    @Test func removeFromWordToEndCutsTail() {
        #expect(outcome(.removeFromWordToEnd, ["feat."], for: "Song (feat. Drake)") == .changed("Song"))
    }

    @Test func skipTrackSkipsWholeWordOnly() {
        #expect(outcome(.skipTrack, ["intro"], for: "Intro") == .skipped)
        #expect(outcome(.skipTrack, ["intro"], for: "Introspection") == .unchanged)
    }

    @Test func specialCharactersAreEscaped() {
        #expect(outcome(.replaceText, ["&"], replacement: "and", for: "Simon & Garfunkel") == .changed("Simon and Garfunkel"))
        #expect(outcome(.removeTag, ["Taylor's Version"], for: "Love Story (Taylor's Version)") == .changed("Love Story"))
    }

    @Test func keywordsAreTrimmed() {
        #expect(RuleGenerator.cleanedKeywords(["(Live)", " - Remaster ", "[]"]) == ["Live", "Remaster"])
    }

    @Test func patternIsNilWhenKeywordsTrimToNothing() {
        #expect(RuleGenerator.pattern(for: .removeTag, keywords: ["()", "-"]) == nil)
    }

    @Test func nonEnglishKeywordsMatchInsideBrackets() {
        #expect(outcome(.removeTag, ["ao vivo"], for: "Música (Ao Vivo)") == .changed("Música"))
        #expect(outcome(.removeTag, ["ライブ"], for: "曲 (ライブ)") == .changed("曲"))
    }

    @Test func cjkKeywordsMatchWithoutSpaces() {
        #expect(outcome(.skipTrack, ["ライブ"], for: "東京ライブ盤") == .skipped)
        #expect(outcome(.replaceText, ["ライブ"], replacement: "Live", for: "オンラインライブ映像") == .changed("オンラインLive映像"))
    }

    @Test func removeTagHandlesFullWidthBrackets() {
        #expect(outcome(.removeTag, ["ライブ"], for: "東京（ライブ）") == .changed("東京"))
        #expect(outcome(.removeTag, ["live"], for: "Song【Live】") == .changed("Song"))
    }

    @Test func removeFromWordToEndDropsLeadingDash() {
        #expect(outcome(.removeFromWordToEnd, ["feat."], for: "Song - feat. X") == .changed("Song"))
    }

    @Test func emptyScopeDefaultsToTrack() {
        #expect(RuleGenerator.form(from: proposal(.removeTag, ["live"], appliesTo: []))?.entities == [.track])
    }

    @Test func skipKindMapsToSkipAction() {
        let form = RuleGenerator.form(from: proposal(.skipTrack, ["intro"]))
        #expect(form?.action == .skip)
        #expect(form?.storedReplacement == nil)
    }
}

private final class FakeSession: Sendable {
    enum Reply: Sendable { case proposal(RuleProposal), failure(any Error), slow }

    private let replies: Mutex<[Reply]>
    private let received = Mutex<[String]>([])

    init(_ replies: [Reply]) { self.replies = Mutex(replies) }

    var prompts: [String] { received.withLock { $0 } }

    func respond(_ prompt: String) async throws -> RuleProposal {
        received.withLock { $0.append(prompt) }
        let reply = replies.withLock { $0.isEmpty ? Reply.slow : $0.removeFirst() }
        switch reply {
        case .proposal(let proposal): return proposal
        case .failure(let error): throw error
        case .slow:
            try await Task.sleep(for: .seconds(1))
            throw CancellationError()
        }
    }
}

@MainActor @Suite struct RuleAssistantModelTests {
    private let good = proposal(.removeTag, ["live"])
    private let bad = proposal(.removeTag, ["acoustic"])
    private let generic = "Couldn't write a rule. Try rewording it."

    private func run(_ fake: FakeSession, timeout: Duration = .seconds(20)) async throws -> RuleAssistantModel {
        let model = RuleAssistantModel(timeout: timeout) { { try await fake.respond($0) } }
        model.generate(description: "Remove live", example: "Song (Live)")
        let deadline = Date.now.addingTimeInterval(2)
        while model.phase == .generating, Date.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        return model
    }

    @Test func passingRuleNeedsOneCall() async throws {
        let fake = FakeSession([.proposal(good)])
        let model = try await run(fake)
        guard case .result = model.phase else { Issue.record("expected result, got \(model.phase)"); return }
        #expect(fake.prompts.count == 1)
        #expect(fake.prompts.first?.hasPrefix("Request: ") == true)
    }

    @Test func retriesOnceThenSucceeds() async throws {
        let fake = FakeSession([.proposal(bad), .proposal(good)])
        let model = try await run(fake)
        guard case .result = model.phase else { Issue.record("expected result, got \(model.phase)"); return }
        #expect(fake.prompts.count == 2)
        #expect(fake.prompts.last?.contains("must change") == true)
        #expect(fake.prompts.last?.hasSuffix("Fix the rule.") == true)
    }

    @Test func retriesOnlyOnce() async throws {
        let fake = FakeSession([.proposal(bad), .proposal(bad), .proposal(good)])
        let model = try await run(fake)
        guard case .failed(let result) = model.phase else { Issue.record("expected failed, got \(model.phase)"); return }
        #expect(result.form.pattern == RuleGenerator.pattern(for: .removeTag, keywords: ["acoustic"]))
        #expect(fake.prompts.count == 2)
    }

    @Test func retryErrorKeepsFirstRule() async throws {
        let model = try await run(FakeSession([.proposal(bad), .failure(URLError(.timedOut))]))
        guard case .failed(let result) = model.phase else { Issue.record("expected failed, got \(model.phase)"); return }
        #expect(result.form.pattern == RuleGenerator.pattern(for: .removeTag, keywords: ["acoustic"]))
    }

    @Test func timeoutGivesError() async throws {
        let model = try await run(FakeSession([.slow]), timeout: .milliseconds(50))
        #expect(model.phase == .error(generic))
    }

    @Test func thrownErrorGivesGenericError() async throws {
        let model = try await run(FakeSession([.failure(URLError(.unknown))]))
        #expect(model.phase == .error(generic))
    }

    @Test func emptyKeywordsGiveError() async throws {
        let fake = FakeSession([.proposal(proposal(.removeTag, ["()"]))])
        let model = try await run(fake)
        #expect(model.phase == .error(generic))
        #expect(fake.prompts.count == 1)
    }

    @Test func secondGenerateWins() async throws {
        let fake = FakeSession([.slow, .proposal(good)])
        let model = RuleAssistantModel { { try await fake.respond($0) } }
        model.generate(description: "Remove acoustic", example: "Song (Live)")
        // the first request has to take the slow reply, or the two race for it
        let deadline = Date.now.addingTimeInterval(2)
        while fake.prompts.isEmpty, Date.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        model.generate(description: "Remove live", example: "Song (Live)")
        while model.phase == .generating, Date.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(100))
        guard case .result = model.phase else { Issue.record("expected result, got \(model.phase)"); return }
    }

    @Test func cancelReturnsToIdle() async throws {
        let fake = FakeSession([.slow])
        let model = RuleAssistantModel { { try await fake.respond($0) } }
        model.generate(description: "Remove live", example: "Song (Live)")
        model.stop()
        #expect(model.phase == .idle)
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.phase == .idle)
    }
}
