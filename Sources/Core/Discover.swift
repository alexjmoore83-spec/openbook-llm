import Foundation
import PDFKit

/// A published work found online, with what OpenBook can legally read of it.
struct FoundWork: Identifiable, Hashable {
    var key: String
    var ref: RefMeta
    var abstract: String = ""
    var cited: Int = 0
    var pdfURLs: [String] = []
    var pmcid: String = ""
    var landing: String = ""
    var score: Double = 0
    var required: Bool = false
    var via: String = ""

    var id: String { key }
    var fullTextLikely: Bool { !pmcid.isEmpty || !pdfURLs.isEmpty }
    var link: String { ref.doi.isEmpty ? landing : CiteFormatter.doiURL(ref.doi) }
    var readable: Bool { fullTextLikely || abstract.wordCount >= 40 }

    var byline: String {
        let fam = ref.authors.map { $0.family }
        let who: String
        switch fam.count {
        case 0: who = ""
        case 1: who = fam[0]
        case 2: who = fam[0] + " & " + fam[1]
        default: who = fam[0] + " et al."
        }
        return [who, ref.year.isEmpty ? "" : "(\(ref.year))", ref.container].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// What was actually retrieved for a found work.
struct FetchedWork {
    var doc: ExtractedDoc
    var fullText: Bool
    var pdfData: Data?
    var origin: String
}

/// Finds real scholarly works with free indexes (OpenAlex, Europe PMC, Crossref) and reads open-access full text.
/// Nothing is generated: every record comes from an index, and only text that was downloaded is ever used.
enum Discover {
    static let agent = "OpenBookLLM/1.3 (https://github.com/alexjmoore83-spec/openbook-llm)"
    static let browserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    // MARK: Networking

    static func getData(_ url: URL, timeout: TimeInterval = 25, browser: Bool = false) async -> Data? {
        var req = URLRequest(url: url)
        req.setValue(browser ? browserAgent : agent, forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = timeout
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return d
    }

    /// Parses JSON leniently: some indexes put raw control characters inside strings.
    static func parseJSON(_ data: Data) -> [String: Any]? {
        if let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { return o }
        let cleaned = Data(data.map { $0 < 0x20 ? 0x20 : $0 })
        return (try? JSONSerialization.jsonObject(with: cleaned)) as? [String: Any]
    }

    static func getJSON(_ url: URL) async -> [String: Any]? {
        guard let d = await getData(url) else { return nil }
        return parseJSON(d)
    }

    // MARK: Identity helpers

    static func normDOI(_ s: String) -> String {
        var d = s.trimmed
        for p in ["https://doi.org/", "http://doi.org/", "https://dx.doi.org/", "http://dx.doi.org/", "doi:"] where d.lowercased().hasPrefix(p) {
            d = String(d.dropFirst(p.count))
        }
        return d.trimmed.lowercased()
    }

    static func key(doi: String, title: String) -> String {
        let d = normDOI(doi)
        return d.isEmpty ? "t:" + Verifier.norm(title) : d
    }

    static func pmc(_ raw: String) -> String {
        guard let g = raw.regexGroups("(?:PMC)?(\\d{4,})\\D*$", options: [.caseInsensitive]).first else { return "" }
        return "PMC" + g[1]
    }

    /// Author lists that are really an institution or a garbled record (for example "Libraries, T. U. O. N. C.").
    static func looksInstitutional(_ people: [RefPerson]) -> Bool {
        guard !people.isEmpty else { return false }
        let bad = ["librar", "universit", "institute", "department", "network", "association", "committee", "council", "center", "centre", "group", "consortium"]
        return people.contains { p in
            let f = p.family.lowercased()
            let initials = p.given.filter { $0 == "." }.count
            return bad.contains { f.contains($0) } || initials >= 5
        }
    }

    /// Real author names for a work whose publisher record lists none or an institution: Europe PMC by DOI, then by title, then OpenAlex.
    static func authorsFor(doi: String, title: String, apiKey: String?) async -> [RefPerson]? {
        let d = normDOI(doi)
        var tries: [() async -> [FoundWork]] = []
        if !d.isEmpty {
            tries.append { await europePMC("DOI:\"\(d)\"", rows: 1, raw: true) }
            tries.append { await europePMC("DOI:\"\(d.uppercased())\"", rows: 1, raw: true) }
        }
        if !title.isEmpty { tries.append { await europePMC("TITLE:\"\(title.replacingOccurrences(of: "\"", with: ""))\"", rows: 3, raw: true) } }
        if !d.isEmpty { tries.append { await openAlex("", rows: 1, apiKey: apiKey, filter: "doi:" + d) } }
        for t in tries {
            for w in await t() {
                let sameWork = (!d.isEmpty && normDOI(w.ref.doi) == d) || RefFinder.titleCoverage(title, in: w.ref.title) >= 0.9
                if sameWork, !w.ref.authors.isEmpty, !looksInstitutional(w.ref.authors) { return w.ref.authors }
            }
        }
        return nil
    }

    static func isJunkTitle(_ t: String) -> Bool {
        let l = t.lowercased().trimmed
        if l.count < 8 { return true }
        for p in ["erratum", "correction", "corrigendum", "retraction", "retracted", "editorial board", "front matter", "back matter", "issue information", "table of contents", "index", "reviewer acknowledgement", "list of reviewers"] where l.hasPrefix(p) {
            return true
        }
        return false
    }

    static func cleanTitle(_ s: String) -> String {
        var t = RefFinder.stripTags(s)
        while let l = t.last, l == "." { t.removeLast() }
        return t.trimmed
    }

    static func decodeXML(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&nbsp;", with: " ")
        for g in t.regexGroups("&#(x?)([0-9a-fA-F]+);") {
            let v = g[1].isEmpty ? UInt32(g[2], radix: 10) : UInt32(g[2], radix: 16)
            if let v, let u = Unicode.Scalar(v) { t = t.replacingOccurrences(of: g[0], with: String(Character(u))) }
        }
        return t.replacingOccurrences(of: "&amp;", with: "&")
    }

    /// OpenAlex stores abstracts as an inverted index (word -> positions).
    static func abstract(fromInverted inv: [String: Any]) -> String {
        var pos: [(Int, String)] = []
        for (w, v) in inv {
            for p in (v as? [Any]) ?? [] {
                if let i = p as? Int { pos.append((i, w)) } else if let n = p as? NSNumber { pos.append((n.intValue, w)) }
            }
        }
        return pos.sorted { $0.0 < $1.0 }.map { $0.1 }.joined(separator: " ")
    }

    // MARK: Parsers

    static func parseOpenAlex(_ w: [String: Any]) -> FoundWork? {
        let title = cleanTitle((w["display_name"] as? String) ?? (w["title"] as? String) ?? "")
        guard !isJunkTitle(title) else { return nil }
        var r = RefMeta()
        switch (w["type"] as? String) ?? "article" {
        case "book": r.type = "book"
        case "book-chapter": r.type = "chapter"
        case "report", "dissertation": r.type = "report"
        default: r.type = "article"
        }
        r.title = title
        r.doi = normDOI((w["doi"] as? String) ?? "")
        if let y = w["publication_year"] as? Int { r.year = String(y) }
        r.authors = ((w["authorships"] as? [[String: Any]]) ?? []).compactMap { a in
            let n = ((a["author"] as? [String: Any])?["display_name"] as? String) ?? (a["raw_author_name"] as? String) ?? ""
            return n.trimmed.isEmpty ? nil : RefFinder.splitName(n.trimmed)
        }
        let prim = w["primary_location"] as? [String: Any]
        let src = prim?["source"] as? [String: Any]
        if r.type == "chapter" || r.type == "article" { r.container = (src?["display_name"] as? String) ?? "" }
        if let b = w["biblio"] as? [String: Any] {
            r.volume = (b["volume"] as? String) ?? ""
            r.issue = (b["issue"] as? String) ?? ""
            let fp = (b["first_page"] as? String) ?? ""
            let lp = (b["last_page"] as? String) ?? ""
            r.pages = fp.isEmpty ? "" : ((lp.isEmpty || lp == fp) ? fp : fp + "-" + lp)
        }
        r.verifiedBy = "OpenAlex"
        var f = FoundWork(key: key(doi: r.doi, title: title), ref: r)
        if let inv = w["abstract_inverted_index"] as? [String: Any] { f.abstract = abstract(fromInverted: inv) }
        f.cited = (w["cited_by_count"] as? Int) ?? 0
        if let ids = w["ids"] as? [String: Any], let p = ids["pmcid"] as? String { f.pmcid = pmc(p) }
        var pdfs: [String] = []
        let locs = [w["best_oa_location"] as? [String: Any]].compactMap { $0 } + ((w["locations"] as? [[String: Any]]) ?? [])
        for l in locs where (l["is_oa"] as? Bool) == true {
            if let p = l["pdf_url"] as? String, !p.isEmpty, !pdfs.contains(p) { pdfs.append(p) }
            if f.pmcid.isEmpty, let lp = l["landing_page_url"] as? String, lp.lowercased().contains("/pmc") { f.pmcid = pmc(lp.replacingOccurrences(of: "/", with: " ").trimmed) }
        }
        f.pdfURLs = pdfs
        f.landing = (prim?["landing_page_url"] as? String) ?? ""
        f.via = "OpenAlex"
        return f
    }

    static func parseEuropePMC(_ x: [String: Any]) -> FoundWork? {
        let title = cleanTitle((x["title"] as? String) ?? "")
        guard !isJunkTitle(title) else { return nil }
        var r = RefMeta()
        r.type = "article"
        r.title = title
        r.doi = normDOI((x["doi"] as? String) ?? "")
        r.year = (x["pubYear"] as? String) ?? ""
        let al = ((x["authorList"] as? [String: Any])?["author"] as? [[String: Any]]) ?? []
        r.authors = al.compactMap { a in
            if let l = a["lastName"] as? String, !l.isEmpty { return RefPerson(family: l, given: (a["firstName"] as? String) ?? "") }
            if let c = a["collectiveName"] as? String, !c.isEmpty { return RefPerson(family: c) }
            return nil
        }
        if let ji = x["journalInfo"] as? [String: Any] {
            r.container = ((ji["journal"] as? [String: Any])?["title"] as? String) ?? ""
            r.volume = (ji["volume"] as? String) ?? ""
            r.issue = (ji["issue"] as? String) ?? ""
        }
        r.pages = (x["pageInfo"] as? String) ?? ""
        r.verifiedBy = "Europe PMC"
        var f = FoundWork(key: key(doi: r.doi, title: title), ref: r)
        f.abstract = decodeXML(RefFinder.stripTags((x["abstractText"] as? String) ?? ""))
        f.cited = (x["citedByCount"] as? Int) ?? 0
        if (x["isOpenAccess"] as? String) == "Y", let p = x["pmcid"] as? String { f.pmcid = p }
        let urls = ((x["fullTextUrlList"] as? [String: Any])?["fullTextUrl"] as? [[String: Any]]) ?? []
        for u in urls {
            let avail = ((u["availability"] as? String) ?? "").lowercased()
            if (u["documentStyle"] as? String) == "pdf", avail.contains("open") || avail == "free", let s = u["url"] as? String { f.pdfURLs.append(s) }
        }
        if let pm = x["pmid"] as? String { f.landing = "https://pubmed.ncbi.nlm.nih.gov/\(pm)/" }
        f.via = "Europe PMC"
        return f
    }

    static func parseCrossrefWork(_ m: [String: Any]) -> FoundWork? {
        let r = RefFinder.parseCrossref(m)
        guard !isJunkTitle(r.title) else { return nil }
        var f = FoundWork(key: key(doi: r.doi, title: r.title), ref: r)
        var a = decodeXML(RefFinder.stripTags((m["abstract"] as? String) ?? ""))
        if a.lowercased().hasPrefix("abstract") { a = String(a.dropFirst(8)).trimmed }
        f.abstract = a
        f.cited = (m["is-referenced-by-count"] as? Int) ?? 0
        f.landing = (m["URL"] as? String) ?? ""
        f.via = "Crossref"
        return f
    }

    static func merge(_ a: FoundWork, _ b: FoundWork) -> FoundWork {
        var x = a
        if b.abstract.count > x.abstract.count { x.abstract = b.abstract }
        if x.pmcid.isEmpty { x.pmcid = b.pmcid }
        for p in b.pdfURLs where !x.pdfURLs.contains(p) { x.pdfURLs.append(p) }
        x.cited = max(x.cited, b.cited)
        x.required = x.required || b.required
        if x.landing.isEmpty { x.landing = b.landing }
        if x.ref.doi.isEmpty { x.ref.doi = b.ref.doi }
        if x.ref.container.isEmpty { x.ref.container = b.ref.container }
        if x.ref.volume.isEmpty { x.ref.volume = b.ref.volume; x.ref.issue = b.ref.issue }
        if x.ref.pages.isEmpty { x.ref.pages = b.ref.pages }
        // Europe PMC lists authors as structured family and given names; prefer them.
        if x.ref.authors.isEmpty || (b.via == "Europe PMC" && !b.ref.authors.isEmpty) { x.ref.authors = b.ref.authors }
        return x
    }

    // MARK: Search

    static func openAlex(_ q: String, rows: Int, apiKey: String?, filter: String? = nil) async -> [FoundWork] {
        var c = URLComponents(string: "https://api.openalex.org/works")!
        var items = [URLQueryItem(name: "per_page", value: "\(rows)"),
                     URLQueryItem(name: "select", value: "id,doi,display_name,publication_year,authorships,primary_location,best_oa_location,locations,abstract_inverted_index,cited_by_count,biblio,type,ids")]
        if let filter {
            items.append(URLQueryItem(name: "filter", value: filter))
        } else {
            items.append(URLQueryItem(name: "search", value: String(q.prefix(250))))
            items.append(URLQueryItem(name: "filter", value: "has_abstract:true,is_retracted:false,type:article|review|book|book-chapter|report"))
        }
        if let k = apiKey?.trimmed, !k.isEmpty { items.append(URLQueryItem(name: "api_key", value: k)) }
        c.queryItems = items
        guard let url = c.url, let obj = await getJSON(url), let res = obj["results"] as? [[String: Any]] else { return [] }
        return res.compactMap(parseOpenAlex)
    }

    static func europePMC(_ q: String, rows: Int, raw: Bool = false) async -> [FoundWork] {
        var c = URLComponents(string: "https://www.ebi.ac.uk/europepmc/webservices/rest/search")!
        let query = raw ? q : "(\(String(q.prefix(250)))) AND HAS_ABSTRACT:y NOT SRC:PPR"
        c.queryItems = [URLQueryItem(name: "query", value: query), URLQueryItem(name: "format", value: "json"),
                        URLQueryItem(name: "pageSize", value: "\(rows)"), URLQueryItem(name: "resultType", value: "core")]
        guard let url = c.url, let obj = await getJSON(url),
              let list = (obj["resultList"] as? [String: Any])?["result"] as? [[String: Any]] else { return [] }
        return list.compactMap(parseEuropePMC)
    }

    static func crossref(_ q: String, rows: Int, abstractsOnly: Bool = true) async -> [FoundWork] {
        var c = URLComponents(string: "https://api.crossref.org/works")!
        var items = [URLQueryItem(name: "query.bibliographic", value: String(q.prefix(300))), URLQueryItem(name: "rows", value: "\(rows)")]
        if abstractsOnly { items.append(URLQueryItem(name: "filter", value: "has-abstract:true")) }
        c.queryItems = items
        guard let url = c.url, let obj = await getJSON(url), let msg = obj["message"] as? [String: Any],
              let list = msg["items"] as? [[String: Any]] else { return [] }
        return list.compactMap(parseCrossrefWork)
    }

    /// Runs every query on OpenAlex and Europe PMC (Crossref if both are unavailable). Returns one ranked list per query and index.
    static func searchAll(_ queries: [String], rows: Int = 12, apiKey: String?) async -> [[FoundWork]] {
        var lists: [[FoundWork]] = []
        await withTaskGroup(of: [FoundWork].self) { g in
            for q in queries {
                g.addTask { await openAlex(q, rows: rows, apiKey: apiKey) }
                g.addTask { await europePMC(q, rows: rows) }
            }
            for await l in g where !l.isEmpty { lists.append(l) }
        }
        if lists.isEmpty {
            await withTaskGroup(of: [FoundWork].self) { g in
                for q in queries { g.addTask { await crossref(q, rows: rows) } }
                for await l in g where !l.isEmpty { lists.append(l) }
            }
        }
        return lists
    }

    /// Finds a specific work named in an assignment, such as "Hawley et al. (2011)".
    static func findNamed(surname: String, year: String, context: String, apiKey: String?) async -> FoundWork? {
        let s = surname.lowercased()
        guard let y = Int(year) else { return nil }
        // Context for the lookup: the sentences that mention the work (often its full title), then the task's longest named phrases.
        var contexts: [String] = []
        for sent in context.components(separatedBy: CharacterSet(charactersIn: "\n")).flatMap({ Chunker.sentences($0) })
        where sent.lowercased().contains(s) && sent.contains(year) {
            let c = sent.replacingRegex("\\b\(NSRegularExpression.escapedPattern(for: surname))\\b|et al\\.?|\\(?\(year)\\)?", with: " ").replacingRegex("[\\s,;:]+", with: " ").trimmed
            if c.split(separator: " ").count >= 3 && !contexts.contains(c) { contexts.append(String(c.prefix(220))) }
        }
        let phrases = SearchIndex.candidateTerms(context).filter { !$0.lowercased().contains(s) && $0.split(separator: " ").count >= 3 }
            .sorted { $0.split(separator: " ").count > $1.split(separator: " ").count }
        contexts += phrases.prefix(2)
        if contexts.isEmpty { contexts = [""] }
        var best: FoundWork? = nil
        for ctx in contexts.prefix(4) {
            let cands = await crossref("\(surname) \(year) \(ctx)", rows: 10, abstractsOnly: false)
            let ok = cands.filter { c in
                guard let cy = Int(c.ref.year), abs(cy - y) <= 1 else { return false }
                return c.ref.authors.contains { $0.family.lowercased() == s || $0.family.lowercased().hasSuffix(" " + s) }
            }
            if let b = ok.first(where: { Int($0.ref.year) == y }) ?? ok.first { best = b; break }
        }
        guard var best else { return nil }
        best.required = true
        if !best.ref.doi.isEmpty {
            if let e = await europePMC("DOI:\"\(best.ref.doi)\"", rows: 1, raw: true).first { best = merge(best, e) }
            if best.abstract.wordCount < 40 || !best.fullTextLikely,
               let o = await openAlex("", rows: 1, apiKey: apiKey, filter: "doi:" + best.ref.doi).first { best = merge(best, o) }
        }
        return best
    }

    /// Combines result lists (reciprocal rank fusion), removes duplicates and works already in the OpenBook,
    /// and favors works that match the task closely, are well cited, and can be read in full.
    static func rank(_ lists: [[FoundWork]], task: String, excludeKeys: Set<String>, excludeTitles: Set<String>) -> [FoundWork] {
        var byKey: [String: FoundWork] = [:]
        var titleKey: [String: String] = [:]
        for list in lists {
            for (i, w) in list.enumerated() {
                let nt = Verifier.norm(w.ref.title)
                if excludeKeys.contains(w.key) || excludeTitles.contains(nt) { continue }
                let k = byKey[w.key] != nil ? w.key : (titleKey[nt] ?? w.key)
                var cur = byKey[k].map { merge($0, w) } ?? w
                cur.score += 1.0 / (60.0 + Double(i))
                byKey[k] = cur
                titleKey[nt] = k
            }
        }
        let tv = Embedder.shared.vector(task)
        let scored = byKey.values.map { w -> FoundWork in
            var x = w
            x.score += 0.004 * log10(Double(w.cited) + 1)
            if w.fullTextLikely { x.score += 0.004 }
            if let tv, let v = Embedder.shared.vector(w.ref.title + ". " + String(w.abstract.prefix(1500))), v.count == tv.count {
                var dot: Float = 0
                for j in 0..<v.count { dot += v[j] * tv[j] }
                x.score += 0.03 * Double(dot)
            }
            if w.required { x.score += 10 }
            return x
        }
        return scored.filter { $0.readable }.sorted { $0.score > $1.score }
    }

    /// A chat message asking for outside sources ("find sources on the internet", "add references").
    static func asksForSources(_ q: String) -> Bool {
        let p = "(?i)\\b(find|search|look\\s+up|look\\s+for|get|add|pull|need|use)\\b.{0,50}\\b(sources?|references?|citations?|articles?|studies|literature|research|internet|online|web|journals?)\\b"
        return q.range(of: p, options: .regularExpression) != nil
    }

    // MARK: Queries

    static let genericWords: Set<String> = ["write", "paper", "essay", "word", "words", "apa", "edition", "style", "citation", "citations", "reference", "references",
        "rubric", "analysis", "analyze", "analyzing", "describe", "section", "page", "pages", "point", "points", "student", "students", "assignment", "using",
        "include", "including", "discuss", "explain", "least", "scholarly", "source", "sources", "peer", "reviewed", "text", "inline", "intext", "format",
        "formatting", "grade", "grading", "criteria", "length", "minimum", "maximum", "title", "running", "head", "should", "must", "need", "needs", "also"]

    /// Search queries built from the task without a model: named phrases plus the task's most frequent content words.
    static func localQueries(task: String, assignment: String) -> [String] {
        var qs: [String] = []
        for t in SearchIndex.candidateTerms(task + "\n" + assignment) {
            let n = t.split(separator: " ").count
            let first = t.split(separator: " ").first.map { String($0).lowercased() } ?? ""
            if n >= 2 && n <= 7 && !genericWords.contains(first) && !["use", "follow", "include", "submit"].contains(first) { qs.append(t) }
        }
        var freq: [String: Int] = [:]
        var order: [String] = []
        let words = task.lowercased().split(whereSeparator: { !($0.isLetter || $0 == "-") }).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-")) }
        for w in words where w.count > 3 && !genericWords.contains(w) && !SearchIndex.stop.contains(w) {
            if freq[w] == nil { order.append(w) }
            freq[w, default: 0] += 1
        }
        let ranked = order.enumerated().sorted { a, b in
            let fa = freq[a.element] ?? 0, fb = freq[b.element] ?? 0
            return fa != fb ? fa > fb : a.offset < b.offset
        }.map { $0.element }
        let top = ranked.prefix(5)
        if top.count >= 2 { qs.insert(top.joined(separator: " "), at: 0) }
        var seen = Set<String>()
        return Array(qs.filter { seen.insert($0.lowercased()).inserted }.prefix(6))
    }

    /// Reads search queries from a model reply (one per line).
    static func parseQueries(_ text: String) -> [String] {
        var out: [String] = []
        for line in text.components(separatedBy: .newlines) {
            var l = line.trimmed
            l = l.replacingRegex("^([-*\u{2022}]|\\d+[.)])\\s*", with: "")
            l = l.trimmingCharacters(in: CharacterSet(charactersIn: "\"'\u{201C}\u{201D} "))
            let n = l.split(separator: " ").count
            if n >= 2 && n <= 12 && !l.hasSuffix(":") && !out.contains(l) { out.append(l) }
        }
        return Array(out.prefix(8))
    }

    // MARK: Reading

    /// JATS XML (PubMed Central) to plain text: abstract and body, without tables or reference lists.
    static func jatsText(_ xml: String) -> String? {
        var parts: [String] = []
        if let a = xml.range(of: "<abstract"), let b = xml.range(of: "</abstract>", range: a.upperBound..<xml.endIndex) {
            parts.append("Abstract. " + flatten(String(xml[a.lowerBound..<b.upperBound])))
        }
        guard let s = xml.range(of: "<body"), let e = xml.range(of: "</body>", options: .backwards), s.lowerBound < e.lowerBound else {
            return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
        }
        parts.append(flatten(String(xml[s.lowerBound..<e.upperBound])))
        return parts.joined(separator: "\n\n")
    }

    static func flatten(_ x: String) -> String {
        var b = x.replacingRegex("<table\\b[\\s\\S]*?</table>", with: " ")
        b = b.replacingRegex("<(disp-formula|inline-formula|graphic|media)\\b[\\s\\S]*?(</\\1>|/>)", with: " ")
        b = b.replacingRegex("<xref[^>]*ref-type=\"bibr\"[^>]*>[\\s\\S]*?</xref>", with: "")
        b = b.replacingRegex("</(p|title|caption|list-item|sec)>", with: "\n\n")
        b = b.replacingRegex("<[^>]+>", with: " ")
        b = decodeXML(b)
        b = b.replacingRegex("\\[\\s*[,;\u{2013}\\-\\s]*\\]", with: "").replacingRegex("\\(\\s*[,;\u{2013}\\-\\s]*\\)", with: "")
        b = b.replacingRegex("[ \\t]+", with: " ").replacingRegex(" ([.,;:])", with: "$1")
        return b.components(separatedBy: "\n").map { $0.trimmed }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static func pmcFullText(_ id: String) async -> String? {
        guard let url = URL(string: "https://www.ebi.ac.uk/europepmc/webservices/rest/\(id)/fullTextXML"),
              let d = await getData(url, timeout: 40) else { return nil }
        return jatsText(String(decoding: d, as: UTF8.self))
    }

    static func pdfDoc(_ data: Data, title: String) -> [ExtractedUnit]? {
        guard data.count < 60_000_000, data.prefix(1024).range(of: Data("%PDF".utf8)) != nil, let pdf = PDFDocument(data: data) else { return nil }
        let units = Extractor.pdfUnits(pdf)
        let head = units.prefix(2).map { $0.text }.joined(separator: " ")
        let words = units.reduce(0) { $0 + $1.text.wordCount }
        guard words >= 1200, RefFinder.titleCoverage(title, in: head) >= 0.6 else { return nil }
        return units
    }

    /// Gets the most complete legal text: open-access full text (PubMed Central or an open PDF), otherwise the published abstract.
    static func read(_ w: FoundWork) async -> FetchedWork? {
        let title = w.ref.title
        if !w.pmcid.isEmpty {
            if let text = await pmcFullText(w.pmcid), text.wordCount >= 800 {
                return FetchedWork(doc: ExtractedDoc(title: title, kind: "article", units: [ExtractedUnit(page: 0, text: text)]),
                                   fullText: true, pdfData: nil, origin: "https://europepmc.org/article/PMC/\(w.pmcid)")
            }
            if let url = URL(string: "https://europepmc.org/articles/\(w.pmcid)?pdf=render"),
               let d = await getData(url, timeout: 45, browser: true), let units = pdfDoc(d, title: title) {
                return FetchedWork(doc: ExtractedDoc(title: title, kind: "pdf", units: units), fullText: true, pdfData: d, origin: "")
            }
        }
        for u in w.pdfURLs.prefix(3) {
            guard let url = URL(string: u), let d = await getData(url, timeout: 45, browser: true), let units = pdfDoc(d, title: title) else { continue }
            return FetchedWork(doc: ExtractedDoc(title: title, kind: "pdf", units: units), fullText: true, pdfData: d, origin: "")
        }
        if w.abstract.wordCount >= 40 {
            return FetchedWork(doc: ExtractedDoc(title: title, kind: "abstract", units: [ExtractedUnit(page: 0, text: "Abstract. " + w.abstract)]),
                               fullText: false, pdfData: nil, origin: w.link)
        }
        return nil
    }
}
