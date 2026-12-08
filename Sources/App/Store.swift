import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum SidebarItem: Hashable {
    case home
    case notebook(String)
    case gems
    case style
    case settings
}

struct IngestJob: Identifiable, Hashable {
    var id: String
    var notebookId: String
    var title: String
    var status: String
}

struct StreamState: Equatable {
    var notebookId: String
    var mode: String
    var text: String
    var thinking: Bool = false
}

struct Resolved {
    let provider: Provider
    let model: String
    let key: String?
    let thinking: String
}

@MainActor
final class AppStore: ObservableObject {
    @Published var notebooks: [Notebook] = []
    @Published var selection: SidebarItem? { didSet { selectionChanged() } }
    @Published var sourceCounts: [String: Int] = [:]
    @Published var sources: [Source] = []
    @Published var chats: [Chat] = []
    @Published var currentChatId: String? { didSet { messages = currentChatId.map { loadMessages(chat: $0) } ?? [] } }
    @Published var messages: [ChatMessage] = []
    @Published var gems: [Gem] = []
    @Published var activeGemIds: Set<String> = []
    @Published var showSources = true
    @Published var showNewOpenBook = false
    @Published var googleEmail: String?
    @Published var googleClientId: String = ""
    private var googleAccess: (token: String, expires: Date)?
    @Published var notes: [Note] = []
    @Published var providers: [Provider] = []
    @Published var keyStatus: [String: Bool] = [:]
    @Published var defaultProviderId: String = "claude"
    @Published var styleSamples: [StyleSample] = []
    @Published var styleGuide: String = ""
    @Published var authorMetrics: StyleMetrics?
    @Published var masterPrompt: String = DefaultPrompts.master
    @Published var ingestJobs: [IngestJob] = []
    @Published var streaming: StreamState?
    @Published var writeResults: [String: ChatMessage] = [:]
    @Published var errorMessage: String?
    @Published var statusMessage: String?
    @Published var buildingStyle = false
    @Published var findingSources: Set<String> = []

    private(set) var db: Database!
    private var currentTask: Task<Void, Never>?

    static let noSourcesText = "This OpenBook has no sources switched on yet. Add files, web pages, or text in the Sources panel, then ask again."

    var isBusy: Bool { streaming != nil }

    var currentNotebook: Notebook? {
        if case .notebook(let id) = selection { return notebooks.first { $0.id == id } }
        return nil
    }

    init() {
        do { try openLibrary() } catch { errorMessage = error.localizedDescription }
        Headless.startIfRequested(self)
    }

    // MARK: Library

    func openLibrary() throws {
        let d = try Database(path: LibraryPaths.database.path)
        try d.exec(Database.schema)
        for sql in ["ALTER TABLE sources ADD COLUMN ref TEXT NOT NULL DEFAULT ''",
                    "ALTER TABLE notebooks ADD COLUMN cite_style TEXT NOT NULL DEFAULT ''",
                    "ALTER TABLE notebooks ADD COLUMN model TEXT NOT NULL DEFAULT ''",
                    "ALTER TABLE notebooks ADD COLUMN thinking TEXT NOT NULL DEFAULT 'off'"] {
            try? d.exec(sql)
        }
        db = d
        seedProviders()
        seedGems()
        reloadAll()
    }

    func reloadAll() {
        notebooks = loadNotebooks()
        sourceCounts = loadSourceCounts()
        gems = loadGems()
        providers = loadProviders()
        refreshKeyStatus()
        defaultProviderId = kv("default_provider") ?? "claude"
        masterPrompt = kv("master_prompt") ?? DefaultPrompts.master
        styleGuide = kv("style_guide") ?? ""
        googleClientId = kv("google_client_id") ?? ""
        let gmail = kv("google_email") ?? ""
        googleEmail = (Keychain.exists("google-refresh-token") && !gmail.isEmpty) ? gmail : nil
        styleSamples = loadStyleSamples()
        recomputeAuthorMetrics()
        selection = .home
    }

    func kv(_ k: String) -> String? {
        (try? db.query("SELECT v FROM kv WHERE k=?", [.text(k)]))?.first?["v"]?.string
    }

    func setKV(_ k: String, _ v: String) {
        try? db.run("INSERT INTO kv(k,v) VALUES(?,?) ON CONFLICT(k) DO UPDATE SET v=excluded.v", [.text(k), .text(v)])
    }

    private func selectionChanged() {
        guard let nb = currentNotebook else {
            sources = []; chats = []; currentChatId = nil; notes = []; activeGemIds = []
            return
        }
        sources = loadSources(nb.id)
        chats = loadChats(nb.id)
        notes = loadNotes(nb.id)
        activeGemIds = loadActiveGems(nb.id)
        currentChatId = chats.first?.id
    }

    // MARK: Notebooks

    func loadNotebooks() -> [Notebook] {
        ((try? db.query("SELECT * FROM notebooks ORDER BY updated DESC, created DESC")) ?? []).map { r in
            Notebook(id: r.str("id"), name: r.str("name"), about: r.str("about"), color: r.int("color"), symbol: r.str("symbol"),
                     created: r.date("created"), updated: r.date("updated"), providerId: r.optStr("provider_id"),
                     model: r.str("model"), thinking: r.optStr("thinking") ?? "off", outside: r.bool("outside"), citeStyle: r.str("cite_style"))
        }
    }

    func loadSourceCounts() -> [String: Int] {
        var out: [String: Int] = [:]
        for r in (try? db.query("SELECT notebook_id, COUNT(*) AS n FROM sources GROUP BY notebook_id")) ?? [] {
            out[r.str("notebook_id")] = r.int("n")
        }
        return out
    }

    @discardableResult
    func createNotebook(name: String, about: String = "", color: Int = 0, symbol: String = "book.closed.fill") -> String {
        let id = newID()
        let n = name.trimmed.isEmpty ? "New OpenBook" : name.trimmed
        let now = Date().timeIntervalSince1970
        try? db.run("INSERT INTO notebooks(id,name,about,color,symbol,created,updated,outside) VALUES(?,?,?,?,?,?,?,0)",
                    [.text(id), .text(n), .text(about.trimmed), .int(Int64(color)), .text(symbol), .double(now), .double(now)])
        notebooks = loadNotebooks()
        selection = .notebook(id)
        return id
    }

    func updateNotebook(_ id: String, name: String, about: String, color: Int, symbol: String) {
        let n = name.trimmed
        guard !n.isEmpty else { return }
        try? db.run("UPDATE notebooks SET name=?, about=?, color=?, symbol=? WHERE id=?",
                    [.text(n), .text(about.trimmed), .int(Int64(color)), .text(symbol), .text(id)])
        notebooks = loadNotebooks()
    }

    func touchNotebook(_ id: String) {
        try? db.run("UPDATE notebooks SET updated=? WHERE id=?", [.double(Date().timeIntervalSince1970), .text(id)])
    }

