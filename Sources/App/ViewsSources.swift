import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: Sources

struct SourcesPanel: View {
    let notebook: Notebook
    @EnvironmentObject var store: AppStore
    @State var showURL = false
    @State var showPaste = false
    @State var editing: Source?
    @State var dropTarget = false
    @State var showGoogle = false

    var jobs: [IngestJob] { store.ingestJobs.filter { $0.notebookId == notebook.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Sources").font(.headline)
                Text("\(store.sources.filter { $0.enabled }.count) of \(store.sources.count) on").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button("Files...") { pickFiles() }
                    Button("Web page...") { showURL = true }
                    Button("Paste text...") { showPaste = true }
                    Divider()
                    Button("Google Docs...") { showGoogle = true }
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .fixedSize()
            }
            .padding(10)
            Divider()
            if store.sources.isEmpty && jobs.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 34)).foregroundStyle(.secondary)
                    Text("Drop PDFs, Word files, or text here,\nor use Add. Sources stay in this OpenBook.").multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(jobs) { j in
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            VStack(alignment: .leading) {
                                Text(j.title).lineLimit(1)
                                Text(j.status).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    ForEach(store.sources) { s in
                        SourceRow(source: s, onEdit: { editing = s })
                    }
                }
                .listStyle(.inset)
            }
        }
        .background(dropTarget ? Color.accentColor.opacity(0.08) : Color.clear)
        .onDrop(of: [.fileURL], isTargeted: $dropTarget) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in store.addFiles([url]) } }
                }
            }
            return true
        }
        .sheet(isPresented: $showURL) { URLSheet { store.addWeb($0) } }
        .sheet(isPresented: $showPaste) {
            PasteSheet(heading: "Paste text as a source", note: "Paste an article, transcript, or notes.") { t, b in store.addText(title: t, text: b) }
        }
        .sheet(item: $editing) { s in SourceMetaSheet(source: s) }
        .sheet(isPresented: $showGoogle) { GoogleDocsSheet() }
    }

    func pickFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = Extractor.fileExtensions.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK { store.addFiles(panel.urls) }
    }
}

struct SourceRow: View {
    let source: Source
    var onEdit: () -> Void
    @EnvironmentObject var store: AppStore
    @State var hover = false
    @State var confirmRemove = false

    var body: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { source.enabled }, set: { _ in store.toggleSource(source) }))
                .labelsHidden().toggleStyle(.checkbox).help("Include this source in answers")
            Image(systemName: source.icon).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(source.title).lineLimit(2)
                Text([source.kindLabel, "\(source.words.formatted()) words", source.citeAs].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if hover {
                Button { onEdit() } label: { Image(systemName: "info.circle") }.buttonStyle(.borderless).help("Citation info")
                Button { confirmRemove = true } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Remove from this OpenBook")
            }
        }
        .padding(.vertical, 3)
        .onHover { hover = $0 }
        .opacity(source.enabled ? 1 : 0.5)
        .confirmationDialog("Remove “\(source.title)” from this OpenBook?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) { store.deleteSource(source) }
        }
        .contextMenu {
            Button("Citation info...", action: onEdit)
            if source.origin.hasPrefix("file:") {
                Button("Open original") {
                    NSWorkspace.shared.open(LibraryPaths.files.appendingPathComponent(String(source.origin.dropFirst(5))))
                }
            }
            if source.origin.hasPrefix("http"), let u = URL(string: source.origin) {
                Button("Open web page") { NSWorkspace.shared.open(u) }
            }
            Divider()
            Button("Delete source", role: .destructive) { store.deleteSource(source) }
        }
    }
}

struct URLSheet: View {
    var onAdd: (String) -> Void
    @Environment(\.dismiss) var dismiss
    @State var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add a web page").font(.title3.bold())
            TextField("https://", text: $text).textFieldStyle(.roundedBorder).onSubmit(add)
            Text("The page's text is saved into this OpenBook. Pages behind a login or paywall may not work.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Add", action: add).keyboardShortcut(.defaultAction).disabled(text.trimmed.isEmpty)
            }
        }
        .padding(20).frame(width: 460)
    }

    func add() {
        guard !text.trimmed.isEmpty else { return }
        onAdd(text)
        dismiss()
    }
}

struct PasteSheet: View {
    var heading: String
    var note: String
    var onAdd: (String, String) -> Void
    @Environment(\.dismiss) var dismiss
    @State var title = ""
    @State var body_ = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading).font(.title3.bold())
            Text(note).font(.caption).foregroundStyle(.secondary)
            TextField("Title", text: $title).textFieldStyle(.roundedBorder)
            TextEditor(text: $body_)
                .font(.body)
                .frame(minHeight: 260)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            HStack {
                Text("\(body_.wordCount) words").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Add") { onAdd(title, body_); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(body_.trimmed.isEmpty)
            }
        }
        .padding(20).frame(width: 620, height: 470)
    }
}

struct SourceMetaSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State var source: Source
    @State var looking = false
    @State var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Citation info").font(.title3.bold())
            Form {
                TextField("Title", text: $source.title)
                TextField("Authors (last names, comma-separated)", text: $source.authors)
                TextField("Year", text: $source.year)
                HStack {
                    TextField("DOI", text: $source.doi)
                    Button(looking ? "Looking up..." : "Look up DOI") { lookup() }
                        .disabled(source.doi.trimmed.isEmpty || looking)
                }
            }
            if let c = source.citeAs {
                Text("In-text citation used in Write mode: \(c)").font(.caption)
            } else {
                Text("Add authors and year so drafts can cite this source in APA style.").font(.caption).foregroundStyle(.secondary)
            }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") { store.updateSourceMeta(source); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 520)
    }

    func lookup() {
        looking = true
        Task {
            do {
                let r = try await APA.crossref(doi: source.doi)
                if !r.title.isEmpty { source.title = r.title }
                source.authors = r.authors
                source.year = r.year
                note = "Found on Crossref. Check the details before saving."
            } catch {
                note = error.localizedDescription
            }
            looking = false
        }
    }
}
