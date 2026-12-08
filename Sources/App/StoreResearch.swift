import Foundation
import SwiftUI

struct ResearchSummary {
    var notice: String
    var writerNote: String
}

extension AppStore {
    var openAlexKey: String? { Keychain.get("openalex-key") }

    /// "Find more sources online" setting, shared by Chat and Write (on unless switched off).
    nonisolated static var researchOn: Bool { UserDefaults.standard.object(forKey: "research.on") as? Bool ?? true }
    nonisolated static var researchCount: Int { max(2, min(20, (UserDefaults.standard.object(forKey: "research.count") as? Int) ?? 6)) }


    // MARK: Storage

    nonisolated static func removeAbstractCopies(doi: String, notebookId: String, keep: String, database: Database) throws {
        let d = Discover.normDOI(doi)
        guard !d.isEmpty else { return }
        let rows = try database.query("SELECT id FROM sources WHERE notebook_id=? AND kind='abstract' AND lower(doi)=? AND id<>?",
                                      [.text(notebookId), .text(d), .text(keep)])
        for r in rows {
            try database.run("DELETE FROM chunks WHERE source_id=?", [.text(r.str("id"))])
            try database.run("DELETE FROM sources WHERE id=?", [.text(r.str("id"))])
        }
    }

    /// Saves text that was actually downloaded (full text or a published abstract) as a source, with its verified reference.
    nonisolated static func storeDocument(_ doc: ExtractedDoc, notebookId: String, origin: String, ref: RefMeta?, pdfData: Data?, database: Database) throws {
        let drafts = Chunker.chunk(doc.units)
        guard !drafts.isEmpty else { throw AppError("No readable text in \(doc.title).") }
        let sid = newID()
        var storedOrigin = origin
        if let pdfData {
            let name = sid + ".pdf"
            if (try? pdfData.write(to: LibraryPaths.files.appendingPathComponent(name))) != nil { storedOrigin = "file:" + name }
        }
        let embs = drafts.map { Embedder.shared.vector($0.text)?.data }
        let title = (ref?.title.trimmed.isEmpty == false) ? ref!.title.trimmed : doc.title
        let refJSON = ref.flatMap { JSON.encode($0) } ?? ""
        let doi = Discover.normDOI(ref?.doi ?? "")
        let now = Date().timeIntervalSince1970
        try database.transaction {
            try database.run("INSERT INTO sources(id,notebook_id,title,kind,origin,added,words,enabled,ref,doi) VALUES(?,?,?,?,?,?,?,1,?,?)",
                             [.text(sid), .text(notebookId), .text(title), .text(doc.kind), .text(storedOrigin), .double(now), .int(Int64(doc.words)), .text(refJSON), .text(doi)])
            for (i, d) in drafts.enumerated() {
                try database.run("INSERT INTO chunks(source_id,notebook_id,ord,page,text,emb) VALUES(?,?,?,?,?,?)",
                                 [.text(sid), .text(notebookId), .int(Int64(i)), .int(Int64(d.page)), .text(d.text), embs[i].map { .blob($0) } ?? .null])
            }
            if doc.kind != "abstract" && !doi.isEmpty {
                try removeAbstractCopies(doi: doi, notebookId: notebookId, keep: sid, database: database)
            }
        }
        SearchIndex.shared.invalidate(notebookId)
    }

    // MARK: Finding works

    func suggestQueries(notebook nb: Notebook?, task: String, assignment: String) async -> [String] {
        var qs: [String] = []
        if let r = try? resolve(nb) {
            let user = """
            List 6 search queries for scholarly databases (OpenAlex, PubMed) that would find peer-reviewed sources to support this writing task. Each query is 3 to 7 words naming key concepts only. Cover the main topic, the theories, frameworks, or competency models involved, the methods, and the policy or practice context. If the task names a specific program or study, include one query for it.
            Output only the queries, one per line, with no numbering, quotes, or commentary.

            WRITING TASK
            \(task.prefix(3000))

            ASSIGNMENT INSTRUCTIONS
            \(assignment.prefix(6000))
            """
            if let raw = try? await LLMClient.complete(provider: r.provider, model: r.model, key: r.key,
                                                       system: "You are a research librarian. You output database search queries only.",
                                                       messages: [LLMMessage(role: "user", content: user)], maxTokens: 500) {
                qs = Discover.parseQueries(Verifier.answerPart(raw))
            }
        }
        let local = Discover.localQueries(task: task, assignment: qs.count >= 4 ? "" : assignment)
        for q in local.prefix(qs.count >= 4 ? 1 : 6) where !qs.contains(where: { $0.lowercased() == q.lowercased() }) { qs.append(q) }
        return Array(qs.prefix(8))
    }