    func deleteNotebook(_ id: String) {
        let srcs = (try? db.query("SELECT origin FROM sources WHERE notebook_id=?", [.text(id)])) ?? []
        for s in srcs { removeStoredFile(s.str("origin")) }
        let database = db!
        try? database.transaction {
            for t in ["chunks", "sources", "messages", "chats", "notes", "notebook_gems"] {
                try database.run("DELETE FROM \(t) WHERE notebook_id=?", [.text(id)])
            }
            try database.run("DELETE FROM notebooks WHERE id=?", [.text(id)])
        }
        SearchIndex.shared.invalidate(id)
        writeResults[id] = nil
        notebooks = loadNotebooks()
        sourceCounts = loadSourceCounts()
        selection = .home
    }

    func setNotebookProvider(_ id: String, _ providerId: String?) {
        try? db.run("UPDATE notebooks SET provider_id=?, model='' WHERE id=?", [providerId.map { .text($0) } ?? .null, .text(id)])
        notebooks = loadNotebooks()
    }

    func setNotebookModel(_ id: String, providerId: String, model: String) {
        try? db.run("UPDATE notebooks SET provider_id=?, model=? WHERE id=?", [.text(providerId), .text(model), .text(id)])
        notebooks = loadNotebooks()
    }

    func setThinking(_ id: String, _ level: String) {
        try? db.run("UPDATE notebooks SET thinking=? WHERE id=?", [.text(level), .text(id)])
        notebooks = loadNotebooks()
    }

    func setOutside(_ id: String, _ on: Bool) {
        try? db.run("UPDATE notebooks SET outside=? WHERE id=?", [.int(on ? 1 : 0), .text(id)])
        notebooks = loadNotebooks()
    }

    // MARK: Sources

    func loadSources(_ nbId: String) -> [Source] {
        ((try? db.query("SELECT * FROM sources WHERE notebook_id=? ORDER BY added", [.text(nbId)])) ?? []).map { r in
            Source(id: r.str("id"), notebookId: r.str("notebook_id"), title: r.str("title"), kind: r.str("kind"), origin: r.str("origin"),
                   added: r.date("added"), words: r.int("words"), enabled: r.bool("enabled"), authors: r.str("authors"), year: r.str("year"), doi: r.str("doi"), ref: JSON.decode(RefMeta.self, r.optStr("ref")))
        }
    }

    func refreshSources() {
        if let nb = currentNotebook { sources = loadSources(nb.id) }
        sourceCounts = loadSourceCounts()
    }

    private func removeStoredFile(_ origin: String) {
        guard origin.hasPrefix("file:") else { return }
        try? FileManager.default.removeItem(at: LibraryPaths.files.appendingPathComponent(String(origin.dropFirst(5))))
    }

    func toggleSource(_ s: Source) {
        try? db.run("UPDATE sources SET enabled=? WHERE id=?", [.int(s.enabled ? 0 : 1), .text(s.id)])
        SearchIndex.shared.invalidate(s.notebookId)
        refreshSources()
    }

    func deleteSource(_ s: Source) {
        removeStoredFile(s.origin)
        try? db.run("DELETE FROM chunks WHERE source_id=?", [.text(s.id)])
        try? db.run("DELETE FROM sources WHERE id=?", [.text(s.id)])
        SearchIndex.shared.invalidate(s.notebookId)
        refreshSources()
    }

    func updateSourceMeta(_ s: Source) {
        let refJSON = s.ref.flatMap { JSON.encode($0) } ?? ""
        let title = (s.ref?.title.trimmed.isEmpty == false) ? s.ref!.title.trimmed : s.title.trimmed
        try? db.run("UPDATE sources SET title=?, ref=?, doi=? WHERE id=?", [.text(title), .text(refJSON), .text(s.ref?.doi ?? s.doi), .text(s.id)])
        refreshSources()
    }

    // MARK: Citation style

    func assignment(for nbId: String) -> String { kv("assignment:" + nbId) ?? "" }

    func saveAssignment(_ nbId: String, _ text: String) { setKV("assignment:" + nbId, text) }

    /// Adds references for works cited from inside sources that have no single reference (for example, articles in a course reader).
    func completeReferences(_ base: (CitationStyle, [String]), answer: String, notebookId: String, context: String) async -> [String] {
        let style = base.0
        guard style != .ieee && style != .mla9 else { return base.1 }
        let known = loadSources(notebookId).filter { $0.referenceVerified || !$0.meta.authors.isEmpty }.map { $0.meta }
        var found: [String] = []
        var unresolved: [String] = []
        for c in Verifier.citedWorks(Verifier.cleanText(answer)).prefix(15) {
            if known.contains(where: { $0.authors.first?.family.lowercased() == c.surname.lowercased() && $0.year == c.year }) { continue }
            if let ref = await RefFinder.findCited(surname: c.surname, year: c.year, context: context) {
                let entry = CiteFormatter.reference(ref, style: style)
                if !base.1.contains(entry) && !found.contains(entry) { found.append(entry) }
            } else {
                unresolved.append("[CHECK] \(c.surname) (\(c.year)): the full reference wasn't found automatically. Add it from the source document.")
            }
        }
        return (base.1 + found).sorted { $0.lowercased() < $1.lowercased() } + unresolved
    }

    var defaultCiteStyle: CitationStyle { CitationStyle(rawValue: kv("cite_style") ?? "") ?? .apa7 }

    func citationStyle(for nb: Notebook?) -> CitationStyle {
        if let raw = nb?.citeStyle, let st = CitationStyle(rawValue: raw) { return st }
        return defaultCiteStyle
    }

    func setCiteStyle(_ nbId: String, _ style: CitationStyle) {
        try? db.run("UPDATE notebooks SET cite_style=? WHERE id=?", [.text(style.rawValue), .text(nbId)])
        notebooks = loadNotebooks()
    }

    func setDefaultCiteStyle(_ style: CitationStyle) {
        setKV("cite_style", style.rawValue)
        objectWillChange.send()
    }

    /// Formats the reference list for the sources actually cited in an answer.
    func buildReferences(report: VerificationReport, passages: [PassageRef], notebookId: String) -> (CitationStyle, [String]) {
        let style = citationStyle(for: notebooks.first { $0.id == notebookId })
        let used = Set(report.labelStatus.keys)
        var byId: [String: Source] = [:]
        for src in loadSources(notebookId) { byId[src.id] = src }
        var seen = Set<String>()
        var items: [(Int, String, String)] = []
        for p in passages where used.contains(p.label) && !seen.contains(p.sourceId) {
            seen.insert(p.sourceId)
            guard let src = byId[p.sourceId] else { continue }
            if !src.referenceVerified && src.meta.authors.isEmpty { continue }
            let n = p.number ?? 0
            let entry = CiteFormatter.reference(src.meta, style: style, number: n)
            items.append((n, entry.lowercased(), entry))
        }
        let sorted = style == .ieee ? items.sorted { $0.0 < $1.0 } : items.sorted { $0.1 < $1.1 }
        return (style, sorted.map { $0.2 })
    }

    func addFiles(_ urls: [URL]) {
        guard let nb = currentNotebook else { return }
        for url in urls {
            guard Extractor.fileExtensions.contains(url.pathExtension.lowercased()) else {
                errorMessage = "\(url.lastPathComponent) isn't a supported file type. Use PDF, Word, RTF, text, Markdown, or HTML."
                continue
            }
            ingest(notebookId: nb.id, label: url.lastPathComponent, file: url, origin: "") {
                try await Extractor.extract(fileURL: url)
            }
        }
    }

