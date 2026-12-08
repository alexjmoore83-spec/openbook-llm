import Foundation
import NaturalLanguage
import PDFKit

struct RefPerson: Codable, Hashable {
    var family: String
    var given: String = ""
}

/// Bibliographic record for one source. Filled automatically from Crossref, Google Books, Open Library, or page metadata, and editable by the user.
struct RefMeta: Codable, Hashable {
    var type: String = "article"          // article, book, chapter, report, web
    var authors: [RefPerson] = []
    var editors: [RefPerson] = []
    var year: String = ""
    var date: String = ""                 // web pages: "2024, March 3"
    var title: String = ""
    var container: String = ""            // journal, book title (chapters), or website name
    var volume: String = ""
    var issue: String = ""
    var pages: String = ""
    var publisher: String = ""
    var edition: String = ""
    var doi: String = ""
    var url: String = ""
    var isbn: String = ""
    var verifiedBy: String = ""           // Crossref, Google Books, Open Library, page metadata, or empty for manual

    var isEmpty: Bool { authors.isEmpty && title.trimmed.isEmpty }

    static func parsePeople(_ s: String) -> [RefPerson] {
        s.split(separator: ";").map { part -> RefPerson in
            let bits = part.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            return RefPerson(family: bits.first ?? "", given: bits.count > 1 ? bits[1] : "")
        }.filter { !$0.family.isEmpty }
    }

    static func peopleString(_ ps: [RefPerson]) -> String {
        ps.map { $0.given.isEmpty ? $0.family : "\($0.family), \($0.given)" }.joined(separator: "; ")
    }
}

/// Clues gathered during extraction that help identify the publication.
struct RefHint {
    var pdfTitle: String? = nil
    var pdfAuthor: String? = nil
    var html: String? = nil
    var url: String? = nil
}

enum CitationStyle: String, CaseIterable, Identifiable, Codable {
    case apa7, mla9, chicago, harvard, ieee
    var id: String { rawValue }
    var label: String {
        switch self {
        case .apa7: return "APA 7th edition"
        case .mla9: return "MLA 9th edition"
        case .chicago: return "Chicago (author-date)"
        case .harvard: return "Harvard"
        case .ieee: return "IEEE"
        }
    }
    var short: String {
        switch self {
        case .apa7: return "APA 7"
        case .mla9: return "MLA 9"
        case .chicago: return "Chicago"
        case .harvard: return "Harvard"
        case .ieee: return "IEEE"
        }
    }
    var referencesHeading: String { self == .mla9 ? "Works Cited" : "References" }
}

enum CiteFormatter {
    static func initials(_ given: String) -> String {
        given.split(whereSeparator: { $0 == " " || $0 == "." }).filter { !$0.isEmpty }.map { part -> String in
            if part.contains("-") {
                return part.split(separator: "-").map { String($0.prefix(1)).uppercased() + "." }.joined(separator: "-")
            }
            return String(part.prefix(1)).uppercased() + "."
        }.joined(separator: " ")
    }