    func existingIdentity(_ nbId: String) -> (Set<String>, Set<String>) {
        var keys = Set<String>()
        var titles = Set<String>()
        for s in loadSources(nbId) {
            let d = Discover.normDOI(s.meta.doi.isEmpty ? s.doi : s.meta.doi)
            if !d.isEmpty { keys.insert(d) }
            titles.insert(Verifier.norm(s.meta.title.isEmpty ? s.title : s.meta.title))
        }
        return (keys, titles)
    }

    func discoverWorks(notebookId: String, task: String, assignment: String, queries: [String]) async -> (works: [FoundWork], missing: [String], named: [FoundWork]) {
        let apiKey = openAlexKey
        let (keys, titles) = existingIdentity(notebookId)
        let known = loadSources(notebookId).map { $0.meta }
        let text = task + "\n" + assignment
        var named: [FoundWork] = []
        var missing: [String] = []
        let skip: Set<String> = ["Association", "Manual", "Publication", "Edition", "Week", "Paper", "Due"]
        let cites = Verifier.citedWorks(text).filter { $0.surname.count > 2 && $0.surname != $0.surname.uppercased() && !skip.contains($0.surname) }.prefix(6)
        for c in cites {
            let have = known.contains { m in
                m.authors.contains { $0.family.lowercased() == c.surname.lowercased() } && abs((Int(m.year) ?? 0) - (Int(c.year) ?? 0)) <= 1
            }
            if have { continue }
            if let w = await Discover.findNamed(surname: c.surname, year: c.year, context: text, apiKey: apiKey) {
                named.append(w)
            } else {
                missing.append("\(c.surname) (\(c.year))")
            }
        }
        let lists = await Discover.searchAll(queries, rows: 12, apiKey: apiKey)
        let rankText = task + "\n" + String(assignment.prefix(3000))
        let all = lists + [named]
        let ranked = await Task.detached { Discover.rank(all, task: rankText, excludeKeys: keys, excludeTitles: titles) }.value
        return (ranked, missing, named)
    }

    /// Reads found works (open-access full text, otherwise the published abstract) and adds them as sources.
    func addFoundWorks(_ works: [FoundWork], notebookId: String, limit: Int, show: (@MainActor (String) -> Void)? = nil) async -> (full: [FoundWork], abstracts: [FoundWork], failed: [FoundWork]) {
        var full: [FoundWork] = []
        var abstracts: [FoundWork] = []
        var failed: [FoundWork] = []
        let database = db!
        let apiKey = openAlexKey
        var queue = ArraySlice(works)
        while full.count + abstracts.count < limit && !queue.isEmpty && !Task.isCancelled {
            let batch = Array(queue.prefix(3))
            queue = queue.dropFirst(batch.count)
            let jobs = batch.map { IngestJob(id: newID(), notebookId: notebookId, title: $0.ref.title, status: "Reading online...") }
            ingestJobs.append(contentsOf: jobs)
            let results: [(Int, Bool?, RefMeta)] = await withTaskGroup(of: (Int, Bool?, RefMeta).self) { g in
                for (i, w) in batch.enumerated() {
                    g.addTask {
                        var ref = w.ref
                        if !w.ref.doi.isEmpty, var cr = await RefFinder.crossref(doi: w.ref.doi), !cr.title.isEmpty {
                            if cr.authors.isEmpty || Discover.looksInstitutional(cr.authors) {
                                if !w.ref.authors.isEmpty && !Discover.looksInstitutional(w.ref.authors) {
                                    cr.authors = w.ref.authors
                                } else if let a = await Discover.authorsFor(doi: cr.doi, title: cr.title, apiKey: apiKey) {
                                    cr.authors = a
                                } else if Discover.looksInstitutional(cr.authors) {
                                    cr.authors = []
                                }
                            }
                            ref = cr
                        }
                        guard let f = await Discover.read(w) else { return (i, nil, ref) }
                        do {
                            try AppStore.storeDocument(f.doc, notebookId: notebookId, origin: f.origin, ref: ref, pdfData: f.pdfData, database: database)
                            return (i, f.fullText, ref)
                        } catch {
                            return (i, nil, ref)
                        }
                    }
                }
                var out: [(Int, Bool?, RefMeta)] = []
                for await r in g { out.append(r) }
                return out
            }
            let ids = Set(jobs.map { $0.id })
            ingestJobs.removeAll { ids.contains($0.id) }
            for (i, ok, finalRef) in results.sorted(by: { $0.0 < $1.0 }) {
                var w = batch[i]
                w.ref = finalRef
                let label = "\(w.ref.title) \u{2014} \(w.byline)"
                switch ok {
                case .some(true): full.append(w); show?("\u{2713} Full text: " + label)
                case .some(false): abstracts.append(w); show?("\u{2713} Abstract only: " + label)
                case .none: failed.append(w); show?("\u{2717} Couldn't read: " + label)
                }
            }
            refreshSources()
        }
        touchNotebook(notebookId)
        refreshSources()
        return (full, abstracts, failed)
    }