    func addWeb(_ input: String) {
        guard let nb = currentNotebook else { return }
        var str = input.trimmed
        if !str.lowercased().hasPrefix("http") { str = "https://" + str }
        guard let url = URL(string: str), url.host != nil else {
            errorMessage = "That doesn't look like a web address."
            return
        }
        ingest(notebookId: nb.id, label: url.host ?? str, file: nil, origin: url.absoluteString) {
            try await Extractor.extract(webURL: url)
        }
    }

    func addText(title: String, text: String) {
        guard let nb = currentNotebook else { return }
        let t = title.trimmed.isEmpty ? "Pasted text" : title.trimmed
        ingest(notebookId: nb.id, label: t, file: nil, origin: "") {
            ExtractedDoc(title: t, kind: "text", units: [ExtractedUnit(page: 0, text: text)])
        }
    }

    private func ingest(notebookId: String, label: String, file: URL?, origin: String, extract: @escaping () async throws -> ExtractedDoc) {
        let job = IngestJob(id: newID(), notebookId: notebookId, title: label, status: "Reading...")
        ingestJobs.append(job)
        let database = db!
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let doc = try await extract()
                let drafts = Chunker.chunk(doc.units)
                guard !drafts.isEmpty else {
                    throw AppError("No readable text found in \(label). Scanned PDFs need text recognition (OCR) before they can be added.")
                }
                await self?.setJobStatus(job.id, "Indexing \(drafts.count) passages...")
                let sid = newID()
                var storedOrigin = origin
                if let file {
                    let name = sid + "." + file.pathExtension.lowercased()
                    try? FileManager.default.copyItem(at: file, to: LibraryPaths.files.appendingPathComponent(name))
                    storedOrigin = "file:" + name
                }
                var embs: [Data?] = []
                embs.reserveCapacity(drafts.count)
                for (i, d) in drafts.enumerated() {
                    embs.append(Embedder.shared.vector(d.text)?.data)
                    if i % 200 == 199 { await self?.setJobStatus(job.id, "Indexing \(i + 1) of \(drafts.count)...") }
                }
                await self?.setJobStatus(job.id, "Finding the full reference...")
                let ref = doc.kind == "text" ? nil : await RefFinder.identify(doc)
                let finalTitle = (ref?.title.trimmed.isEmpty == false) ? ref!.title.trimmed : doc.title
                let refJSON = ref.flatMap { JSON.encode($0) } ?? ""
                let now = Date().timeIntervalSince1970
                let finalOrigin = storedOrigin
                try database.transaction {
                    try database.run("INSERT INTO sources(id,notebook_id,title,kind,origin,added,words,enabled,ref,doi) VALUES(?,?,?,?,?,?,?,1,?,?)",
                                     [.text(sid), .text(notebookId), .text(finalTitle), .text(doc.kind), .text(finalOrigin), .double(now), .int(Int64(doc.words)), .text(refJSON), .text(ref?.doi ?? "")])
                    for (i, d) in drafts.enumerated() {
                        try database.run("INSERT INTO chunks(source_id,notebook_id,ord,page,text,emb) VALUES(?,?,?,?,?,?)",
                                         [.text(sid), .text(notebookId), .int(Int64(i)), .int(Int64(d.page)), .text(d.text), embs[i].map { .blob($0) } ?? .null])
                    }
                    // The full text replaces an abstract-only copy of the same work found online earlier.
                    if let d = ref?.doi, !d.trimmed.isEmpty {
                        try AppStore.removeAbstractCopies(doi: d, notebookId: notebookId, keep: sid, database: database)
                    }
                }
                SearchIndex.shared.invalidate(notebookId)
                await self?.finishJob(job.id, notebookId: notebookId, error: nil)
            } catch {
                await self?.finishJob(job.id, notebookId: notebookId, error: error)
            }
        }
    }

    func setJobStatus(_ id: String, _ status: String) {
        if let i = ingestJobs.firstIndex(where: { $0.id == id }) { ingestJobs[i].status = status }
    }

    func finishJob(_ id: String, notebookId: String, error: Error?) {
        ingestJobs.removeAll { $0.id == id }
        if let error { errorMessage = error.localizedDescription } else { touchNotebook(notebookId) }
        refreshSources()
    }

    // MARK: Chat and writing

    func loadChats(_ nbId: String) -> [Chat] {
        ((try? db.query("SELECT * FROM chats WHERE notebook_id=? ORDER BY updated DESC", [.text(nbId)])) ?? []).map { r in
            Chat(id: r.str("id"), notebookId: r.str("notebook_id"), title: r.str("title"), created: r.date("created"), updated: r.date("updated"))
        }
    }

    @discardableResult
    func newChat() -> String? {
        guard let nb = currentNotebook else { return nil }
        if let empty = chats.first(where: { $0.title == "New chat" }), currentChatId == empty.id, messages.isEmpty { return empty.id }
        let id = newID()
        let now = Date().timeIntervalSince1970
        try? db.run("INSERT INTO chats(id,notebook_id,title,created,updated) VALUES(?,?,?,?,?)", [.text(id), .text(nb.id), .text("New chat"), .double(now), .double(now)])
        chats = loadChats(nb.id)
        currentChatId = id
        return id
    }

    func renameChat(_ id: String, title: String) {
        let t = title.trimmed
        guard !t.isEmpty else { return }
        try? db.run("UPDATE chats SET title=? WHERE id=?", [.text(t), .text(id)])
        if let nb = currentNotebook { chats = loadChats(nb.id) }
    }

    func touchChat(_ id: String) {
        try? db.run("UPDATE chats SET updated=? WHERE id=?", [.double(Date().timeIntervalSince1970), .text(id)])
        if let nb = currentNotebook {
            let keep = currentChatId
            chats = loadChats(nb.id)
            if currentChatId != keep { currentChatId = keep }
        }
    }

    func deleteChat(_ id: String) {
        try? db.run("DELETE FROM messages WHERE chat_id=?", [.text(id)])
        try? db.run("DELETE FROM chats WHERE id=?", [.text(id)])
        if let nb = currentNotebook { chats = loadChats(nb.id) }
        if currentChatId == id { currentChatId = chats.first?.id }
    }

    func loadMessages(chat chatId: String) -> [ChatMessage] {
        ((try? db.query("SELECT * FROM messages WHERE chat_id=? ORDER BY created", [.text(chatId)])) ?? []).map { r in
            ChatMessage(id: r.str("id"), notebookId: r.str("notebook_id"), chatId: r.str("chat_id"), role: r.str("role"), content: r.str("content"),
                        created: r.date("created"), meta: JSON.decode(AnswerMeta.self, r.optStr("meta")))
        }
    }

    func saveMessage(_ m: ChatMessage) {
        let meta: DBValue = m.meta.flatMap { JSON.encode($0) }.map { .text($0) } ?? .null
        try? db.run("INSERT INTO messages(id,notebook_id,chat_id,role,content,created,meta) VALUES(?,?,?,?,?,?,?)",
                    [.text(m.id), .text(m.notebookId), .text(m.chatId), .text(m.role), .text(m.content), .double(m.created.timeIntervalSince1970), meta])
    }

    func clearChat() {
        guard let id = currentChatId else { return }
        try? db.run("DELETE FROM messages WHERE chat_id=?", [.text(id)])
        messages = []
    }

    func resolve(_ nb: Notebook?) throws -> Resolved {
        let pid = nb?.providerId ?? defaultProviderId
        guard let p = providers.first(where: { $0.id == pid }) ?? providers.first(where: { $0.id == defaultProviderId }) else {
            throw AppError("No model provider is set up. Open Settings > Models.")
        }
        let key = Keychain.get(p.id)
        if (key ?? "").isEmpty && !p.isLocal {
            throw AppError("Add your \(p.name) API key in Settings > Models first.")
        }
        var model = p.model.trimmed
        if let nb, nb.providerId == p.id, !nb.model.trimmed.isEmpty { model = nb.model.trimmed }
        if model.isEmpty {
            throw AppError("Choose a model for \(p.name): use the model button in the OpenBook header, or Settings > Models.")
        }
        return Resolved(provider: p, model: model, key: key, thinking: nb?.thinking ?? "off")
    }

    func retrieve(_ nbId: String, query: String, k: Int, coverage: Bool, focusText: String? = nil, maxChars: Int = 80_000) async throws -> [PassageRef] {
        let database = db!
        var byId: [String: Source] = [:]
        for s in loadSources(nbId) { byId[s.id] = s }
        let hits: [IndexedChunk] = try await Task.detached(priority: .userInitiated) {
            coverage
                ? try SearchIndex.shared.coverage(notebookId: nbId, maxChunks: k, db: database)
                : (focusText != nil
                    ? try SearchIndex.shared.smartSearch(notebookId: nbId, query: query, focusText: focusText ?? "", k: k, maxChars: maxChars, db: database)
                    : try SearchIndex.shared.search(notebookId: nbId, query: query, k: k, db: database))
        }.value
        let style = citationStyle(for: notebooks.first { $0.id == nbId })
        var numbers: [String: Int] = [:]
        for h in hits where numbers[h.sourceId] == nil { numbers[h.sourceId] = numbers.count + 1 }
        var out: [PassageRef] = []
        var total = 0
        for h in hits {
            if total > maxChars { break }
            total += h.text.count
            let s = byId[h.sourceId]
            let n = numbers[h.sourceId] ?? 0
            out.append(PassageRef(label: "S\(out.count + 1)", sourceId: h.sourceId, sourceTitle: s?.title ?? "Source", page: h.page, text: h.text,
                                  citeAs: s?.citeAs(style, number: n), number: n, abstractOnly: s?.kind == "abstract" ? true : nil))
        }
        return out
    }

    private func normalizeTurns(_ msgs: [LLMMessage]) -> [LLMMessage] {
        var out: [LLMMessage] = []
        for m in msgs where !m.content.trimmed.isEmpty {
            if let last = out.last, last.role == m.role {
                out[out.count - 1].content += "\n\n" + m.content
            } else {
                out.append(m)
            }
        }
        while out.first?.role == "assistant" { out.removeFirst() }
        return out
    }

    private func streamCollect(_ r: Resolved, system: String, messages msgs: [LLMMessage], maxTokens: Int, notebookId: String, mode: String) async throws -> String {
        var raw = ""
        var thinking = false
        var truncated = false
        let stream = LLMClient.stream(provider: r.provider, model: r.model, key: r.key, system: system, messages: normalizeTurns(msgs),
                                      maxTokens: maxTokens, thinking: r.thinking)
        for try await piece in stream {
            try Task.checkCancellation()
            if piece == LLMClient.truncatedSignal { truncated = true; continue }
            if piece == LLMClient.thinkingSignal {
                if !thinking {
                    thinking = true
                    streaming = StreamState(notebookId: notebookId, mode: mode, text: Verifier.answerPart(raw), thinking: true)
                }
                continue
            }
            raw += piece
            streaming = StreamState(notebookId: notebookId, mode: mode, text: Verifier.answerPart(raw), thinking: false)
        }
        if raw.trimmed.isEmpty { throw AppError("\(r.provider.name) returned an empty reply. Try again or pick another model.") }
        if truncated && !raw.lowercased().contains("</answer>") {
            raw += "\n\n[GAP: the model stopped at its output limit here; ask again for the rest or for a shorter draft]"
        }
        return raw
    }

    private func runJob(notebookId: String, mode: String,
                        work: @escaping @MainActor () async throws -> (String, AnswerMeta?),
                        completion: @escaping @MainActor (String, AnswerMeta?) -> Void,
                        failure: (@MainActor () -> Void)? = nil) {
        streaming = StreamState(notebookId: notebookId, mode: mode, text: "")
        currentTask = Task { [weak self] in
            do {
                let (answer, meta) = try await work()
                self?.streaming = nil
                completion(answer, meta)
            } catch is CancellationError {
                self?.streaming = nil
                failure?()
            } catch {
                self?.streaming = nil
                if !Task.isCancelled { self?.errorMessage = error.localizedDescription }
                failure?()
            }
        }
    }

    func cancelStreaming() {
        currentTask?.cancel()
        currentTask = nil
        streaming = nil
    }

    func ask(_ question: String, coverage: Bool = false) {
        guard let nb = currentNotebook, streaming == nil else { return }
        let q = question.trimmed
        guard !q.isEmpty else { return }
        guard let chatId = currentChatId ?? newChat() else { return }
        let history = Array(messages.suffix(6))
        let isFirst = messages.isEmpty
        let userMsg = ChatMessage(id: newID(), notebookId: nb.id, chatId: chatId, role: "user", content: q, created: Date(), meta: nil)
        saveMessage(userMsg)
        messages.append(userMsg)
        if isFirst { renameChat(chatId, title: String(q.prefix(60))) }
        touchChat(chatId)
        touchNotebook(nb.id)
        let gemsNow = activeGems
        let prevUser = history.last(where: { $0.role == "user" })?.content
        let askedForSources = !coverage && Discover.asksForSources(q)
        let wantsResearch = askedForSources || (!coverage && AppStore.researchOn && q.count > 280)
        runJob(notebookId: nb.id, mode: "chat", work: { [unowned self] in
            let r = try self.resolve(nb)
            var query = q
            if !coverage, q.count < 80, let prevUser { query = prevUser + " " + q }
            var notice: String? = nil
            var sourceNote = ""
            let long = q.count > 280 || wantsResearch
            let context = q.count > 280 ? q : ((prevUser ?? "") + "\n" + q)
            if long { await self.identifyMissingReferences(nb) }
            if wantsResearch && q.count < 280 { query = context }
            var passages = try await self.retrieve(nb.id, query: query, k: coverage ? 40 : (long ? 70 : 14), coverage: coverage,
                                                   focusText: long ? context : nil, maxChars: long ? (r.provider.isLocal ? 40_000 : 90_000) : 50_000)
            if wantsResearch {
                // A writing task (searched only if your sources fall short) or an explicit request for outside sources.
                var lines: [String] = []
                let show: @MainActor (String) -> Void = { line in
                    lines.append(line)
                    self.streaming = StreamState(notebookId: nb.id, mode: "chat", text: lines.joined(separator: "\n\n"))
                }
                let g = try await self.gatherOutsideSources(notebook: nb, task: context, assignment: "", passages: passages, force: askedForSources, show: show)
                if let question = g.question { return (question, nil) }
                notice = g.notice
                sourceNote = g.note
                if g.added {
                    show("Answering from \(self.loadSources(nb.id).filter { $0.enabled }.count) sources...")
                    passages = try await self.retrieve(nb.id, query: query, k: 70, coverage: false, focusText: context,
                                                       maxChars: r.provider.isLocal ? 40_000 : 90_000)
                }
            }
            guard !passages.isEmpty else { return (AppStore.noSourcesText, nil) }
            var msgs = history.map { LLMMessage(role: $0.role, content: $0.role == "assistant" ? Verifier.cleanText($0.content) : $0.content) }
            msgs.append(LLMMessage(role: "user", content: Prompts.chatUser(question: sourceNote.isEmpty ? q : q + "\n\n" + sourceNote, passages: passages)))
            let raw = try await self.streamCollect(r, system: Prompts.chatSystem(outside: nb.outside, gems: gemsNow, citeStyle: self.citationStyle(for: nb)), messages: msgs,
                                                   maxTokens: (coverage || long) ? 12000 : 3000, notebookId: nb.id, mode: "chat")
            let (answer, report) = Verifier.verify(raw: raw, passages: passages)
            let refs = self.buildReferences(report: report, passages: passages, notebookId: nb.id)
            let allRefs = await self.completeReferences(refs, answer: answer, notebookId: nb.id, context: q)
            return (answer, AnswerMeta(passages: passages, report: report, provider: r.provider.name, model: r.model, mode: "chat", style: nil,
                                       references: allRefs, citeStyle: refs.0.rawValue, notice: AppStore.withNotes(notice, raw: raw)))
        }, completion: { [unowned self] answer, meta in
            let m = ChatMessage(id: newID(), notebookId: nb.id, chatId: chatId, role: "assistant", content: answer, created: Date(), meta: meta)
            self.saveMessage(m)
            if self.currentChatId == chatId { self.messages.append(m) }
        })
    }

    func write(task: String, words: Int, useStyle: Bool, useMaster: Bool, assignment: String = "", research: Bool = false, findCount: Int = 10,
               notebook: Notebook? = nil, onDone: (@MainActor (ChatMessage?) -> Void)? = nil) {
        guard let nb = notebook ?? currentNotebook, streaming == nil else { onDone?(nil); return }
        let t = task.trimmed
        guard !t.isEmpty else { onDone?(nil); return }
        let gemsNow = activeGems
        touchNotebook(nb.id)
        runJob(notebookId: nb.id, mode: "write", work: { [unowned self] in
            let r = try self.resolve(nb)
            var notice: String? = nil
            var sourceNote = ""
            let focus = t + "\n" + assignment
            await self.identifyMissingReferences(nb)
            var passages = try await self.retrieve(nb.id, query: focus, k: 90, coverage: false, focusText: focus,
                                                   maxChars: r.provider.isLocal ? 40_000 : 150_000)
            if research {
                var lines: [String] = []
                let show: @MainActor (String) -> Void = { line in
                    lines.append(line)
                    self.streaming = StreamState(notebookId: nb.id, mode: "write", text: lines.joined(separator: "\n\n"))
                }
                let g = try await self.gatherOutsideSources(notebook: nb, task: t, assignment: assignment, passages: passages, force: false, show: show)
                if let question = g.question { return (question, nil) }
                notice = g.notice
                sourceNote = g.note
                if g.added {
                    show("Writing the paper from \(self.loadSources(nb.id).filter { $0.enabled }.count) sources...")
                    passages = try await self.retrieve(nb.id, query: focus, k: 90, coverage: false, focusText: focus,
                                                       maxChars: r.provider.isLocal ? 40_000 : 150_000)
                }
            }
            guard !passages.isEmpty else { return (AppStore.noSourcesText, nil) }
            let style = useStyle ? self.styleBlock() : nil
            let system = Prompts.writeSystem(master: useMaster ? self.masterPrompt : nil, style: style, gems: gemsNow, citeStyle: self.citationStyle(for: nb))
            let raw = try await self.streamCollect(r, system: system, messages: [LLMMessage(role: "user", content: Prompts.writeUser(task: t, words: words, passages: passages, assignment: assignment, sourceNote: sourceNote))],
                                                   maxTokens: max(8000, min(32000, words * 12)), notebookId: nb.id, mode: "write")
            let (answer, report) = Verifier.verify(raw: raw, passages: passages)
            var score: StyleScore? = nil
            if useStyle, let am = self.authorMetrics {
                score = Style.score(draft: Style.metrics(Verifier.cleanText(answer)), author: am)
            }
            let refs = self.buildReferences(report: report, passages: passages, notebookId: nb.id)
            let allRefs = await self.completeReferences(refs, answer: answer, notebookId: nb.id, context: t + "\n" + assignment)
            return (answer, AnswerMeta(passages: passages, report: report, provider: r.provider.name, model: r.model, mode: "write", style: score,
                                       references: allRefs, citeStyle: refs.0.rawValue, notice: AppStore.withNotes(notice, raw: raw)))
        }, completion: { [unowned self] answer, meta in
            let m = ChatMessage(id: newID(), notebookId: nb.id, chatId: "", role: "assistant", content: answer, created: Date(), meta: meta)
            self.writeResults[nb.id] = m
            onDone?(m)
        }, failure: { onDone?(nil) })
    }

    // MARK: Notes

    func loadNotes(_ nbId: String) -> [Note] {
        ((try? db.query("SELECT * FROM notes WHERE notebook_id=? ORDER BY created DESC", [.text(nbId)])) ?? []).map { r in
            Note(id: r.str("id"), notebookId: r.str("notebook_id"), title: r.str("title"), content: r.str("content"), created: r.date("created"))
        }
    }

    @discardableResult
    func addNote(title: String, content: String) -> String? {
        guard let nb = currentNotebook else { return nil }
        let id = newID()
        try? db.run("INSERT INTO notes(id,notebook_id,title,content,created) VALUES(?,?,?,?,?)",
                    [.text(id), .text(nb.id), .text(title), .text(content), .double(Date().timeIntervalSince1970)])
        notes = loadNotes(nb.id)
        return id
    }

    func updateNote(_ id: String, title: String, content: String) {
        guard let n = notes.first(where: { $0.id == id }), n.title != title || n.content != content else { return }
        try? db.run("UPDATE notes SET title=?, content=? WHERE id=?", [.text(title), .text(content), .text(id)])
        if let nb = currentNotebook { notes = loadNotes(nb.id) }
    }

    func deleteNote(_ id: String) {
        try? db.run("DELETE FROM notes WHERE id=?", [.text(id)])
        if let nb = currentNotebook { notes = loadNotes(nb.id) }
    }

    func saveAsNote(title: String, message: ChatMessage) {
        var body = Verifier.cleanText(message.content)
        if let meta = message.meta {
            let used = Set(meta.report.labelStatus.keys)
            let names = Set(meta.passages.filter { used.contains($0.label) }.map { $0.sourceTitle + ($0.citeAs.map { " " + $0 } ?? "") })
            if !names.isEmpty { body += "\n\nSources used:\n" + names.sorted().map { "- " + $0 }.joined(separator: "\n") }
        }
        addNote(title: title.trimmed.isEmpty ? "Saved answer" : title.trimmed, content: body)
        statusMessage = "Saved to Notes."
    }

    // MARK: Providers

    func seedProviders() {
        let presets: [(String, String, ProviderKind, String)] = [
            ("claude", "Claude (Anthropic)", .anthropic, "https://api.anthropic.com"),
            ("nvidia", "NVIDIA", .openai, "https://integrate.api.nvidia.com/v1"),
            ("google", "Google AI Studio", .openai, "https://generativelanguage.googleapis.com/v1beta/openai"),
            ("openrouter", "OpenRouter", .openai, "https://openrouter.ai/api/v1"),
            ("ollama", "Ollama (on this Mac)", .openai, "http://127.0.0.1:11434/v1"),
            ("lmstudio", "LM Studio (on this Mac)", .openai, "http://127.0.0.1:1234/v1"),
        ]
        for (i, p) in presets.enumerated() {
            try? db.run("INSERT OR IGNORE INTO providers(id,name,kind,base_url,model,models,sort,builtin) VALUES(?,?,?,?,'','[]',?,1)",
                        [.text(p.0), .text(p.1), .text(p.2.rawValue), .text(p.3), .int(Int64(i))])
        }
    }

    func loadProviders() -> [Provider] {
        ((try? db.query("SELECT * FROM providers ORDER BY sort, name")) ?? []).map { r in
            Provider(id: r.str("id"), name: r.str("name"), kind: ProviderKind(rawValue: r.str("kind")) ?? .openai, baseURL: r.str("base_url"),
                     model: r.str("model"), models: JSON.decode([String].self, r.str("models")) ?? [], sort: r.int("sort"), builtIn: r.bool("builtin"))
        }
    }

    func refreshKeyStatus() {
        var s: [String: Bool] = [:]
        for p in providers { s[p.id] = Keychain.exists(p.id) }
        keyStatus = s
    }

    func saveProvider(_ p: Provider, key: String?) {
        try? db.run("UPDATE providers SET name=?, kind=?, base_url=?, model=?, models=? WHERE id=?",
                    [.text(p.name.trimmed), .text(p.kind.rawValue), .text(p.baseURL.trimmed), .text(p.model.trimmed), .text(JSON.encode(p.models) ?? "[]"), .text(p.id)])
        if let key, !key.trimmed.isEmpty { Keychain.set(key.trimmed, for: p.id) }
        providers = loadProviders()
        refreshKeyStatus()
    }

    func addCustomProvider() -> String {
        let id = "custom-" + String(newID().prefix(8))
        let sort = (providers.map { $0.sort }.max() ?? 0) + 1
        try? db.run("INSERT INTO providers(id,name,kind,base_url,model,models,sort,builtin) VALUES(?,?,?,?,'','[]',?,0)",
                    [.text(id), .text("Custom API"), .text(ProviderKind.openai.rawValue), .text("https://"), .int(Int64(sort))])
        providers = loadProviders()
        refreshKeyStatus()
        return id
    }

    func deleteProvider(_ id: String) {
        guard let p = providers.first(where: { $0.id == id }), !p.builtIn else { return }
        try? db.run("DELETE FROM providers WHERE id=?", [.text(id)])
        try? db.run("UPDATE notebooks SET provider_id=NULL WHERE provider_id=?", [.text(id)])
        Keychain.delete(id)
        if defaultProviderId == id { setDefaultProvider("claude") }
        providers = loadProviders()
        notebooks = loadNotebooks()
        refreshKeyStatus()
    }

    func setDefaultProvider(_ id: String) {
        defaultProviderId = id
        setKV("default_provider", id)
    }

    func fetchModels(_ id: String) async throws -> [String] {
        guard let p = providers.first(where: { $0.id == id }) else { throw AppError("Unknown provider.") }
        let ms = try await LLMClient.listModels(provider: p, key: Keychain.get(p.id))
        var np = p
        np.models = ms
        if np.model.trimmed.isEmpty, id == "claude" {
            np.model = ms.filter { $0.contains("sonnet") }.first ?? ms.first ?? ""
        }
        saveProvider(np, key: nil)
        return ms
    }

    func testProvider(_ id: String) async throws -> String {
        guard let p = providers.first(where: { $0.id == id }) else { throw AppError("Unknown provider.") }
        let key = Keychain.get(p.id)
        if (key ?? "").isEmpty && !p.isLocal { throw AppError("Save an API key first.") }
        if p.model.trimmed.isEmpty { throw AppError("Choose a model first.") }
        return try await LLMClient.complete(provider: p, model: p.model.trimmed, key: key, system: "You are a connection test.",
                                            messages: [LLMMessage(role: "user", content: "Reply with the single word OK.")], maxTokens: 30)
    }

    // MARK: Gems

    func seedGems() {
        let count = (try? db.query("SELECT COUNT(*) AS n FROM gems"))?.first?.int("n") ?? 0
        guard count == 0 else { return }
        let now = Date().timeIntervalSince1970
        for g in StarterGems.all {
            try? db.run("INSERT OR IGNORE INTO gems(id,name,icon,instructions,created) VALUES(?,?,?,?,?)",
                        [.text(g.id), .text(g.name), .text(g.icon), .text(g.instructions), .double(now)])
        }
    }

    func loadGems() -> [Gem] {
        ((try? db.query("SELECT * FROM gems ORDER BY name COLLATE NOCASE")) ?? []).map { r in
            Gem(id: r.str("id"), name: r.str("name"), icon: r.str("icon"), instructions: r.str("instructions"), created: r.date("created"))
        }
    }

    func loadActiveGems(_ nbId: String) -> Set<String> {
        Set(((try? db.query("SELECT gem_id FROM notebook_gems WHERE notebook_id=?", [.text(nbId)])) ?? []).map { $0.str("gem_id") })
    }

    var activeGems: [Gem] { gems.filter { activeGemIds.contains($0.id) } }

    func toggleGem(_ gemId: String) {
        guard let nb = currentNotebook else { return }
        if activeGemIds.contains(gemId) {
            try? db.run("DELETE FROM notebook_gems WHERE notebook_id=? AND gem_id=?", [.text(nb.id), .text(gemId)])
        } else {
            try? db.run("INSERT OR IGNORE INTO notebook_gems(notebook_id,gem_id) VALUES(?,?)", [.text(nb.id), .text(gemId)])
        }
        activeGemIds = loadActiveGems(nb.id)
    }

    func gemUsage(_ gemId: String) -> Int {
        (try? db.query("SELECT COUNT(*) AS n FROM notebook_gems WHERE gem_id=?", [.text(gemId)]))?.first?.int("n") ?? 0
    }

    @discardableResult
    func createGem(name: String, icon: String, instructions: String) -> String {
        let id = "gem-" + String(newID().prefix(8))
        try? db.run("INSERT INTO gems(id,name,icon,instructions,created) VALUES(?,?,?,?,?)",
                    [.text(id), .text(name.trimmed.isEmpty ? "New gem" : name.trimmed), .text(icon), .text(instructions), .double(Date().timeIntervalSince1970)])
        gems = loadGems()
        return id
    }

    func updateGem(_ g: Gem) {
        try? db.run("UPDATE gems SET name=?, icon=?, instructions=? WHERE id=?", [.text(g.name.trimmed), .text(g.icon), .text(g.instructions), .text(g.id)])
        gems = loadGems()
    }

    func deleteGem(_ id: String) {
        try? db.run("DELETE FROM notebook_gems WHERE gem_id=?", [.text(id)])
        try? db.run("DELETE FROM gems WHERE id=?", [.text(id)])
        gems = loadGems()
        activeGemIds.remove(id)
    }

    func importGems() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = ["md", "markdown", "txt"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK else { return }
        var count = 0
        for url in panel.urls {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let g = Gem.parse(markdown: text, fallbackName: url.deletingPathExtension().lastPathComponent)
            guard !g.instructions.isEmpty else { continue }
            createGem(name: g.name, icon: g.icon, instructions: g.instructions)
            count += 1
        }
        statusMessage = "Imported \(count) gem\(count == 1 ? "" : "s")."
    }

    func exportGem(_ g: Gem) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = g.name + ".md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try g.markdown.write(to: url, atomically: true, encoding: .utf8) } catch { errorMessage = error.localizedDescription }
    }

    // MARK: Style

    func loadStyleSamples() -> [StyleSample] {
        ((try? db.query("SELECT * FROM style_samples ORDER BY added")) ?? []).map { r in
            StyleSample(id: r.str("id"), title: r.str("title"), text: r.str("text"), added: r.date("added"))
        }
    }

    func addStyleSample(title: String, text: String) {
        let body = text.trimmed
        guard body.wordCount >= 30 else {
            errorMessage = "That sample is too short. Add at least a few paragraphs you wrote yourself."
            return
        }
        try? db.run("INSERT INTO style_samples(id,title,text,added) VALUES(?,?,?,?)",
                    [.text(newID()), .text(title.trimmed.isEmpty ? "Writing sample" : title.trimmed), .text(body), .double(Date().timeIntervalSince1970)])
        styleSamples = loadStyleSamples()
        recomputeAuthorMetrics()
    }

    func addStyleSampleFiles(_ urls: [URL]) {
        for url in urls {
            Task {
                do {
                    let doc = try await Extractor.extract(fileURL: url)
                    addStyleSample(title: doc.title, text: doc.units.map { $0.text }.joined(separator: "\n\n"))
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    func deleteStyleSample(_ id: String) {
        try? db.run("DELETE FROM style_samples WHERE id=?", [.text(id)])
        styleSamples = loadStyleSamples()
        recomputeAuthorMetrics()
    }

    func recomputeAuthorMetrics() {
        let all = styleSamples.map { $0.text }.joined(separator: "\n\n")
        authorMetrics = all.wordCount >= 150 ? Style.metrics(all) : nil
    }

    func saveStyleGuide(_ s: String) {
        styleGuide = s
        setKV("style_guide", s)
    }

    func buildStyleGuide() {
        guard !styleSamples.isEmpty else {
            errorMessage = "Add at least one writing sample first."
            return
        }
        buildingStyle = true
        Task {
            do {
                let r = try resolve(nil)
                let raw = try await LLMClient.complete(provider: r.provider, model: r.model, key: r.key, system: Prompts.styleAnalystSystem,
                                                       messages: [LLMMessage(role: "user", content: Prompts.styleAnalystUser(samples: styleSamples, metrics: authorMetrics))],
                                                       maxTokens: 2000)
                saveStyleGuide(raw.trimmed)
            } catch {
                errorMessage = error.localizedDescription
            }
            buildingStyle = false
        }
    }

    func styleBlock() -> String? {
        guard !styleSamples.isEmpty else { return nil }
        var s = "AUTHOR'S VOICE\nWrite in the author's own voice as described below. Voice affects rhythm and word choice only; the grounding and citation rules always win.\n"
        if !styleGuide.trimmed.isEmpty { s += "\nStyle guide:\n" + styleGuide.trimmed + "\n" }
        if let m = authorMetrics { s += "\nMeasured features of the author's writing:\n" + Style.describe(m) + "\n" }
        let ex = Style.excerpts(styleSamples, maxWords: 1200)
        if !ex.isEmpty {
            s += "\nExcerpts of the author's own writing (style reference only; do not reuse their content, claims, or numbers):\n<<<\n" + ex + "\n>>>"
        }
        return s
    }

    func saveMasterPrompt(_ s: String) {
        masterPrompt = s
        setKV("master_prompt", s)
        statusMessage = "Master prompt saved."
    }

    // MARK: Export and Google

    func referenceEntries(for message: ChatMessage) -> [String] {
        guard let meta = message.meta else { return [] }
        if let refs = meta.references { return refs }
        return buildReferences(report: meta.report, passages: meta.passages, notebookId: message.notebookId).1
    }

    func referencesHeading(for message: ChatMessage) -> String {
        (CitationStyle(rawValue: message.meta?.citeStyle ?? "") ?? citationStyle(for: currentNotebook)).referencesHeading
    }

    private func fileSafe(_ s: String) -> String {
        let t = s.trimmed.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return t.isEmpty ? "OpenBook draft" : String(t.prefix(80))
    }

    func exportDocx(title: String, message: ChatMessage, titlePage: TitlePage? = nil) {
        exportDocx(title: titlePage.map { $0.title.trimmed.isEmpty ? title : $0.title } ?? title, text: Verifier.cleanText(message.content),
                   references: referenceEntries(for: message), heading: referencesHeading(for: message), titlePage: titlePage)
    }

    func exportDocx(title: String, text: String, references: [String], heading: String = "References", titlePage: TitlePage? = nil) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileSafe(title) + ".docx"
        panel.allowedContentTypes = [UTType(filenameExtension: "docx") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try DocxExporter.docx(title: title, body: text, references: references, heading: heading, titlePage: titlePage).write(to: url)
            statusMessage = "Saved \(url.lastPathComponent)"
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            errorMessage = "Couldn't save the Word file: \(error.localizedDescription)"
        }
    }

    func createGoogleDoc(title: String, message: ChatMessage, titlePage: TitlePage? = nil) {
        createGoogleDoc(title: titlePage.map { $0.title.trimmed.isEmpty ? title : $0.title } ?? title, text: Verifier.cleanText(message.content),
                        references: referenceEntries(for: message), heading: referencesHeading(for: message), titlePage: titlePage)
    }

    func createGoogleDoc(title: String, text: String, references: [String], heading: String = "References", titlePage: TitlePage? = nil) {
        let name = fileSafe(title)
        let data: Data
        do { data = try DocxExporter.docx(title: title, body: text, references: references, heading: heading, titlePage: titlePage) } catch {
            errorMessage = error.localizedDescription
            return
        }
        guard googleEmail != nil else {
            // Free path without signing in: save a Word file and open Google Drive, which converts it into a Google Doc.
            let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            var url = dir.appendingPathComponent(name + ".docx")
            var i = 2
            while FileManager.default.fileExists(atPath: url.path) { url = dir.appendingPathComponent("\(name) \(i).docx"); i += 1 }
            do {
                try data.write(to: url)
                NSWorkspace.shared.activateFileViewerSelecting([url])
                NSWorkspace.shared.open(URL(string: "https://drive.google.com/drive/my-drive")!)
                statusMessage = "Saved to Downloads. Drag it into Google Drive and open it with Google Docs."
            } catch {
                errorMessage = error.localizedDescription
            }
            return
        }
        statusMessage = "Creating your Google Doc..."
        Task {
            do {
                let token = try await googleToken()
                let url = try await GoogleAPI.createDoc(token: token, name: name, docx: data)
                NSWorkspace.shared.open(url)
                statusMessage = "Google Doc created and opened in your browser."
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// A Google sign-in ID built into this copy of the app (added at build time, never stored in the source code).
    var builtInGoogle: (id: String, secret: String)? {
        guard let id = Bundle.main.object(forInfoDictionaryKey: "OBGoogleClientID") as? String, !id.isEmpty,
              let sec = Bundle.main.object(forInfoDictionaryKey: "OBGoogleClientSecret") as? String, !sec.isEmpty else { return nil }
        return (id, sec)
    }

    var hasCustomGoogleClient: Bool { !googleClientId.isEmpty && Keychain.exists("google-client-secret") }

    var googleSignInAvailable: Bool { builtInGoogle != nil || hasCustomGoogleClient }

    func connectGoogle(clientId: String, secret: String) async throws {
        var client: (String, String)
        if !clientId.trimmed.isEmpty && !secret.trimmed.isEmpty {
            client = (clientId.trimmed, secret.trimmed)
            setKV("google_client_id", client.0)
            googleClientId = client.0
            Keychain.set(client.1, for: "google-client-secret")
        } else if hasCustomGoogleClient, let sec = Keychain.get("google-client-secret") {
            client = (googleClientId, sec)
        } else if let b = builtInGoogle {
            client = (b.id, b.secret)
        } else {
            throw AppError("Google sign-in isn't set up in this copy of the app. Add a Google Doc by link instead, or set up sign-in under Advanced.")
        }
        let t = try await GoogleAPI.signIn(clientId: client.0, clientSecret: client.1)
        guard let refresh = t.refresh else {
            throw AppError("Google didn't return a long-term token. Remove OpenBook LLM at myaccount.google.com/permissions, then sign in again.")
        }
        setKV("google_active_client_id", client.0)
        Keychain.set(client.1, for: "google-active-secret")
        Keychain.set(refresh, for: "google-refresh-token")
        googleAccess = (t.access, t.expires)
        let email = (try? await GoogleAPI.email(token: t.access)) ?? "your Google account"
        setKV("google_email", email)
        googleEmail = email
    }

    func disconnectGoogle() {
        if let r = Keychain.get("google-refresh-token") { Task { await GoogleAPI.revoke(r) } }
        Keychain.delete("google-refresh-token")
        googleAccess = nil
        googleEmail = nil
        setKV("google_email", "")
    }

    func googleToken() async throws -> String {
        if let a = googleAccess, a.expires > Date().addingTimeInterval(60) { return a.token }
        let cid = kv("google_active_client_id") ?? googleClientId
        guard let refresh = Keychain.get("google-refresh-token"),
              let secret = Keychain.get("google-active-secret") ?? Keychain.get("google-client-secret"), !cid.isEmpty else {
            throw AppError("Sign in with Google in Settings > Google first.")
        }
        let t = try await GoogleAPI.refresh(clientId: cid, clientSecret: secret, refreshToken: refresh)
        googleAccess = (t.access, t.expires)
        return t.access
    }

    func addGoogleDocLink(_ link: String) {
        guard let nb = currentNotebook else { return }
        guard let id = link.regexGroups("/document/d/([a-zA-Z0-9_-]{20,})").first?[1] else {
            errorMessage = "That doesn't look like a Google Docs link. It should contain /document/d/."
            return
        }
        ingest(notebookId: nb.id, label: "Google Doc", file: nil, origin: "https://docs.google.com/document/d/\(id)/edit") {
            try await GoogleAPI.publicDoc(id: id)
        }
    }

    func googleListDocs(_ search: String) async throws -> [GoogleDocFile] {
        let token = try await googleToken()
        return try await GoogleAPI.listDocs(token: token, search: search)
    }

    func addGoogleDoc(_ d: GoogleDocFile) {
        guard let nb = currentNotebook else { return }
        ingest(notebookId: nb.id, label: d.name, file: nil, origin: "https://docs.google.com/document/d/\(d.id)/edit") { [unowned self] in
            let token = try await self.googleToken()
            let text = try await GoogleAPI.exportText(token: token, id: d.id)
            return ExtractedDoc(title: d.name, kind: "gdoc", units: [ExtractedUnit(page: 0, text: text)])
        }
    }

    // MARK: Library files

    func revealLibrary() {
        NSWorkspace.shared.activateFileViewerSelecting([LibraryPaths.root])
    }

    func exportLibrary() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "OpenBook LLM Data.zip"
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            try db.exec("PRAGMA wal_checkpoint(TRUNCATE)")
            try? FileManager.default.removeItem(at: dest)
            try runProcess("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", LibraryPaths.root.path, dest.path])
            statusMessage = "Data exported to \(dest.lastPathComponent)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importLibrary() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let zip = panel.url else { return }
        let alert = NSAlert()
        alert.messageText = "Replace your current OpenBooks?"
        alert.informativeText = "Your current data is moved to a backup folder, and the imported data opens instead. API keys are never exported; re-enter them in Settings > Models."
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let fm = FileManager.default
        do {
            let root = LibraryPaths.root
            let tmp = fm.temporaryDirectory.appendingPathComponent("sn-import-" + newID())
            try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
            try runProcess("/usr/bin/ditto", ["-x", "-k", zip.path, tmp.path])
            let all = (fm.enumerator(at: tmp, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
            guard let found = all.first(where: { $0.lastPathComponent == "library.sqlite" }) else {
                throw AppError("That file doesn't contain OpenBook LLM data.")
            }
            cancelStreaming()
            db = nil
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let backup = root.deletingLastPathComponent().appendingPathComponent("OpenBook LLM backup " + stamp)
            try fm.moveItem(at: root, to: backup)
            try fm.moveItem(at: found.deletingLastPathComponent(), to: root)
            SearchIndex.shared.invalidateAll()
            try openLibrary()
            statusMessage = "Data imported. Your previous data was kept as \"\(backup.lastPathComponent)\"."
        } catch {
            errorMessage = error.localizedDescription
            if db == nil { try? openLibrary() }
        }
    }
}