    static func joinAnd(_ names: [String], conj: String = "and", serialComma: Bool = true) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) \(conj) \(names[1])"
        default: return names.dropLast().joined(separator: ", ") + (serialComma ? "," : "") + " \(conj) " + names.last!
        }
    }

    static func ensurePeriod(_ s: String) -> String {
        let t = s.trimmed
        guard let last = t.last else { return t }
        return ".?!".contains(last) ? t : t + "."
    }

    static func dash(_ pages: String) -> String { pages.replacingOccurrences(of: "--", with: "\u{2013}").replacingOccurrences(of: "-", with: "\u{2013}") }

    static func doiURL(_ d: String) -> String {
        var x = d.trimmed
        if x.isEmpty { return "" }
        if x.lowercased().hasPrefix("http") { return x }
        if x.lowercased().hasPrefix("doi:") { x = String(x.dropFirst(4)).trimmed }
        return "https://doi.org/" + x
    }

    static func ordinal(_ s: String) -> String {
        guard let n = Int(s.filter { $0.isNumber }) else { return s }
        let suffix: String
        switch (n % 100, n % 10) {
        case (11...13, _): suffix = "th"
        case (_, 1): suffix = "st"
        case (_, 2): suffix = "nd"
        case (_, 3): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }

    /// Lowercase English words from the macOS system dictionary, used to tell ordinary words from names.
    static let commonWords: Set<String> = {
        guard let text = try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8) else { return [] }
        return Set(text.split(separator: "\n").filter { $0.first?.isLowercase == true }.map(String.init))
    }()

    static func isCommonWord(_ w: String) -> Bool {
        let l = w.trimmingCharacters(in: .punctuationCharacters).lowercased()
        if commonWords.contains(l) { return true }
        if l.hasSuffix("es") && commonWords.contains(String(l.dropLast(2))) { return true }
        if l.hasSuffix("s") && commonWords.contains(String(l.dropLast())) { return true }
        return false
    }

    /// APA-style sentence case that keeps acronyms, mixed-case words, numbers, and names (people, places, organizations).
    static func sentenceCase(_ title: String) -> String {
        let t = title.trimmed.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let words = t.split(separator: " ").map(String.init)
        guard words.count > 1 else { return t }
        let capped = words.dropFirst().filter { $0.first?.isUppercase == true }.count
        if Double(capped) / Double(words.count - 1) < 0.35 { return t }
        var keep = Set<String>()
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = t
        tagger.enumerateTags(in: t.startIndex..<t.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, r in
            if let tag {
                let span = t[r].split(separator: " ").map(String.init)
                // Words tagged as names are often ordinary title-case words ("Public Health", "Methods"). Keep a name only if
                // it contains a word that isn't ordinary English, or it is a well-known multi-word place.
                let hasProper = span.contains { !isCommonWord($0) }
                let knownPlace = multiWordPlaces.contains(span.joined(separator: " ").lowercased())
                if tag == .personalName || tag == .placeName {
                    if hasProper || knownPlace { span.forEach { keep.insert($0) } }
                } else if tag == .organizationName, span.count >= 2, span.allSatisfy({ $0.first?.isUppercase == true }), hasProper {
                    span.forEach { keep.insert($0) }
                }
            }
            return true
        }
        for i in 0..<(words.count - 1) {
            let a = words[i].trimmingCharacters(in: .punctuationCharacters), b = words[i + 1].trimmingCharacters(in: .punctuationCharacters)
            if multiWordPlaces.contains((a + " " + b).lowercased()) { keep.insert(a); keep.insert(b) }
        }
        var out: [String] = []
        var capNext = true
        for w in words {
            let core = w.trimmingCharacters(in: .punctuationCharacters)
            let letters = core.filter { $0.isLetter }
            let acronym = letters.count > 1 && letters == letters.uppercased()
            // Capitals right after a hyphen are title case ("Competency-Based"), not mixed case like "iPhone" or "McDonald".
            let parts = core.split(separator: "-").map(String.init)
            let mixed = parts.contains { $0.dropFirst().contains(where: { $0.isUppercase }) }
            let hyphenTail = { (word: String) -> String in
                let ps = word.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
                guard ps.count > 1 else { return word }
                return ([ps[0]] + ps.dropFirst().map { p in
                    let l = p.filter { $0.isLetter }
                    return (l.count > 1 && l == l.uppercased()) || !isCommonWord(p) ? p : p.lowercased()
                }).joined(separator: "-")
            }
            if capNext {
                let h = hyphenTail(w)
                out.append(h.prefix(1).uppercased() + h.dropFirst())
            } else if acronym || mixed || keep.contains(core) || core.rangeOfCharacter(from: .decimalDigits) != nil {
                out.append(w)
            } else {
                out.append(w.lowercased())
            }
            capNext = w.hasSuffix(":") || w.hasSuffix("?") || w.hasSuffix("!")
        }
        return out.joined(separator: " ")
    }

    static let multiWordPlaces: Set<String> = ["united states", "united kingdom", "new york", "new zealand", "south africa", "north america", "south america",
        "latin america", "middle east", "new jersey", "new mexico", "north carolina", "south carolina", "north dakota", "south dakota", "west virginia",
        "rhode island", "new hampshire", "hong kong", "saudi arabia", "united arab emirates", "sri lanka", "costa rica", "el salvador", "puerto rico",
        "great britain", "sub-saharan africa", "west africa", "east africa", "southeast asia", "european union"]

    static func shortTitle(_ m: RefMeta) -> String {
        let words = m.title.split(separator: " ").prefix(4).joined(separator: " ")
        return words.isEmpty ? "Untitled" : words
    }

    // MARK: In-text

    static func inText(_ m: RefMeta, style: CitationStyle, number: Int = 0) -> String {
        if style == .ieee { return "[\(max(number, 1))]" }
        let fam = m.authors.map { $0.family }
        let y = m.year.isEmpty ? "n.d." : m.year
        let who: String
        switch fam.count {
        case 0:
            let st = shortTitle(m)
            who = (m.type == "book" || m.type == "web") ? "*\(st)*" : "\u{201C}\(st)\u{201D}"
        case 1: who = fam[0]
        case 2: who = style == .apa7 ? "\(fam[0]) & \(fam[1])" : "\(fam[0]) and \(fam[1])"
        default: who = "\(fam[0]) et al."
        }
        switch style {
        case .mla9: return "(\(who))"
        case .chicago: return "(\(who) \(y))"
        default: return "(\(who), \(y))"
        }
    }

    // MARK: Reference entries (markdown: *italic*)

    static func reference(_ raw: RefMeta, style: CitationStyle, number: Int = 0) -> String {
        var m = raw
        m.title = Discover.decodeXML(m.title)
        m.container = Discover.decodeXML(m.container)
        m.publisher = Discover.decodeXML(m.publisher)
        switch style {
        case .apa7: return apa(m)
        case .mla9: return mla(m)
        case .chicago: return chicago(m)
        case .harvard: return harvard(m)
        case .ieee: return "[\(max(number, 1))] " + ieee(m)
        }
    }

    static func link(_ m: RefMeta) -> String { !m.doi.isEmpty ? doiURL(m.doi) : m.url }

    static func apa(_ m: RefMeta) -> String {
        let year = m.year.isEmpty ? "n.d." : m.year
        let when = (m.type == "web" && !m.date.isEmpty) ? m.date : year
        let title = sentenceCase(m.title)
        let names = m.authors.map { $0.given.isEmpty ? $0.family : "\($0.family), \(initials($0.given))" }
        var who = ""
        switch names.count {
        case 0: who = ""
        case 1: who = names[0]
        case 2...20: who = names.dropLast().joined(separator: ", ") + ", & " + names.last!
        default: who = names.prefix(19).joined(separator: ", ") + ", . . . " + names.last!
        }
        var s: String
        switch m.type {
        case "book":
            let ed = (m.edition.isEmpty || m.edition == "1") ? "" : " (\(ordinal(m.edition)) ed.)"
            s = who.isEmpty ? "*\(title)*\(ed). (\(when))." : "\(ensurePeriod(who)) (\(when)). *\(title)*\(ed)."
            if !m.publisher.isEmpty { s += " " + ensurePeriod(m.publisher) }
        case "chapter":
            let eds = m.editors.map { ($0.given.isEmpty ? "" : initials($0.given) + " ") + $0.family }
            let edStr = eds.isEmpty ? "" : (eds.count == 1 ? "\(eds[0]) (Ed.), " : joinAnd(eds, conj: "&") + " (Eds.), ")
            let pp = m.pages.isEmpty ? "" : " (pp. \(dash(m.pages)))"
            s = (who.isEmpty ? "" : ensurePeriod(who) + " ") + "(\(when)). \(ensurePeriod(title)) In \(edStr)*\(sentenceCase(m.container))*\(pp)."
            if !m.publisher.isEmpty { s += " " + ensurePeriod(m.publisher) }
        case "web":
            s = (who.isEmpty ? "*\(title)*. (\(when))." : "\(ensurePeriod(who)) (\(when)). *\(title)*.")
            if !m.container.isEmpty { s += " " + ensurePeriod(m.container) }
        default:
            s = who.isEmpty ? "\(ensurePeriod(title)) (\(when))." : "\(ensurePeriod(who)) (\(when)). \(ensurePeriod(title))"
            if !m.container.isEmpty {
                var c = " *\(m.container)"
                if !m.volume.isEmpty {
                    c += ", \(m.volume)*"
                    if !m.issue.isEmpty { c += "(\(m.issue))" }
                } else {
                    c += "*"
                }
                if !m.pages.isEmpty { c += ", \(dash(m.pages))" }
                s += c + "."
            } else if m.type == "report" && !m.publisher.isEmpty {
                s += " " + ensurePeriod(m.publisher)
            }
        }
        let l = link(m)
        if !l.isEmpty { s += " " + l }
        return s
    }

    static func fullName(_ p: RefPerson, inverted: Bool) -> String {
        if p.given.isEmpty { return p.family }
        return inverted ? "\(p.family), \(p.given)" : "\(p.given) \(p.family)"
    }

    static func mla(_ m: RefMeta) -> String {
        var who = ""
        switch m.authors.count {
        case 0: who = ""
        case 1: who = fullName(m.authors[0], inverted: true)
        case 2: who = fullName(m.authors[0], inverted: true) + ", and " + fullName(m.authors[1], inverted: false)
        default: who = fullName(m.authors[0], inverted: true) + ", et al"
        }
        var s = who.isEmpty ? "" : ensurePeriod(who) + " "
        let y = m.year
        switch m.type {
        case "book":
            s += "*\(m.title)*."
            let pub = [m.publisher, y].filter { !$0.isEmpty }.joined(separator: ", ")
            if !pub.isEmpty { s += " " + ensurePeriod(pub) }
        default:
            s += "\u{201C}\(ensurePeriod(m.title))\u{201D}"
            var parts: [String] = []
            if !m.container.isEmpty { parts.append("*\(m.container)*") }
            if !m.volume.isEmpty { parts.append("vol. \(m.volume)") }
            if !m.issue.isEmpty { parts.append("no. \(m.issue)") }
            if m.type == "web" && !m.date.isEmpty { parts.append(m.date) } else if !y.isEmpty { parts.append(y) }
            if !m.pages.isEmpty { parts.append("pp. \(dash(m.pages))") }
            if !parts.isEmpty { s += " " + parts.joined(separator: ", ") + "." }
        }
        let l = link(m)
        if !l.isEmpty { s += " " + ensurePeriod(l.replacingOccurrences(of: "https://", with: "")) }
        return s
    }

    static func chicago(_ m: RefMeta) -> String {
        let names = m.authors.enumerated().map { i, p in fullName(p, inverted: i == 0) }
        var s = names.isEmpty ? "" : ensurePeriod(joinAnd(names)) + " "
        s += (m.year.isEmpty ? "n.d." : m.year) + ". "
        switch m.type {
        case "book":
            s += "*\(m.title)*."
            if !m.publisher.isEmpty { s += " " + ensurePeriod(m.publisher) }
        default:
            s += "\u{201C}\(ensurePeriod(m.title))\u{201D}"
            if !m.container.isEmpty {
                s += " *\(m.container)*"
                if !m.volume.isEmpty { s += " \(m.volume)" }
                if !m.issue.isEmpty { s += " (\(m.issue))" }
                if !m.pages.isEmpty { s += ": \(dash(m.pages))" }
                s += "."
            }
        }
        let l = link(m)
        if !l.isEmpty { s += " " + ensurePeriod(l) }
        return s
    }

    static func harvard(_ m: RefMeta) -> String {
        let names = m.authors.map { $0.given.isEmpty ? $0.family : "\($0.family), \(initials($0.given))" }
        var s = names.isEmpty ? "" : joinAnd(names, serialComma: false) + " "
        s += "(\(m.year.isEmpty ? "n.d." : m.year)) "
        switch m.type {
        case "book":
            s += "*\(m.title)*."
            if !m.edition.isEmpty && m.edition != "1" { s += " \(ordinal(m.edition)) edn." }
            if !m.publisher.isEmpty { s += " " + ensurePeriod(m.publisher) }
        default:
            s += "\u{2018}\(m.title)\u{2019}"
            if !m.container.isEmpty {
                s += ", *\(m.container)*"
                if !m.volume.isEmpty { s += ", \(m.volume)" + (m.issue.isEmpty ? "" : "(\(m.issue))") }
                if !m.pages.isEmpty { s += ", pp. \(dash(m.pages))" }
            }
            s += "."
        }
        if !m.doi.isEmpty { s += " doi: \(m.doi)." } else if !m.url.isEmpty { s += " Available at: \(m.url)." }
        return s
    }

    static func ieee(_ m: RefMeta) -> String {
        let names = m.authors.map { $0.given.isEmpty ? $0.family : "\(initials($0.given)) \($0.family)" }
        let who = names.count > 6 ? names[0] + " et al." : joinAnd(names)
        var s = who.isEmpty ? "" : who + ", "
        switch m.type {
        case "book":
            s += "*\(m.title)*"
            if !m.edition.isEmpty && m.edition != "1" { s += ", \(ordinal(m.edition)) ed" }
            s += "."
            let pub = [m.publisher, m.year].filter { !$0.isEmpty }.joined(separator: ", ")
            if !pub.isEmpty { s += " " + ensurePeriod(pub) }
        default:
            s += "\u{201C}\(m.title),\u{201D}"
            var parts: [String] = []
            if !m.container.isEmpty { parts.append("*\(m.container)*") }
            if !m.volume.isEmpty { parts.append("vol. \(m.volume)") }
            if !m.issue.isEmpty { parts.append("no. \(m.issue)") }
            if !m.pages.isEmpty { parts.append("pp. \(dash(m.pages))") }
            if !m.year.isEmpty { parts.append(m.year) }
            s += " " + parts.joined(separator: ", ")
            if !m.doi.isEmpty { s += ", doi: \(m.doi)" }
            s += "."
        }
        return s
    }
}

