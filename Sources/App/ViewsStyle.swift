import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: Style

struct StyleView: View {
    @EnvironmentObject var store: AppStore
    @State var showPaste = false
    @State var guide = ""
    @State var checkText = ""
    @State var checkScore: StyleScore?

    var totalWords: Int { store.styleSamples.reduce(0) { $0 + $1.text.wordCount } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("My Writing Style").font(Theme.serif(32, weight: .bold))
                Text("Add pages you wrote yourself, without AI help. OpenBook LLM measures your style, builds a style guide from it, and uses both whenever Write mode drafts in your style. More samples give a closer match; aim for 2,000 words or more.")
                    .foregroundStyle(.secondary)

                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        if store.styleSamples.isEmpty { Text("No samples yet.").foregroundStyle(.secondary) }
                        ForEach(store.styleSamples) { s in
                            HStack {
                                Image(systemName: "doc.plaintext")
                                Text(s.title)
                                Spacer()
                                Text("\(s.text.wordCount) words").foregroundStyle(.secondary)
                                Button(role: .destructive) { store.deleteStyleSample(s.id) } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless)
                            }
                        }
                        HStack {
                            Button("Paste a sample...") { showPaste = true }
                            Button("Import files...") { pickFiles() }
                            Spacer()
                            Text("\(totalWords.formatted()) words total").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(6)
                } label: {
                    Label("Writing samples", systemImage: "doc.on.doc")
                }

                if let m = store.authorMetrics {
                    GroupBox {
                        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 5) {
                            metricRow("Average sentence", "\(Style.f1(m.avgSentence)) words (give or take \(Style.f1(m.sdSentence)))")
                            metricRow("Sentences over 30 words", "\(Int(m.longPct.rounded()))%")
                            metricRow("Transition openers", "\(Int(m.transitionPct.rounded()))% of sentences")
                            metricRow("Hedging", "\(Style.f1(m.hedgesPer1k)) per 1,000 words")
                            metricRow("First person", m.firstPersonPer1k < 1 ? "essentially none" : "\(Style.f1(m.firstPersonPer1k)) per 1,000 words")
                            metricRow("Passive sentences", "\(Int(m.passivePct.rounded()))%")
                            metricRow("Common openers", m.openers.isEmpty ? "-" : m.openers.joined(separator: ", "))
                            metricRow("Connectives", m.connectives.isEmpty ? "-" : m.connectives.joined(separator: ", "))
                        }
                        .padding(6)
                    } label: {
                        Label("Measured style (\(m.words.formatted()) words analysed)", systemImage: "ruler")
                    }
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        TextEditor(text: $guide)
                            .font(.body)
                            .frame(minHeight: 200)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                        HStack {
                            Button(store.buildingStyle ? "Building..." : "Build from my samples") { store.buildStyleGuide() }
                                .disabled(store.buildingStyle || store.styleSamples.isEmpty)
                            if store.buildingStyle { ProgressView().controlSize(.small) }
                            Spacer()
                            Button("Save edits") { store.saveStyleGuide(guide) }.disabled(guide == store.styleGuide)
                        }
                        Text("Written by your default model from your samples. You can edit it; your edits are what Write mode uses.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(6)
                } label: {
                    Label("Style guide", systemImage: "text.book.closed")
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        TextEditor(text: $checkText)
                            .frame(height: 110)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                        HStack {
                            Button("Score style match") {
                                if let a = store.authorMetrics { checkScore = Style.score(draft: Style.metrics(checkText), author: a) }
                            }
                            .disabled(store.authorMetrics == nil || checkText.wordCount < 40)
                            Spacer()
                        }
                        if let s = checkScore { StyleScoreView(score: s, expanded: true) }
                    }
                    .padding(6)
                } label: {
                    Label("Check any passage against your style", systemImage: "checkmark.circle")
                }
            }
            .padding(24)
            .frame(maxWidth: 860, alignment: .leading)
        }
        .onAppear { guide = store.styleGuide }
        .onChange(of: store.styleGuide) { _, new in guide = new }
        .sheet(isPresented: $showPaste) {
            PasteSheet(heading: "Add a writing sample", note: "Paste text you wrote yourself, without AI help.") { t, b in store.addStyleSample(title: t, text: b) }
        }
    }

    @ViewBuilder
    func metricRow(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v)
        }
    }

    func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = Extractor.fileExtensions.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK { store.addStyleSampleFiles(panel.urls) }
    }
}
