import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: Write

struct WriteView: View {
    let notebook: Notebook
    @EnvironmentObject var store: AppStore
    @State var task = ""
    @State var words = 400
    @State var useStyle = true
    @State var useMaster = true
    @State var assignment = ""
    @State var showAssignment = false
    @State var assignmentLoaded = false
    @AppStorage("research.mode") var researchMode = "auto"
    @AppStorage("research.count") var findCount = 6
    @State var showFind = false
    @State var showTitlePage = false

    let templates = [
        QuickAction(title: "Literature review section", icon: "books.vertical", prompt: "Write a literature review section that synthesizes what these sources say about "),
        QuickAction(title: "Problem statement", icon: "exclamationmark.bubble", prompt: "Write a problem statement, grounded in these sources, about "),
        QuickAction(title: "Summary of the evidence", icon: "list.bullet.rectangle", prompt: "Write an academic summary of the evidence these sources provide on "),
        QuickAction(title: "Critique of methods", icon: "magnifyingglass", prompt: "Write a critical evaluation of the methods and limitations of the studies in these sources, focusing on "),
    ]

    var streamingHere: StreamState? {
        if let s = store.streaming, s.notebookId == notebook.id, s.mode == "write" { return s }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("What should I write?").font(.headline)
                    Spacer()
                    Menu("Templates") {
                        ForEach(templates) { t in Button(t.title) { task = t.prompt } }
                    }
                    .fixedSize()
                }
                TextEditor(text: $task)
                    .font(.body)
                    .frame(height: 84)
                    .padding(4)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                DisclosureGroup(isExpanded: $showAssignment) {
                    VStack(alignment: .leading, spacing: 6) {
                        TextEditor(text: $assignment)
                            .font(.callout)
                            .frame(height: 120)
                            .padding(4)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                        HStack {
                            Text("Paste the assignment instructions and grading rubric. The writer follows them; they are never cited as a source. Saved with this OpenBook.")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Import file...") { importAssignment() }
                            Button("Save") { store.saveAssignment(notebook.id, assignment) }
                                .disabled(assignment == store.assignment(for: notebook.id))
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Label(assignment.trimmed.isEmpty ? "Assignment instructions and rubric (optional)" : "Assignment instructions and rubric (\(assignment.wordCount) words)",
                          systemImage: "checklist")
                        .font(.callout.weight(.medium))
                }
                .onAppear {
                    if !assignmentLoaded {
                        assignment = store.assignment(for: notebook.id)
                        showAssignment = !assignment.isEmpty
                        assignmentLoaded = true
                    }
                }
                HStack(spacing: 10) {
                    Picker("Outside sources", selection: $researchMode) {
                        Text("When my sources aren't enough").tag("auto")
                        Text("Always search online").tag("always")
                        Text("Only my sources").tag("off")
                    }
                    .fixedSize()
                    .help("OpenBook writes from your sources first. If they don't cover the assignment, it searches OpenAlex and Europe PMC for published research, reads it (full text when open access, otherwise the abstract), adds it to Sources, and cites it. Sources are never invented.")
                    if researchMode != "off" {
                        Stepper("up to \(findCount) new", value: $findCount, in: 2...20).fixedSize()
                    }
                    Spacer()
                    Button("Find sources...") { showFind = true }
                    Button("Title page...") { showTitlePage = true }
                        .help("APA 7 title page for Word and Google Docs exports")
                }
                .toggleStyle(.checkbox)
                .font(.callout)
                HStack(spacing: 14) {
                    Stepper("About \(words) words", value: $words, in: 100...5000, step: 100).fixedSize()
                    Toggle("In my style", isOn: $useStyle)
                        .disabled(store.styleSamples.isEmpty)
                        .help(store.styleSamples.isEmpty ? "Add writing samples under My Writing Style first." : "Uses your style guide, measured style, and excerpts.")
                    Toggle("Master prompt", isOn: $useMaster)
                    Picker("Citations", selection: Binding(get: { store.citationStyle(for: notebook) }, set: { store.setCiteStyle(notebook.id, $0) })) {
                        ForEach(CitationStyle.allCases) { st in Text(st.short).tag(st) }
                    }
                    .fixedSize()
                    .help("Citation style for in-text citations and the reference list at the end")
                    Spacer()
                    if streamingHere != nil {
                        Button("Stop") { store.cancelStreaming() }
                    }
                    Button("Write draft") {
                        store.saveAssignment(notebook.id, assignment)
                        store.write(task: task, words: words, useStyle: useStyle && !store.styleSamples.isEmpty, useMaster: useMaster, assignment: assignment,
                                    research: researchMode != "off", findCount: findCount)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(task.trimmed.isEmpty || store.isBusy)
                }
                .toggleStyle(.checkbox)
            }
            .padding(12)
            Divider()
            ScrollView {
                VStack(alignment: .leading) {
                    if let s = streamingHere {
                        StreamingView(text: s.text, thinking: s.thinking)
                    } else if let r = store.writeResults[notebook.id] {
                        AnswerCard(message: r,
                                   onSaveNote: { store.saveAsNote(title: String(task.prefix(60)), message: r) },
                                   onExport: { store.exportDocx(title: draftTitle, message: r, titlePage: store.exportTitlePage(notebook.id)) },
                                   onGoogle: { store.createGoogleDoc(title: draftTitle, message: r, titlePage: store.exportTitlePage(notebook.id)) })
                    } else {
                        Text("Drafts use only this OpenBook's sources and active gems, are checked against the sources, and are scored against your writing style.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 30)
                    }
                }
                .padding(16)
            }
        }
        .sheet(isPresented: $showFind) { FindSourcesSheet(notebook: notebook, initialQuery: task) }
        .sheet(isPresented: $showTitlePage) { TitlePageSheet(notebook: notebook) }
    }
}

extension WriteView {
    var draftTitle: String {
        let t = store.titlePage(for: notebook.id).title.trimmed
        if !t.isEmpty { return t }
        let first = task.trimmed.components(separatedBy: .newlines).first ?? ""
        return String(first.split(separator: " ").prefix(12).joined(separator: " "))
    }

