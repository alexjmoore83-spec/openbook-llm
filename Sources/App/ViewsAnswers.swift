import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: Answers

struct VerificationBadge: View {
    let report: VerificationReport

    var body: some View {
        let s = summary
        Label(s.2, systemImage: s.0).font(.caption).foregroundStyle(s.1)
    }

    var summary: (String, Color, String) {
        if report.notCovered && report.total == 0 {
            return ("info.circle", .secondary, "Your sources don't cover this, so nothing was made up.")
        }
        var parts: [String] = []
        if report.total > 0 { parts.append("\(report.verified) of \(report.total) quotes verified") }
        if report.close > 0 { parts.append("\(report.close) close") }
        if report.failed > 0 { parts.append("\(report.failed) not found") }
        if !report.flagged.isEmpty { parts.append("\(report.flagged.count) claim\(report.flagged.count == 1 ? "" : "s") to check") }
        if report.outsideCount > 0 { parts.append("\(report.outsideCount) outside-knowledge") }
        if report.gapCount > 0 { parts.append("\(report.gapCount) gap\(report.gapCount == 1 ? "" : "s") flagged") }
        let ok = report.failed == 0 && report.flagged.isEmpty && report.total > 0
        let bad = report.failed > 0
        let icon = ok ? "checkmark.seal.fill" : (bad ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
        let color: Color = ok ? .green : (bad ? .red : .orange)
        return (icon, color, parts.isEmpty ? "No citations to check" : parts.joined(separator: " · "))
    }
}

struct EvidenceList: View {
    let meta: AnswerMeta

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !meta.report.flagged.isEmpty {
                Text("Claims to double-check").font(.caption.bold())
                ForEach(meta.report.flagged) { f in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.text).font(.caption).textSelection(.enabled)
                        Text(f.issue).font(.caption2).foregroundStyle(.orange)
                    }
                    .padding(.leading, 6)
                }
                Divider()
            }
            Text("Quotes checked against your sources").font(.caption.bold())
            ForEach(meta.report.checks) { c in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: c.status.symbol).foregroundStyle(c.status.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("[\(c.label)] \(c.sourceTitle)\(c.page > 0 ? ", p. \(c.page)" : "")").font(.caption.bold())
                        if !c.quote.isEmpty { Text("\u{201C}\(c.quote)\u{201D}").font(.caption).italic().textSelection(.enabled) }
                        Text(c.status.explanation).font(.caption2).foregroundStyle(c.status.color)
                    }
                }
            }
            DisclosureGroup("Passages the model was given (\(meta.passages.count))") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(meta.passages) { p in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("[\(p.label)] \(p.sourceTitle)\(p.page > 0 ? ", p. \(p.page)" : "")").font(.caption.bold())
                            Text(p.text).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
            }
            .font(.caption)
            Text("Answered by \(meta.provider) · \(meta.model)").font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))
    }
}

struct StyleScoreView: View {
    let score: StyleScore
    @State var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { expanded.toggle() } label: {
                Label("Style match \(score.total)/100", systemImage: "signature")
                    .font(.caption.bold())
                    .foregroundStyle(score.total >= 80 ? Color.green : (score.total >= 60 ? Color.orange : Color.red))
            }
            .buttonStyle(.plain)
            if expanded {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                    GridRow {
                        Text("Feature").bold()
                        Text("You").bold()
                        Text("This text").bold()
                        Text("Match").bold()
                    }
                    ForEach(score.parts) { p in
                        GridRow {
                            Text(p.name)
                            Text(p.author)
                            Text(p.draft)
                            Text("\(p.score)")
                        }
                    }
                }
                .font(.caption)
                Text("Measures surface features (rhythm, hedging, openers, banned words), not meaning or quality.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct AnswerCard: View {
    let message: ChatMessage

    var copyText: String {
        var t = Verifier.cleanText(message.content)
        if let refs = message.meta?.references, !refs.isEmpty {
            let heading = CitationStyle(rawValue: message.meta?.citeStyle ?? "")?.referencesHeading ?? "References"
            t += "\n\n" + heading + "\n" + refs.map { $0.replacingOccurrences(of: "*", with: "") }.joined(separator: "\n")
        }
        return t
    }

    var onSaveNote: (() -> Void)? = nil
    var onExport: (() -> Void)? = nil
    var onGoogle: (() -> Void)? = nil
    @State var showEvidence = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let n = message.meta?.notice, !n.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Sources found online", systemImage: "globe").font(.caption.bold())
                    Text((try? AttributedString(markdown: n, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(n))
                        .font(.caption).textSelection(.enabled)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.blue.opacity(0.07)))
            }
            Text(renderAnswer(message.content, report: message.meta?.report))
                .font(Theme.serif(15))
                .textSelection(.enabled)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            if let refs = message.meta?.references, !refs.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(CitationStyle(rawValue: message.meta?.citeStyle ?? "")?.referencesHeading ?? "References")
                        .font(Theme.serif(15, weight: .bold))
                    ForEach(Array(refs.enumerated()), id: \.offset) { _, r in
                        Text((try? AttributedString(markdown: r)) ?? AttributedString(r))
                            .font(Theme.serif(13.5))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 22)
                            .padding(.leading, -22)
                    }
                }
                .padding(.top, 4)
            }
            if let meta = message.meta {
                VerificationBadge(report: meta.report)
                if let s = meta.style { StyleScoreView(score: s) }
            }
            HStack(spacing: 14) {
                Button("Copy") { copyToPasteboard(copyText) }
                    .help("Copies the text without [S#] markers")
                Button("Copy with markers") { copyToPasteboard(message.content) }
                if let onSaveNote { Button("Save as note", action: onSaveNote) }
                if let onExport { Button("Export .docx", action: onExport).help("Save as a Word document (APA layout) to edit further") }
                if let onGoogle { Button("Google Doc", action: onGoogle).help("Create an editable Google Doc in your Google account") }
                Spacer()
                if let meta = message.meta {
                    Button(showEvidence ? "Hide evidence" : "Evidence (\(meta.report.checks.count))") {
                        withAnimation { showEvidence.toggle() }
                    }
                }
            }
            .buttonStyle(.borderless)
            .font(.caption)
            if showEvidence, let meta = message.meta { EvidenceList(meta: meta) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.paper))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary.opacity(0.07)))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
    }
}

struct StreamingView: View {
    let text: String
    var thinking: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(text.isEmpty ? (thinking ? "Thinking..." : "Searching your sources...") : "Writing...").font(.caption).foregroundStyle(.secondary)
            }
            if !text.isEmpty {
                Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
    }
}

struct MessageView: View {
    let message: ChatMessage
    @EnvironmentObject var store: AppStore

    var body: some View {
        if message.role == "user" {
            HStack {
                Spacer(minLength: 80)
                Text(message.content)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.accent.opacity(0.14)))
            }
        } else {
            AnswerCard(message: message,
                       onSaveNote: { store.saveAsNote(title: "Chat answer", message: message) },
                       onExport: { store.exportDocx(title: "OpenBook answer", message: message) },
                       onGoogle: { store.createGoogleDoc(title: "OpenBook answer", message: message) })
        }
    }
}