    /// Finds, reads, and adds sources for a writing task, then reports what was found and what still needs the full text.
    func research(notebook nb: Notebook, task: String, assignment: String, count: Int, show: @escaping @MainActor (String) -> Void) async throws -> ResearchSummary {
        findingSources.insert(nb.id)
        defer { findingSources.remove(nb.id) }
        show("Planning searches for this assignment...")
        let qs = await suggestQueries(notebook: nb, task: task, assignment: assignment)
        try Task.checkCancellation()
        show("Searching OpenAlex and Europe PMC for: " + qs.joined(separator: "; "))
        let found = await discoverWorks(notebookId: nb.id, task: task, assignment: assignment, queries: qs)
        try Task.checkCancellation()
        for w in found.named { show("Found the assigned work: \(w.ref.title) \u{2014} \(w.byline)") }
        if found.works.isEmpty { show("No new sources were found online. Writing from the sources already in this OpenBook.") }
        else { show("\(found.works.count) candidate works found. Choosing the most relevant \(count)...") }
        let chosen = await screen(found.works, notebook: nb, task: task, assignment: assignment, count: count)
        try Task.checkCancellation()
        let res = await addFoundWorks(chosen, notebookId: nb.id, limit: count, show: show)
        try Task.checkCancellation()

        var lines: [String] = []
        let total = res.full.count + res.abstracts.count
        lines.append("Found online for this paper: \(total) source\(total == 1 ? "" : "s") (\(res.full.count) read in full, \(res.abstracts.count) abstract only). They are now in Sources.")
        if !res.abstracts.isEmpty {
            lines.append("Abstract only, so the draft cites them only for what their abstracts say. For more depth, download the PDF through your library and add it to Sources; it replaces the abstract automatically:")
            for w in res.abstracts { lines.append("- \(w.byline): \(w.ref.title). \(w.link)") }
        }
        if !found.missing.isEmpty { lines.append("Not found online: " + found.missing.joined(separator: ", ") + ". Add these yourself if the assignment needs them.") }
        var note = ""
        let foundAll = res.full + res.abstracts
        if foundAll.count >= 2 {
            note += "WORKS FOUND FOR THIS PAPER\nThese published works were found and added for this task: " + foundAll.map { "\($0.ref.title) (\($0.byline))" }.joined(separator: "; ")
                + ". Cite each of them at least once where its passages are relevant, alongside the assigned work, so the paper rests on several sources.\n\n"
        }
        let requiredAbstract = res.abstracts.filter { $0.required }
        if !requiredAbstract.isEmpty {
            note += "NOTE ON THE ASSIGNED WORK\nOnly the published abstract is available for: " + requiredAbstract.map { "\($0.byline) \($0.ref.title)" }.joined(separator: "; ")
                + ". Report only what that abstract and the other passages state about it, and mark each detail the assignment asks for that they do not give as [GAP: ...]."
        }
        return ResearchSummary(notice: lines.joined(separator: "\n"), writerNote: note)
    }