    func importAssignment() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = Extractor.fileExtensions.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let doc = try await Extractor.extract(fileURL: url)
                let text = doc.units.map { $0.text }.joined(separator: "\n\n").trimmed
                assignment = assignment.trimmed.isEmpty ? text : assignment + "\n\n" + text
                showAssignment = true
                store.saveAssignment(notebook.id, assignment)
            } catch {
                store.errorMessage = error.localizedDescription
            }
        }
    }
}


// MARK: Notes

struct NotesView: View {
    let notebook: Notebook
    @EnvironmentObject var store: AppStore
    @State var selectedId: String?
    @State var title = ""
    @State var content = ""

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $selectedId) {
                    ForEach(store.notes) { n in
                        VStack(alignment: .leading) {
                            Text(n.title.isEmpty ? "Untitled note" : n.title).lineLimit(1)
                            Text(n.created.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(n.id)
                    }
                }
                HStack {
                    Button { selectedId = store.addNote(title: "New note", content: "") } label: { Image(systemName: "plus") }
                    Button {
                        if let id = selectedId { store.deleteNote(id); selectedId = nil }
                    } label: { Image(systemName: "minus") }
                    .disabled(selectedId == nil)
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(6)
            }
            .frame(minWidth: 200, idealWidth: 230, maxWidth: 320)
            Group {
                if let id = selectedId, store.notes.contains(where: { $0.id == id }) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Title", text: $title).font(.title3).textFieldStyle(.plain)
                        Divider()
                        TextEditor(text: $content).font(.body)
                        HStack {
                            Spacer()
                            Button("Copy") { copyToPasteboard(content) }
                            Button("Export .docx") { store.exportDocx(title: title, text: content, references: []) }
                            Button("Google Doc") { store.createGoogleDoc(title: title, text: content, references: []) }
                            Button("Save") { store.updateNote(id, title: title, content: content) }.keyboardShortcut("s")
                        }
                    }
                    .padding(12)
                } else {
                    Text("Select or create a note. Answers and drafts can be saved here with \"Save as note\".")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 320)
        }
        .onChange(of: selectedId) { old, new in
            if let old, store.notes.contains(where: { $0.id == old }) { store.updateNote(old, title: title, content: content) }
            load(new)
        }
        .onDisappear {
            if let id = selectedId { store.updateNote(id, title: title, content: content) }
        }
    }

    func load(_ id: String?) {
        if let id, let n = store.notes.first(where: { $0.id == id }) {
            title = n.title
            content = n.content
        }
    }
}
