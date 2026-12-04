//
//  RuleGenerator.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/3/26.
//

import Foundation
import FoundationModels
import os

@Generable
enum RuleKind: Equatable, Sendable {
    case removeTag, removeFromWordToEnd, replaceText, skipTrack
}

@Generable
enum RuleScope {
    case track, album, artist

    var entity: CorrectionEntity {
        switch self {
        case .track: .track
        case .album: .album
        case .artist: .artist
        }
    }
}

@Generable
struct GeneratedRule {
    @Guide(description: "one short sentence: which words must change, and what kind of change")
    var reasoning: String
    var kind: RuleKind
    @Guide(description: "the literal words to look for, exactly as they appear in titles, without brackets or punctuation around them", .count(1...3))
    var keywords: [String]
    @Guide(description: "for replaceText only: the new text; otherwise empty")
    var replacement: String
    var appliesTo: [RuleScope]
    @Guide(description: "short rule name, like Remove - Live")
    var title: String
    @Guide(description: "one plain sentence explaining the rule")
    var explanation: String
    @Guide(description: "2 realistic titles, different from the example, that contain a keyword and should change", .count(2))
    var matchingTitles: [String]
    @Guide(description: "a similar realistic title that contains none of the keywords")
    var unchangedTitle: String
}

struct RuleProposal: Equatable, Sendable {
    var kind: RuleKind
    var keywords: [String]
    var replacement: String
    var appliesTo: [CorrectionEntity]
    var title: String
    var explanation: String
    var matchingTitles: [String]
    var unchangedTitle: String
}

extension RuleProposal {
    nonisolated init(_ generated: GeneratedRule) {
        self.init(
            kind: generated.kind,
            keywords: generated.keywords,
            replacement: generated.replacement,
            appliesTo: generated.appliesTo.map(\.entity),
            title: generated.title,
            explanation: generated.explanation,
            matchingTitles: generated.matchingTitles,
            unchangedTitle: generated.unchangedTitle
        )
    }
}

enum RuleGenerator {
    nonisolated static let ruleInstructions = """
    You turn a request into a correction rule for a music scrobbler. Pick the kind of rule and the literal words to look for. Matching ignores upper and lower case.

    Kinds:
    - removeTag: delete a tag such as "(Live at Wembley)", "[Explicit]" or "- 2011 Remaster" that contains a keyword. The whole bracket or dash part is removed.
    - removeFromWordToEnd: delete a keyword and everything after it, like "feat. Drake" in "Song feat. Drake".
    - replaceText: swap a keyword for the replacement text.
    - skipTrack: don't scrobble titles containing a keyword.

    Examples:
    "Remove (Remastered 2011)", example "Song (Remastered 2011)" → removeTag, keywords ["remaster"]
    "Don't scrobble intros", example "Intro" → skipTrack, keywords ["intro"]
    "Turn Pt. into Part", example "Symphony Pt. 2" → replaceText, keywords ["Pt."], replacement "Part"
    "Remove with and everything after it", example "Song with Band" → removeFromWordToEnd, keywords ["with"]
    """

    static func cleanedKeywords(_ keywords: [String]) -> [String] {
        let edges = CharacterSet(charactersIn: " -–—()[]{}")
        return keywords.map { $0.trimmingCharacters(in: edges) }.filter { !$0.isEmpty }
    }