/// Finds the real bibliographic record for a document using free, keyless services.
enum RefFinder {
    static func findDOI(_ text: String) -> String? {
        guard let g = text.regexGroups("\\b(10\\.\\d{4,9}/[^\\s\"<>]+)", options: [.caseInsensitive]).first else { return nil }
        var d = g[1]
        while let l = d.last, ".,;)]}".contains(l) { d.removeLast() }
        return d
    }

    static func findISBN(_ text: String) -> String? {
        for g in text.regexGroups("ISBN(?:-1[03])?\\s*:?\\s*((?:97[89][\\s\\-]?)?[0-9][0-9\\s\\-]{8,16}[0-9Xx])", options: [.caseInsensitive]) {
            let digits = String(g[1].filter { $0.isNumber || $0 == "X" || $0 == "x" })
            if digits.count == 13 || digits.count == 10 { return digits.uppercased() }
        }
        return nil
    }

    static func words(_ s: String) -> [String] {
        Verifier.norm(s).split(separator: " ").map(String.init).filter { $0.count > 2 }
    }

    /// Share of the title's words that appear in the text (used to confirm a lookup really matches the document).
    static func titleCoverage(_ title: String, in text: String) -> Double {
        let tw = words(title)
        guard !tw.isEmpty else { return 0 }
        let body = Set(words(text))
        return Double(tw.filter { body.contains($0) }.count) / Double(tw.count)
    }

