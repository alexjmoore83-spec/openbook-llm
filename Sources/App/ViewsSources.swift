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
    @State var showGoogleLink = false
    @State var showFind = false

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
                    Button("Find sources online...") { showFind = true }
                    Divider()
                    Button("Google Doc link...") { showGoogleLink = true }
                    Button("Google Docs (signed in)...") { showGoogle = true }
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
        .sheet(isPresented: $showGoogleLink) { GoogleLinkSheet() }
        .sheet(isPresented: $showFind) { FindSourcesSheet(notebook: notebook) }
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
                Text([source.kindLabel, "\(source.words.formatted()) words", source.citeAs ?? "reference needed"].joined(separator: " · "))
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

struct GoogleLinkSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State var link = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add a Google Doc by link").font(.title3.bold())
            TextField("https://docs.google.com/document/d/...", text: $link).textFieldStyle(.roundedBorder)
            Text("Free, no sign-in. In Google Docs choose Share > General access > Anyone with the link, then paste the link here. Private documents need Sign in with Google (Settings > Google).")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Add") { store.addGoogleDocLink(link); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(link.trimmed.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}

struct SourceMetaSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let source: Source
    @State var ref: RefMeta
    @State var authors: String
    @State var editors: String
    @State var looking = false
    @State var note: String?

    init(source: Source) {
        self.source = source
        let m = source.meta
        _ref = State(initialValue: m)
        _authors = State(initialValue: RefMeta.peopleString(m.authors))
        _editors = State(initialValue: RefMeta.peopleString(m.editors))
    }

    var current: RefMeta {
        var r = ref
        r.authors = RefMeta.parsePeople(authors)
        r.editors = RefMeta.parsePeople(editors)
        return r
    }

    var containerLabel: String {
        switch ref.type {
        case "chapter": return "Book title"
        case "web": return "Website name"
        case "book", "report": return "Series (optional)"
        default: return "Journal"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Reference").font(.title3.bold())
                Spacer()
                if !ref.verifiedBy.isEmpty {
                    Label("Found via \(ref.verifiedBy)", systemImage: "checkmark.seal.fill").font(.caption).foregroundStyle(.green)
                } else {
                    Label("Not verified yet", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
            }
            Form {
                Picker("Type", selection: $ref.type) {
                    Text("Journal article").tag("article")
                    Text("Book").tag("book")
                    Text("Book chapter").tag("chapter")
                    Text("Report").tag("report")
                    Text("Web page").tag("web")
                }
                TextField("Authors (Last, First; Last, First)", text: $authors)
                TextField("Year", text: $ref.year)
                TextField("Title", text: $ref.title)
                TextField(containerLabel, text: $ref.container)
                if ref.type == "chapter" { TextField("Editors (Last, First; Last, First)", text: $editors) }
                if ref.type == "article" {
                    HStack {
                        TextField("Volume", text: $ref.volume)
                        TextField("Issue", text: $ref.issue)
                        TextField("Pages", text: $ref.pages)
                    }
                }
                if ref.type == "chapter" { TextField("Pages", text: $ref.pages) }
                if ref.type == "book" || ref.type == "chapter" || ref.type == "report" {
                    HStack {
                        TextField("Publisher", text: $ref.publisher)
                        TextField("Edition", text: $ref.edition)
                    }
                }
                if ref.type == "web" { TextField("Date published (2024, March 3)", text: $ref.date) }
                HStack {
                    TextField("DOI", text: $ref.doi)
                    TextField("ISBN", text: $ref.isbn)
                }
                TextField("URL", text: $ref.url)
            }
            .formStyle(.grouped)
            .frame(minHeight: 360)
            VStack(alignment: .leading, spacing: 4) {
                Text("Preview (\(store.defaultCiteStyle.short))").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text((try? AttributedString(markdown: CiteFormatter.reference(current, style: store.defaultCiteStyle, number: 1))) ?? AttributedString(""))
                    .font(Theme.serif(13))
                    .textSelection(.enabled)
                Text("In text: " + CiteFormatter.inText(current, style: store.defaultCiteStyle, number: 1)).font(.caption)
            }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button(looking ? "Searching..." : "Find reference online") { lookup() }
                    .disabled(looking)
                    .help("Looks up the DOI on Crossref, the ISBN on Google Books and Open Library, or the title and author")
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    var s = source
                    s.ref = current
                    store.updateSourceMeta(s)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620)
    }

    func lookup() {
        looking = true
        note = nil
        let first = RefMeta.parsePeople(authors).first?.family ?? ""
        Task {
            if let found = await RefFinder.lookup(doi: ref.doi, isbn: ref.isbn, title: ref.title, author: first) {
                ref = found
                authors = RefMeta.peopleString(found.authors)
                editors = RefMeta.peopleString(found.editors)
                note = "Found via \(found.verifiedBy). Check the details, then Save."
            } else {
                note = "No match found. Add the DOI or ISBN if the document shows one, or fill in the fields yourself."
            }
            looking = false
        }
    }
}