    static func pattern(for kind: RuleKind, keywords: [String]) -> String? {
        let cleaned = cleanedKeywords(keywords)
        guard !cleaned.isEmpty else { return nil }
        // swift regex has no lookbehind, so words are bounded by a leading \b and a trailing (?!\w)
        let escaped = cleaned.map { keyword in
            let first = keyword.first!
            return ((first.isLetter || first.isNumber) && !isCJK(first) ? #"\b"# : "") + NSRegularExpression.escapedPattern(for: keyword)
        }
        let bounded = "(?:" + zip(cleaned, escaped).map { isCJK($0.last!) ? $1 : $1 + #"(?!\w)"# }.joined(separator: "|") + ")"
        switch kind {
        case .removeTag:
            // no trailing boundary so "remaster" still matches "Remastered"
            return Correction.trailingNoisePattern("(?:" + escaped.joined(separator: "|") + ")", opening: #"\(\[（【"#, closing: #"\)\]）】"#)
        case .removeFromWordToEnd:
            return #"\s*(?:-\s*)?[\(\[]?"# + bounded + ".*$"
        case .replaceText, .skipTrack:
            return bounded
        }
    }

    // ponytail: cjk titles have no spaces between words, so keywords get no boundary on a cjk edge; anything from the cjk radicals block up counts
    private static func isCJK(_ character: Character) -> Bool {
        (character.isLetter || character.isNumber) && character.unicodeScalars.first!.value >= 0x2E80
    }

    static func form(from proposal: RuleProposal) -> CorrectionForm? {
        guard let pattern = pattern(for: proposal.kind, keywords: proposal.keywords) else { return nil }
        var form = CorrectionForm()
        form.title = proposal.title
        form.pattern = pattern
        form.action = proposal.kind == .skipTrack ? .skip : .replace
        form.replacement = proposal.kind == .replaceText ? proposal.replacement : ""
        form.entities = proposal.appliesTo.isEmpty ? [.track] : Set(proposal.appliesTo)
        return form
    }
}

struct RuleResult: Equatable, Sendable {
    let form: CorrectionForm
    let explanation: String
    let example: String
    let report: RuleReport
}

enum RuleAssistantError: Error { case timeout }

@MainActor @Observable
final class RuleAssistantModel {
    typealias Session = @Sendable (String) async throws -> RuleProposal

    enum Phase: Equatable { case idle, generating, result(RuleResult), failed(RuleResult), error(String) }

    static let genericError = String(localized: "Couldn't write a rule. Try rewording it.")
    static let guardrailError = String(localized: "Can't write a rule for that description. Try describing which words to remove or change.")
    static let languageError = String(localized: "Apple Intelligence doesn't support this language yet.")

    var phase: Phase = .idle

    private let timeout: Duration
    private let makeSession: () -> Session
    private var task: Task<Void, Never>?

    init(timeout: Duration = .seconds(20), makeSession: @escaping () -> Session = RuleAssistantModel.liveSession) {
        self.timeout = timeout
        self.makeSession = makeSession
    }

    func generate(description: String, example: String) {
        task?.cancel()
        phase = .generating
        let session = makeSession()
        task = Task {
            let next = await run(session, description: description, example: example)
            guard !Task.isCancelled else { return }
            phase = next
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    private func run(_ session: @escaping Session, description: String, example: String) async -> Phase {
        do {
            let prompt = "Request: \(description)\nExample title: \(example)"
            let first = try await Self.withTimeout(timeout) { try await session(prompt) }
            guard let firstResult = Self.result(for: first, example: example) else { return .error(Self.genericError) }
            if firstResult.report.passed { return .result(firstResult) }

            let feedback = RuleValidator.feedback(firstResult.report.failures)
            // a failed retry keeps the first rule, which already compiled and was tested
            guard !Task.isCancelled, let second = try? await Self.withTimeout(timeout, { try await session(feedback) }) else { return .failed(firstResult) }
            guard let secondResult = Self.result(for: second, example: example) else { return .failed(firstResult) }
            return secondResult.report.passed ? .result(secondResult) : .failed(secondResult)
        } catch let error as LanguageModelSession.GenerationError {
            Logger.intelligence.error("Rule generation failed: \(error.localizedDescription, privacy: .public)")
            switch error {
            case .guardrailViolation: return .error(Self.guardrailError)
            case .unsupportedLanguageOrLocale: return .error(Self.languageError)
            default: return .error(Self.genericError)
            }
        } catch {
            Logger.intelligence.error("Rule generation failed: \(error.localizedDescription, privacy: .public)")
            return .error(Self.genericError)
        }
    }

    private static func result(for proposal: RuleProposal, example: String) -> RuleResult? {
        Logger.intelligence.debug("Generated rule \(String(describing: proposal.kind), privacy: .public) \(proposal.keywords, privacy: .public)")
        guard let form = RuleGenerator.form(from: proposal) else { return nil }
        let report = RuleValidator.validate(form, example: example, keywords: proposal.keywords, matchingTitles: proposal.matchingTitles, unchangedTitle: proposal.unchangedTitle)
        return RuleResult(form: form, explanation: proposal.explanation, example: example, report: report)
    }

    // ponytail: the group still waits for work that ignores cancellation, the model and Task.sleep both honor it
    nonisolated private static func withTimeout<T: Sendable>(_ timeout: Duration, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw RuleAssistantError.timeout
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    nonisolated static func liveSession() -> Session {
        let session = LanguageModelSession(instructions: RuleGenerator.ruleInstructions)
        return { prompt in
            let rule = try await session.respond(to: prompt, generating: GeneratedRule.self, options: GenerationOptions(maximumResponseTokens: 400)).content
            return RuleProposal(rule)
        }
    }
}