    static func getJSON(_ url: URL) async -> [String: Any]? {
        var req = URLRequest(url: url)
        req.setValue("OpenBookLLM/1.1 (reference lookup)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func people(_ any: Any?) -> [RefPerson] {
        ((any as? [[String: Any]]) ?? []).compactMap { p in
            if let f = p["family"] as? String { return RefPerson(family: f, given: (p["given"] as? String) ?? "") }
            if let n = p["name"] as? String { return RefPerson(family: n) }
            return nil
        }
    }

    static func splitName(_ full: String) -> RefPerson {
        var parts = full.split(separator: " ").map(String.init)
        var suffix = ""
        if let last = parts.last, ["Jr.", "Jr", "Sr.", "II", "III"].contains(last), parts.count > 2 { suffix = ", " + last; parts.removeLast() }
        guard parts.count > 1 else { return RefPerson(family: full) }
        let family = parts.removeLast() + suffix
        return RefPerson(family: family, given: parts.joined(separator: " "))
    }

    static func stripTags(_ s: String) -> String {
        s.replacingRegex("<[^>]+>", with: "").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmed
    }

    static func parseCrossref(_ m: [String: Any]) -> RefMeta {
        var r = RefMeta()
        let t = (m["type"] as? String) ?? ""
        if t == "book-chapter" || t == "book-section" || t == "reference-entry" { r.type = "chapter" }
        else if t.hasPrefix("book") || t == "monograph" || t == "edited-book" || t == "reference-book" { r.type = "book" }
        else if t == "report" || t == "dissertation" { r.type = "report" }
        else { r.type = "article" }
        r.title = stripTags((m["title"] as? [String])?.first ?? "")
        if let sub = (m["subtitle"] as? [String])?.first, !sub.isEmpty, !r.title.contains(":") { r.title += ": " + stripTags(sub) }
        r.container = stripTags((m["container-title"] as? [String])?.first ?? "")
        r.authors = people(m["author"])
        r.editors = people(m["editor"])
        for key in ["published-print", "published-online", "issued", "published"] {
            if let d = m[key] as? [String: Any], let parts = d["date-parts"] as? [[Any]], let y = parts.first?.first as? Int {
                r.year = String(y)
                break
            }
        }
        r.volume = (m["volume"] as? String) ?? ""
        r.issue = (m["issue"] as? String) ?? ""
        r.pages = (m["page"] as? String) ?? ""
        r.publisher = (m["publisher"] as? String) ?? ""
        r.doi = (m["DOI"] as? String) ?? ""
        r.isbn = (m["ISBN"] as? [String])?.first ?? ""
        r.edition = (m["edition-number"] as? String) ?? ""
        r.verifiedBy = "Crossref"
        return r
    }

    static func crossref(doi: String) async -> RefMeta? {
        var d = doi.trimmed
        for p in ["https://doi.org/", "http://doi.org/", "https://dx.doi.org/", "doi:"] where d.lowercased().hasPrefix(p) { d = String(d.dropFirst(p.count)) }
        guard let enc = d.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://api.crossref.org/works/" + enc),
              let obj = await getJSON(url), let m = obj["message"] as? [String: Any] else { return nil }
        return parseCrossref(m)
    }

    /// Crossref search results with how often each record is cited (used to prefer the original article over letters or replies).
    static func crossrefSearchScored(_ query: String) async -> [(RefMeta, Int)] {
        var c = URLComponents(string: "https://api.crossref.org/works")!
        c.queryItems = [URLQueryItem(name: "query.bibliographic", value: String(query.prefix(300))), URLQueryItem(name: "rows", value: "8")]
        guard let url = c.url, let obj = await getJSON(url), let msg = obj["message"] as? [String: Any],
              let items = msg["items"] as? [[String: Any]] else { return [] }
        return items.map { (parseCrossref($0), ($0["is-referenced-by-count"] as? Int) ?? 0) }
    }

    static func crossrefSearch(_ query: String) async -> [RefMeta] {
        await crossrefSearchScored(query).sorted { $0.1 > $1.1 }.map { $0.0 }
    }

    static func googleBooks(query: String) async -> [RefMeta] {
        var c = URLComponents(string: "https://www.googleapis.com/books/v1/volumes")!
        c.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "maxResults", value: "5")]
        guard let url = c.url, let obj = await getJSON(url), let items = obj["items"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let v = item["volumeInfo"] as? [String: Any], let title = v["title"] as? String else { return nil }
            var r = RefMeta()
            r.type = "book"
            r.title = title
            if let sub = v["subtitle"] as? String, !sub.isEmpty { r.title += ": " + sub }
            r.authors = ((v["authors"] as? [String]) ?? []).map(splitName)
            r.publisher = (v["publisher"] as? String) ?? ""
            r.year = String(((v["publishedDate"] as? String) ?? "").prefix(4))
            let ids = (v["industryIdentifiers"] as? [[String: Any]]) ?? []
            r.isbn = (ids.first(where: { ($0["type"] as? String) == "ISBN_13" })?["identifier"] as? String) ?? ""
            r.verifiedBy = "Google Books"
            return r
        }
    }

    static func openLibrary(isbn: String) async -> RefMeta? {
        var c = URLComponents(string: "https://openlibrary.org/api/books")!
        c.queryItems = [URLQueryItem(name: "bibkeys", value: "ISBN:\(isbn)"), URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "jscmd", value: "data")]
        guard let url = c.url, let obj = await getJSON(url), let d = obj["ISBN:\(isbn)"] as? [String: Any], let title = d["title"] as? String else { return nil }
        var r = RefMeta()
        r.type = "book"
        r.title = title
        if let sub = d["subtitle"] as? String, !sub.isEmpty { r.title += ": " + sub }
        r.authors = ((d["authors"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }.map(splitName)
        r.publisher = ((d["publishers"] as? [[String: Any]]) ?? []).first?["name"] as? String ?? ""
        r.year = ((d["publish_date"] as? String) ?? "").regexGroups("(\\d{4})").first?[1] ?? ""
        r.isbn = isbn
        r.verifiedBy = "Open Library"
        return r
    }

    /// Builds a reference from fields a model read off a document's opening pages, keeping only what is actually printed there.
    static func verifiedTitlePageRef(_ f: [String: String], text: String) -> RefMeta? {
        guard let title = f["title"]?.trimmed, title.count > 3, titleCoverage(title, in: text) >= 0.8 else { return nil }
        let norm = " " + Verifier.norm(text) + " "
        var r = RefMeta()
        let t = (f["type"] ?? "").lowercased()
        r.type = ["book", "article", "chapter", "report"].contains(t) ? t : "book"
        r.title = title
        r.authors = (f["authors"] ?? "").components(separatedBy: ";").compactMap { part in
            let p = part.trimmed
            guard !p.isEmpty, !p.lowercased().hasPrefix("none") else { return nil }
            let person: RefPerson
            if let comma = p.firstIndex(of: ",") {
                person = RefPerson(family: String(p[..<comma]).trimmed, given: String(p[p.index(after: comma)...]).trimmed)
            } else {
                person = splitName(p)
            }
            let fam = Verifier.norm(person.family)
            return !fam.isEmpty && norm.contains(" " + fam + " ") ? person : nil
        }
        if let y = f["year"]?.trimmed, y.range(of: "^(1[5-9]|20)\\d{2}$", options: .regularExpression) != nil, text.contains(y) { r.year = y }
        if let p = f["publisher"]?.trimmed, p.count > 2, !p.lowercased().hasPrefix("none"), titleCoverage(p, in: text) >= 0.7 { r.publisher = p }
        if let e = f["edition"]?.trimmed, !e.isEmpty, !e.lowercased().hasPrefix("none"), text.lowercased().contains(e.lowercased()) { r.edition = e }
        if let i = findISBN("ISBN " + (f["isbn"] ?? "")), text.filter({ $0.isNumber || $0 == "X" }).contains(i) { r.isbn = i }
        if let d = findDOI(f["doi"] ?? ""), text.lowercased().contains(d.lowercased()) { r.doi = d }
        r.verifiedBy = "title page"
        return r
    }

    static func book(isbn: String) async -> RefMeta? {
        if let g = await googleBooks(query: "isbn:\(isbn)").first { var r = g; r.isbn = isbn; return r }
        return await openLibrary(isbn: isbn)
    }

    static func cleanMetaTitle(_ t: String?) -> String? {
        guard let t = t?.trimmed, t.count > 8 else { return nil }
        let l = t.lowercased()
        if l.hasPrefix("microsoft word") || l.hasPrefix("untitled") || l.hasSuffix(".pdf") || l.hasSuffix(".docx") || l.hasSuffix(".doc") { return nil }
        return t
    }

    /// Main entry: identify the publication behind an extracted document.
    static func identify(_ doc: ExtractedDoc) async -> RefMeta? {
        let head = doc.units.prefix(3).map { $0.text }.joined(separator: "\n")
        let firstPage = String(head.prefix(4000))
        let hint = doc.hint

        if let html = hint?.html, let url = hint?.url {
            return await fromWebPage(html: html, url: url, pageText: firstPage)
        }
        if let doi = findDOI(firstPage), let r = await crossref(doi: doi), titleCoverage(r.title, in: head) >= 0.6 {
            return r
        }
        if let isbn = findISBN(String(head.prefix(20000))), let r = await book(isbn: isbn) {
            return r
        }
        let metaTitle = cleanMetaTitle(hint?.pdfTitle)
        let query = metaTitle ?? String(firstPage.prefix(300))
        if query.count > 15 {
            for r in await crossrefSearch(query) where !r.title.isEmpty && titleCoverage(r.title, in: firstPage) >= 0.85 && words(r.title).count >= 3 {
                return r
            }
        }
        if let t = metaTitle {
            var r = RefMeta()
            r.title = t
            r.type = "article"
            if let a = hint?.pdfAuthor?.trimmed, !a.isEmpty {
                r.authors = a.components(separatedBy: CharacterSet(charactersIn: ";,&")).map { $0.trimmed }.filter { !$0.isEmpty }.map(splitName)
            }
            r.verifiedBy = "file metadata"
            return r
        }
        return nil
    }

    /// Finds the reference for a work cited inside a source (for example, an article within a course reader).
    static func findCited(surname: String, year: String, context: String) async -> RefMeta? {
        let s = surname.lowercased()
        let ctx = SearchIndex.candidateTerms(context).filter { !$0.lowercased().contains(s) }.prefix(3).joined(separator: " ")
        let cands = await crossrefSearchScored("\(surname) \(year) \(ctx)")
        let ok = cands.filter { c in c.0.year == year && c.0.authors.contains(where: { $0.family.lowercased() == s }) }
        return ok.max { $0.1 < $1.1 }?.0
    }

    /// Looks a source up again from fields the user typed (DOI, ISBN, or title and author).
    static func lookup(doi: String, isbn: String, title: String, author: String) async -> RefMeta? {
        if !doi.trimmed.isEmpty, let r = await crossref(doi: doi) { return r }
        let digits = isbn.filter { $0.isNumber || $0 == "X" || $0 == "x" }
        if digits.count == 10 || digits.count == 13, let r = await book(isbn: String(digits)) { return r }
        let t = title.trimmed
        guard t.count > 5 else { return nil }
        let q = t + (author.trimmed.isEmpty ? "" : " " + author)
        let cr = await crossrefSearchScored(q)
        let gb = (await googleBooks(query: "intitle:\(t)" + (author.trimmed.isEmpty ? "" : " inauthor:\(author)"))).map { ($0, 0) }
        let nt = Verifier.norm(t)
        let fam = author.trimmed.lowercased()
        let scored = (cr + gb)
            .filter { titleCoverage(t, in: $0.0.title) >= 0.8 && titleCoverage($0.0.title, in: t) >= 0.6 }
            .map { item -> (RefMeta, Int) in
                var score = min(item.1, 999)
                if Verifier.norm(item.0.title) == nt { score += 2000 }
                if !fam.isEmpty && item.0.authors.contains(where: { $0.family.lowercased() == fam }) { score += 4000 }
                return (item.0, score)
            }
        return scored.max { $0.1 < $1.1 }?.0
    }

    static func meta(_ html: String, _ name: String) -> [String] {
        let pattern = "<meta[^>]+(?:name|property)\\s*=\\s*[\"']\(NSRegularExpression.escapedPattern(for: name))[\"'][^>]*content\\s*=\\s*[\"']([^\"']*)[\"']"
        let alt = "<meta[^>]+content\\s*=\\s*[\"']([^\"']*)[\"'][^>]*(?:name|property)\\s*=\\s*[\"']\(NSRegularExpression.escapedPattern(for: name))[\"']"
        let a = html.regexGroups(pattern, options: [.caseInsensitive]).map { $0[1] }
        let b = html.regexGroups(alt, options: [.caseInsensitive]).map { $0[1] }
        return (a + b).map { Extractor.decodeEntities($0).trimmed }.filter { !$0.isEmpty }
    }

    static func fromWebPage(html: String, url: String, pageText: String) async -> RefMeta? {
        if let doi = meta(html, "citation_doi").first ?? meta(html, "dc.identifier").first(where: { $0.contains("10.") }),
           let r = await crossref(doi: doi) { return r }
        var r = RefMeta()
        r.type = meta(html, "citation_journal_title").isEmpty ? "web" : "article"
        r.title = meta(html, "citation_title").first ?? meta(html, "og:title").first ?? ""
        r.container = meta(html, "citation_journal_title").first ?? meta(html, "og:site_name").first ?? (URL(string: url)?.host ?? "")
        var names = meta(html, "citation_author")
        if names.isEmpty { names = meta(html, "author") }
        r.authors = names.prefix(30).map { n in
            n.contains(",") ? RefPerson(family: n.components(separatedBy: ",")[0].trimmed, given: n.components(separatedBy: ",").dropFirst().joined(separator: ",").trimmed) : splitName(n)
        }
        let rawDate = meta(html, "citation_publication_date").first ?? meta(html, "citation_date").first ?? meta(html, "article:published_time").first ?? ""
        r.year = rawDate.regexGroups("(\\d{4})").first?[1] ?? ""
        if let d = ISO8601DateFormatter().date(from: rawDate) ?? DateFormatter.ymd.date(from: String(rawDate.prefix(10))) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US")
            f.dateFormat = "yyyy, MMMM d"
            r.date = f.string(from: d)
        }
        r.volume = meta(html, "citation_volume").first ?? ""
        r.issue = meta(html, "citation_issue").first ?? ""
        let fp = meta(html, "citation_firstpage").first ?? ""
        let lp = meta(html, "citation_lastpage").first ?? ""
        r.pages = fp.isEmpty ? "" : (lp.isEmpty ? fp : "\(fp)-\(lp)")
        r.url = url
        r.verifiedBy = r.title.isEmpty ? "" : "page metadata"
        return r.title.isEmpty ? nil : r
    }
}

extension DateFormatter {
    static let ymd: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