    /// Has the model pick the candidates that best support the task (titles and abstracts only), so off-topic search hits are dropped.
    /// Works named in the assignment always stay first. Falls back to the search ranking if the model is unavailable.
    func screen(_ works: [FoundWork], notebook nb: Notebook, task: String, assignment: String, count: Int) async -> [FoundWork] {
        let required = works.filter { $0.required }
        let pool = Array(works.filter { !$0.required }.prefix(24))
        let want = max(0, count - required.count)
        guard want > 0, !pool.isEmpty, let r = try? resolve(nb) else { return required + Array(pool.prefix(max(want * 2, 2))) }
        var list = ""
        for (i, w) in pool.enumerated() {
            let abs = w.abstract.split(separator: " ").prefix(70).joined(separator: " ")
            list += "\(i + 1). \(w.ref.title) | \(w.byline) | \(w.fullTextLikely ? "full text" : "abstract only")\n   \(abs)\n"
        }
        let user = """
        A graduate student is writing the paper described below. From the numbered candidate works, choose the \(want) that would give the strongest, most directly relevant scholarly support. Prefer works on the same topic, population, setting, and methods as the task; avoid works that only share a keyword. If fewer than \(want) are truly relevant, choose fewer.
        Reply with the chosen numbers only, best first, separated by commas.

        WRITING TASK
        \(task.prefix(2500))

        ASSIGNMENT (excerpt)
        \(assignment.prefix(3500))

        CANDIDATE WORKS
        \(list)
        """
        guard let raw = try? await LLMClient.complete(provider: r.provider, model: r.model, key: r.key, system: "You are a research librarian screening search results for relevance. Output only numbers.",
                                                     messages: [LLMMessage(role: "user", content: user)], maxTokens: 300) else {
            return required + Array(pool.prefix(want * 2))
        }
        var picked: [FoundWork] = []
        for g in Verifier.answerPart(raw).regexGroups("\\b(\\d{1,2})\\b") {
            if let n = Int(g[1]), n >= 1, n <= pool.count, !picked.contains(where: { $0.id == pool[n - 1].id }) { picked.append(pool[n - 1]) }
        }
        if picked.isEmpty { return required + Array(pool.prefix(want * 2)) }
        return required + picked
    }

    // MARK: Find sources sheet

    func searchWorks(notebookId: String, query: String, assignment: String = "", useModel: Bool = false) async -> [FoundWork] {
        let nb = notebooks.first { $0.id == notebookId }
        let qs = useModel ? await suggestQueries(notebook: nb, task: query, assignment: assignment) : [query]
        return await discoverWorks(notebookId: notebookId, task: query, assignment: assignment, queries: qs).works
    }

    func addFoundWorksInBackground(_ works: [FoundWork], notebookId: String) {
        findingSources.insert(notebookId)
        Task {
            let r = await addFoundWorks(works, notebookId: notebookId, limit: works.count)
            findingSources.remove(notebookId)
            var msg = "Added \(r.full.count + r.abstracts.count) source\(r.full.count + r.abstracts.count == 1 ? "" : "s"): \(r.full.count) full text, \(r.abstracts.count) abstract only"
            msg += r.failed.isEmpty ? "." : "; \(r.failed.count) couldn't be read."
            statusMessage = msg
        }
    }

    // MARK: Title page

    func titlePage(for nbId: String) -> TitlePage {
        var tp = JSON.decode(TitlePage.self, kv("titlepage:" + nbId)) ?? TitlePage()
        if tp.author.isEmpty { tp.author = kv("titlepage:author") ?? "" }
        if tp.affiliation.isEmpty { tp.affiliation = kv("titlepage:affiliation") ?? "" }
        return tp
    }

    func saveTitlePage(_ tp: TitlePage, for nbId: String) {
        setKV("titlepage:" + nbId, JSON.encode(tp) ?? "")
        if !tp.author.trimmed.isEmpty { setKV("titlepage:author", tp.author.trimmed) }
        if !tp.affiliation.trimmed.isEmpty { setKV("titlepage:affiliation", tp.affiliation.trimmed) }
        objectWillChange.send()
    }

    func titlePageEnabled(_ nbId: String) -> Bool { kv("titlepage-on:" + nbId) == "1" }

    func setTitlePageEnabled(_ nbId: String, _ on: Bool) {
        setKV("titlepage-on:" + nbId, on ? "1" : "0")
        objectWillChange.send()
    }

