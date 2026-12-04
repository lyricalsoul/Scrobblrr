//
//  RuleAssistantView.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/3/26.
//

import SwiftUI

struct RuleAssistantView: View {
    @State private var model = RuleAssistantModel()
    @State private var request = ""
    @State private var example: String

    let onUse: (CorrectionForm, String) -> Void

    init(example: String, onUse: @escaping (CorrectionForm, String) -> Void) {
        _example = State(initialValue: example)
        self.onUse = onUse
    }

    private static let ideas: [(text: LocalizedStringResource, symbol: String)] = [
        (#"Remove "(Live)" or "- Live" from track titles"#, "music.mic"),
        (#"Don't scrobble tracks with "Interlude" in the title"#, "forward.end"),
        (#"Turn "Pt." into "Part" in track titles"#, "textformat"),
        (#"Remove "(Bonus Track)" from titles"#, "star"),
    ]

    private var isGenerating: Bool { model.phase == .generating }

    private var canGenerate: Bool {
        !request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !example.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        Form {
            Section("What Should It Do?") {
                TextField("Description", text: $request, prompt: Text(#"Remove "(Live)" from track titles"#), axis: .vertical)
                    .lineLimit(2...4)
            }
            .disabled(isGenerating)

            Section {
                TextField("Example Title", text: $example, prompt: Text(verbatim: "Song (Live at Wembley)"))
                    .autocorrectionDisabled()
            } header: {
                Text("Example Title")
            } footer: {
                Text("The rule is tested against this title before you can use it.")
            }
            .disabled(isGenerating)

            switch model.phase {
            case .idle:
                ideas
            case .generating:
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Writing a rule…").foregroundStyle(.secondary)
                    }
                }
            case .result(let result):
                resultSections(result, failed: false)
            case .failed(let result):
                resultSections(result, failed: true)
            case .error(let message):
                Section {
                    Label {
                        Text(message)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
                ideas
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Describe a Rule")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { action }
        }
        .onDisappear { model.stop() }
    }

    @ViewBuilder
    private var action: some View {
        switch model.phase {
        case .idle, .error:
            Button("Generate") { generate() }
                .buttonStyle(.glassProminent)
                .disabled(!canGenerate)
        case .generating:
            Button("Stop", systemImage: "stop.fill") { model.stop() }
        case .result(let result):
            Button("Use Rule") { onUse(result.form, result.example) }
                .buttonStyle(.glassProminent)
        case .failed(let result):
            Button("Use Anyway") { onUse(result.form, result.example) }
        }
    }

    private func generate() {
        model.generate(description: request.trimmingCharacters(in: .whitespacesAndNewlines), example: example.trimmingCharacters(in: .whitespaces))
    }

    private var ideas: some View {
        Section {
            ForEach(Self.ideas, id: \.symbol) { idea in
                Button { request = String(localized: idea.text) } label: {
                    Label { Text(idea.text) } icon: { Image(systemName: idea.symbol) }
                }
                .foregroundStyle(.primary)
            }
        } header: {
            Label("Ideas", systemImage: "lightbulb")
        } footer: {
            Text("Runs on this device with Apple Intelligence. Generated rules can be wrong, so check the tests before using one.")
        }
        #if os(iOS)
        .listSectionSpacing(.custom(28))
        #endif
    }

    @ViewBuilder
    private func resultSections(_ result: RuleResult, failed: Bool) -> some View {
        if failed {
            Section {
                Label {
                    Text("This rule doesn't handle your example, even after a second try. You can edit it, try again, or use it anyway.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.subheadline)
            }
        }

        Section {
            Text(verbatim: result.explanation)
            VStack(alignment: .leading, spacing: 4) {
                Text("Expression").font(.subheadline).foregroundStyle(.secondary)
                Text(verbatim: result.form.pattern)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
            }
            if result.form.action == .skip {
                LabeledContent("When It Matches") { Text("Don't Scrobble").foregroundStyle(.secondary) }
            } else {
                LabeledContent("Replace With") {
                    if result.form.replacement.isEmpty {
                        Text("Nothing").foregroundStyle(.secondary)
                    } else {
                        Text(verbatim: result.form.replacement).foregroundStyle(.secondary)
                    }
                }
            }
            LabeledContent("Applies To") {
                Text(CorrectionEntity.allCases.filter(result.form.entities.contains).map { String(localized: $0.title) }.formatted(.list(type: .and)))
            }
        } header: {
            Text(verbatim: result.form.title)
        }

        Section("Your Example") {
            ForEach(result.report.checks.filter { $0.role == .example }) { CheckRow(check: $0) }
        }

        Section("More Titles") {
            ForEach(result.report.checks.filter { $0.role != .example }) { CheckRow(check: $0) }
        }

        Section {
            Button("Try Again", systemImage: "arrow.clockwise") { generate() }
                .disabled(!canGenerate)
        }
    }
}

private struct CheckRow: View {
    let check: TitleCheck

    private var detail: String {
        switch check.outcome {
        case .changed(let result): "→ \(result)"
        case .skipped: String(localized: "Skipped")
        case .unchanged: check.role == .unchanged ? String(localized: "Unchanged") : String(localized: "No match")
        case .invalid: String(localized: "Expression isn't valid")
        }
    }

    private var style: (symbol: String, color: Color, value: LocalizedStringResource) {
        switch check.verdict {
        case .passed: ("checkmark.circle.fill", .green, "Passed")
        case .failed: ("xmark.circle.fill", .red, "Failed")
        case .notMatched: ("exclamationmark.circle", .orange, "Not matched")
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: style.symbol).foregroundStyle(style.color)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: check.title)
                Text(verbatim: detail)
                    .font(.footnote)
                    .foregroundStyle(check.verdict == .failed ? Color.red : Color.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(style.value))
    }
}
