//
//  CorrectionEditor.swift
//  Scroblrr
//
//  Created by Renan Martins on 7/26/26.
//

import SwiftUI
import SwiftData
import FoundationModels

struct CorrectionEditor: View {
    @Environment(\.dismiss) private var dismiss

    @State private var form: CorrectionForm
    @State private var example: String
    @State private var showsHelp = false
    @State private var showsAssistant = false
    @State private var confirmsDiscard = false

    private let initialForm: CorrectionForm
    private let isNew: Bool
    let onSave: (CorrectionForm) -> Void

    init(form: CorrectionForm = CorrectionForm(), isNew: Bool, sampleText: String = "", onSave: @escaping (CorrectionForm) -> Void) {
        _form = State(initialValue: form)
        _example = State(initialValue: sampleText)
        initialForm = form
        self.isNew = isNew
        self.onSave = onSave
    }

    private var isDirty: Bool { form != initialForm }

    private var canDescribe: Bool {
        SystemLanguageModel.default.availability == .available
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    Section("Name") {
                        TextField("Name", text: $form.title)
                    }

                    expressionSection(proxy)

                    Section("When It Matches") {
                        Picker("When It Matches", selection: $form.action) {
                            Text("Replace the Match").tag(CorrectionForm.Action.replace)
                            Text("Don't Scrobble the Track").tag(CorrectionForm.Action.skip)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    }

                    if form.action == .replace {
                        Section("Replace With") {
                            TextField("Replacement", text: $form.replacement, prompt: Text("Nothing (removes the match)"))
                                .autocorrectionDisabled()
                        }
                    }

                    Section("Try It") {
                        TextField("Example", text: $example, prompt: Text(verbatim: "Song (Live at Wembley)"))
                            .autocorrectionDisabled()
                        if !example.isEmpty, !form.pattern.isEmpty {
                            LabeledContent("Result") { tryResult }
                        }
                    }

                    Section("Applies To") {
                        ForEach(CorrectionEntity.allCases) { entity in
                            Toggle(isOn: Binding(
                                get: { form.entities.contains(entity) },
                                set: { isOn in
                                    if isOn { form.entities.insert(entity) } else { form.entities.remove(entity) }
                                }
                            )) {
                                Text(entity.title)
                            }
                        }
                    }

                    helpSection
                }
                .formStyle(.grouped)
            }
            .navigationTitle(isNew ? "New Rule" : "Edit Rule")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") {
                        if isDirty { confirmsDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        onSave(form)
                        dismiss()
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(!form.canSave)
                }
            }
            .confirmationDialog("Discard your changes to this rule?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
            .safeAreaInset(edge: .bottom) {
                if canDescribe {
                    Button { showsAssistant = true } label: {
                        Label("Describe a Rule", systemImage: "apple.intelligence")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .padding()
                }
            }
            .navigationDestination(isPresented: $showsAssistant) {
                RuleAssistantView(example: example) { generated, generatedExample in
                    form = generated
                    example = generatedExample
                    showsAssistant = false
                }
            }
        }
        .interactiveDismissDisabled(isDirty)
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 560)
        #endif
    }

    private func expressionSection(_ proxy: ScrollViewProxy) -> some View {
        Section {
            TextField("Expression", text: $form.pattern, axis: .vertical)
                .font(.system(.body, design: .monospaced))
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
        } header: {
            Text("Expression")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("A regular expression. Upper and lower case are treated the same.")
                Button("How Expressions Work") {
                    showsHelp = true
                    withAnimation { proxy.scrollTo("help", anchor: .top) }
                }
                .font(.footnote)
                .buttonStyle(.borderless)
            }
        }
    }

    @ViewBuilder
    private var tryResult: some View {
        switch form.outcome(for: example) {
        case .changed(let result): Text(verbatim: result).foregroundStyle(.green)
        case .unchanged: Text("No match").foregroundStyle(.secondary)
        case .skipped: Text("Won't be scrobbled").foregroundStyle(.orange)
        case .invalid: Text("Expression isn't valid").foregroundStyle(.red)
        }
    }

    private var helpSection: some View {
        Section {
            DisclosureGroup("How Rules Work", isExpanded: $showsHelp) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Before a track is scrobbled, each rule looks for its expression in the title. If it finds it, the match is swapped for the replacement, or the track is skipped.")
                    Text("Expressions ignore upper and lower case.")
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        helpRow(#"\s*"#, "any spaces")
                        helpRow(#"\("#, "a literal parenthesis")
                        helpRow(#"[^)]*"#, "anything up to the next )")
                        helpRow("$", "the end of the title")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
            }
        }
        .id("help")
    }

    private func helpRow(_ token: String, _ meaning: LocalizedStringKey) -> some View {
        GridRow {
            Text(verbatim: token).font(.system(.footnote, design: .monospaced)).foregroundStyle(.primary)
            Text(meaning)
        }
    }
}

extension View {
    func correctionSheets(isAdding: Binding<Bool>, editing: Binding<Correction?>, sampleTitle: String? = nil, in context: ModelContext) -> some View {
        sheet(isPresented: isAdding) {
            CorrectionEditor(isNew: true, sampleText: sampleTitle ?? "") { form in
                context.insert(Correction(title: form.title, pattern: form.pattern, replacement: form.storedReplacement, entities: CorrectionEntity.allCases.filter(form.entities.contains)))
                try? context.save()
            }
        }
        .sheet(item: editing) { rule in
            CorrectionEditor(form: CorrectionForm(rule), isNew: false, sampleText: sampleTitle ?? "") { form in
                rule.title = form.title
                rule.pattern = form.pattern
                rule.replacement = form.storedReplacement
                rule.entities = CorrectionEntity.allCases.filter(form.entities.contains)
                try? context.save()
            }
        }
    }
}