    /// The title page to export with a draft from this OpenBook, if switched on.
    func exportTitlePage(_ nbId: String) -> TitlePage? { titlePageEnabled(nbId) ? titlePage(for: nbId) : nil }
}

/// Command-line test run of the full research-and-write pipeline:
/// OPENBOOK_LIBRARY_DIR=<copy of a library> OpenBookLLM --write-test <config.json>
enum Headless {
    struct Config: Codable {
        var notebookId: String
        var task: String
        var assignment: String
        var words: Int
        var count: Int
        var research: Bool
        var useMaster: Bool?
        var outDir: String
        var titlePage: TitlePage?
    }

    @MainActor static func startIfRequested(_ store: AppStore) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--write-test"), i + 1 < args.count else { return }
        let path = args[i + 1]
        Task { @MainActor in
            await run(store, path)
            exit(0)
        }
    }

    @MainActor static func run(_ store: AppStore, _ path: String) async {
        guard let data = FileManager.default.contents(atPath: path), let cfg = try? JSONDecoder().decode(Config.self, from: data) else {
            FileHandle.standardError.write(Data("bad config\n".utf8)); return
        }
        let out = URL(fileURLWithPath: cfg.outDir)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let logURL = out.appendingPathComponent("log.txt")
        var log = ""
        func note(_ s: String) {
            log += s + "\n"
            try? log.write(to: logURL, atomically: true, encoding: .utf8)
        }
        guard let nb = store.notebooks.first(where: { $0.id == cfg.notebookId }) else { note("notebook not found"); return }
        store.selection = .notebook(nb.id)
        note("start \(Date())")
        var lastStream = ""
        let watcher = Task { @MainActor in
            while !Task.isCancelled {
                if let s = store.streaming?.text, s != lastStream, !s.contains("<answer>") {
                    let new = s.hasPrefix(lastStream) ? String(s.dropFirst(lastStream.count)) : s
                    if new.count < 2000 { note(new.trimmed) }
                    lastStream = s
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        let msg: ChatMessage? = await withCheckedContinuation { cont in
            store.write(task: cfg.task, words: cfg.words, useStyle: false, useMaster: cfg.useMaster ?? true, assignment: cfg.assignment,
                        research: cfg.research, findCount: cfg.count, notebook: nb) { m in cont.resume(returning: m) }
        }
        watcher.cancel()
        guard let m = msg else { note("FAILED: " + (store.errorMessage ?? "unknown")); return }
        let refs = store.referenceEntries(for: m)
        var md = Verifier.cleanText(m.content) + "\n\nReferences\n\n" + refs.joined(separator: "\n\n")
        if let n = m.meta?.notice { md += "\n\n---\n" + n }
        try? md.write(to: out.appendingPathComponent("draft.md"), atomically: true, encoding: .utf8)
        try? m.content.write(to: out.appendingPathComponent("draft-with-markers.md"), atomically: true, encoding: .utf8)
        let title = cfg.titlePage?.title ?? "Draft"
        if let d = try? DocxExporter.docx(title: title, body: Verifier.cleanText(m.content), references: refs, heading: "References", titlePage: cfg.titlePage) {
            try? d.write(to: out.appendingPathComponent("paper.docx"))
        }
        if let meta = m.meta {
            let rep = meta.report
            var s = "quotes verified \(rep.verified)/\(rep.total), close \(rep.close), failed \(rep.failed), flagged \(rep.flagged.count), gaps \(rep.gapCount), supported sentences \(rep.supported)\n"
            s += "words \(Verifier.cleanText(m.content).replacingRegex("^#.*$", with: "", options: [.anchorsMatchLines]).wordCount)\n"
            s += "passages \(meta.passages.count) from \(Set(meta.passages.map { $0.sourceTitle }).count) sources; cited sources \(Set(meta.passages.filter { rep.labelStatus[$0.label] != nil }.map { $0.sourceTitle }).count)\n"
            s += "model \(meta.provider) \(meta.model)\n\nFLAGGED\n" + rep.flagged.map { "- \($0.text)\n  -> \($0.issue)" }.joined(separator: "\n")
            s += "\n\nFAILED QUOTES\n" + rep.checks.filter { $0.status.rank <= 1 }.map { "- [\($0.label)] \($0.status.rawValue): \($0.quote)" }.joined(separator: "\n")
            try? s.write(to: out.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        }
        note("done \(Date())")
    }
}
