import SwiftUI
import AppKit

// MARK: Find sources online

struct FindSourcesSheet: View {
    let notebook: Notebook
    var initialQuery: String = ""
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State var query = ""
    @State var results: [FoundWork] = []
    @State var picked: Set<String> = []
    @State var searching = false
    @State var searched = false
    @State var apiKey = ""
    @State var showKey = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Find sources online").font(.title3.bold())
            Text("Searches OpenAlex and Europe PMC, free indexes of published research. Open-access articles are downloaded and read in full; the rest are added as their published abstract and marked \u{201C}Abstract only.\u{201D} Every reference comes from the publisher record. Nothing is added until you choose it.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Topic or keywords, e.g. public health leadership competencies evaluation", text: $query)
                    .textFieldStyle(.roundedBorder).onSubmit { search(useModel: false) }
                Button(searching ? "Searching..." : "Search") { search(useModel: false) }
                    .disabled(query.trimmed.isEmpty || searching)
                Button("Use my assignment") { search(useModel: true) }
                    .disabled(searching || (store.assignment(for: notebook.id).trimmed.isEmpty && query.trimmed.isEmpty))
                    .help("Plans several searches from your writing task and the assignment saved in the Write tab")
            }
            List(results) { w in
                HStack(alignment: .top, spacing: 8) {
                    Toggle("", isOn: Binding(get: { picked.contains(w.id) }, set: { on in if on { picked.insert(w.id) } else { picked.remove(w.id) } }))
                        .labelsHidden().toggleStyle(.checkbox)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(w.ref.title).font(.body.weight(.medium)).lineLimit(2)
                        HStack(spacing: 6) {
                            Text(w.byline).lineLimit(1)
                            if w.cited > 0 { Text("\u{00B7} cited \(w.cited)\u{00D7}") }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            Text(w.fullTextLikely ? "Full text (open access)" : "Abstract only")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill((w.fullTextLikely ? Color.green : Color.orange).opacity(0.18)))
                            if w.required { Text("Named in your assignment").font(.caption2.weight(.semibold)).foregroundStyle(Theme.accent) }
                            if let u = URL(string: w.link), !w.link.isEmpty {
                                Button("Open") { NSWorkspace.shared.open(u) }.buttonStyle(.link).font(.caption)
                            }
                        }
                        if !w.abstract.isEmpty {
                            Text(w.abstract).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        }
                    }
                }
                .padding(.vertical, 3)
            }
            .frame(minHeight: 330)
            .overlay {
                if results.isEmpty {
                    Text(searching ? "Searching..." : (searched ? "No readable sources found. Try other keywords." : "Results appear here."))
                        .foregroundStyle(.secondary)
                }
            }
            DisclosureGroup("OpenAlex API key (optional)", isExpanded: $showKey) {
                HStack {
                    SecureField(store.openAlexKey == nil ? "Paste a free key" : "Key saved", text: $apiKey).textFieldStyle(.roundedBorder)
                    Button("Save") { _ = Keychain.set(apiKey.trimmed, for: "openalex-key"); apiKey = "" }.disabled(apiKey.trimmed.isEmpty)
                }
                Text("Without a key, OpenAlex allows about 100 searches a day shared by your network. A free key from openalex.org/settings/api gives you your own daily allowance. Europe PMC needs no key.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            HStack {
                Text("\(picked.count) selected").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Add \(picked.count) source\(picked.count == 1 ? "" : "s")") {
                    store.addFoundWorksInBackground(results.filter { picked.contains($0.id) }, notebookId: notebook.id)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(picked.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 780, height: 640)
        .onAppear { if query.isEmpty { query = initialQuery.count <= 200 ? initialQuery : "" } }
    }

    func search(useModel: Bool) {
        searching = true
        results = []
        let q = query.trimmed.isEmpty ? String(store.assignment(for: notebook.id).prefix(400)) : query.trimmed
        Task {
            let r = await store.searchWorks(notebookId: notebook.id, query: q, assignment: useModel ? store.assignment(for: notebook.id) : "", useModel: useModel)
            results = Array(r.prefix(30))
            picked = Set(results.filter { $0.required }.map { $0.id })
            if useModel { picked.formUnion(results.prefix(10).map { $0.id }) }
            searching = false
            searched = true
        }
    }
}

// MARK: APA title page

struct TitlePageSheet: View {
    let notebook: Notebook
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State var tp = TitlePage()
    @State var on = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("APA title page").font(.title3.bold())
            Text("Added to Word and Google Docs exports of drafts from this OpenBook, in APA 7 student-paper format: title, your name, institution, course, instructor, and due date, with page numbers at the top right.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle("Include a title page", isOn: $on)
            Form {
                TextField("Paper title", text: $tp.title)
                TextField("Your name", text: $tp.author)
                TextField("Department and institution", text: $tp.affiliation, prompt: Text("School of ..., University of ..."))
                TextField("Course number and name", text: $tp.course, prompt: Text("DEL 904: Public Policy"))
                TextField("Instructor", text: $tp.instructor, prompt: Text("Dr. ..."))
                TextField("Due date", text: $tp.date, prompt: Text("December 13, 2026"))
            }
            .formStyle(.grouped)
            .disabled(!on)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    store.saveTitlePage(tp, for: notebook.id)
                    store.setTitlePageEnabled(notebook.id, on)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear {
            tp = store.titlePage(for: notebook.id)
            on = store.titlePageEnabled(notebook.id) || tp.isEmpty
        }
    }
}
