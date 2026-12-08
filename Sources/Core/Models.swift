import Foundation

struct Notebook: Identifiable, Hashable {
    var id: String
    var name: String
    var about: String
    var color: Int
    var symbol: String
    var created: Date
    var updated: Date
    var providerId: String?
    var model: String
    var thinking: String
    var outside: Bool
    var citeStyle: String = ""
}

struct Chat: Identifiable, Hashable {
    var id: String
    var notebookId: String
    var title: String
    var created: Date
    var updated: Date
}

struct Gem: Identifiable, Hashable {
    var id: String
    var name: String
    var icon: String
    var instructions: String
    var created: Date

    var markdown: String {
        "# \(name)\n<!-- icon: \(icon) -->\n\n\(instructions.trimmed)\n"
    }

    static func parse(markdown: String, fallbackName: String) -> (name: String, icon: String, instructions: String) {
        var lines = markdown.components(separatedBy: .newlines)
        var name = fallbackName
        var icon = "sparkles"
        if let first = lines.first, first.hasPrefix("# ") {
            name = String(first.dropFirst(2)).trimmed
            lines.removeFirst()
        }
        if let i = lines.firstIndex(where: { $0.contains("<!-- icon:") }) {
            icon = lines[i].replacingOccurrences(of: "<!-- icon:", with: "").replacingOccurrences(of: "-->", with: "").trimmed
            lines.remove(at: i)
        }
        return (name, icon.isEmpty ? "sparkles" : icon, lines.joined(separator: "\n").trimmed)
    }
}

struct Source: Identifiable, Hashable {
    var id: String
    var notebookId: String
    var title: String
    var kind: String
    var origin: String
    var added: Date
    var words: Int
    var enabled: Bool
    var authors: String
    var year: String
    var doi: String
    var ref: RefMeta? = nil

    /// The full reference record: the looked-up or edited record, or a minimal one from the older fields.
    var meta: RefMeta {
        if let ref, !ref.isEmpty { return ref }
        var m = RefMeta()
        m.type = kind == "web" ? "web" : "article"
        m.authors = APA.surnames(authors).map { RefPerson(family: $0) }
        m.year = year
        m.title = title
        m.doi = doi
        if origin.hasPrefix("http") { m.url = origin }
        return m
    }

    func citeAs(_ style: CitationStyle, number: Int = 0) -> String? {
        if !referenceVerified && meta.authors.isEmpty { return nil }
        return CiteFormatter.inText(meta, style: style, number: number)
    }

    var citeAs: String? { meta.authors.isEmpty ? nil : CiteFormatter.inText(meta, style: .apa7) }

    var referenceVerified: Bool { !(ref?.verifiedBy ?? "").isEmpty }

    var kindLabel: String {
        switch kind {
        case "pdf": return "PDF"
        case "web": return "Web page"
        case "text": return "Text"
        case "docx", "doc": return "Word"
        case "gdoc": return "Google Doc"
        case "article": return "Article (full text)"
        case "abstract": return "Abstract only"
        default: return kind.uppercased()
        }
    }

    var icon: String {
        switch kind {
        case "pdf": return "doc.richtext"
        case "web": return "globe"
        case "text": return "text.alignleft"
        case "gdoc": return "doc.text.fill"
        case "article": return "doc.text.magnifyingglass"
        case "abstract": return "text.quote"
        default: return "doc.text"
        }
    }
}

struct ChatMessage: Identifiable, Hashable {
    var id: String
    var notebookId: String
    var chatId: String
    var role: String
    var content: String
    var created: Date
    var meta: AnswerMeta?
}

struct Note: Identifiable, Hashable {
    var id: String
    var notebookId: String
    var title: String
    var content: String
    var created: Date
}

struct StyleSample: Identifiable, Hashable {
    var id: String
    var title: String
    var text: String
    var added: Date
}

struct PassageRef: Codable, Hashable, Identifiable {
    var id: String { label }
    var label: String
    var sourceId: String
    var sourceTitle: String
    var page: Int
    var text: String
    var citeAs: String?
    var number: Int? = nil
    var abstractOnly: Bool? = nil
}

enum CitationStatus: String, Codable, Hashable {
    case verified, close, notFound, noQuote, unknownPassage

    var rank: Int {
        switch self {
        case .verified: return 3
        case .close: return 2
        case .notFound: return 1
        case .noQuote, .unknownPassage: return 0
        }
    }
}

struct CitationCheck: Codable, Hashable, Identifiable {
    var id: String
    var label: String
    var quote: String
    var status: CitationStatus
    var sourceTitle: String
    var page: Int
}

struct SentenceCheck: Codable, Hashable, Identifiable {
    var id: Int
    var text: String
    var labels: [String]
    var issue: String
}

struct VerificationReport: Codable, Hashable {
    var checks: [CitationCheck]
    var labelStatus: [String: CitationStatus]
    var flagged: [SentenceCheck]
    var outsideCount: Int
    var gapCount: Int
    var notCovered: Bool
    var supported: Int

    var total: Int { checks.count }
    var verified: Int { checks.filter { $0.status == .verified }.count }
    var close: Int { checks.filter { $0.status == .close }.count }
    var failed: Int { checks.filter { $0.status.rank <= 1 }.count }
}

struct StylePart: Codable, Hashable, Identifiable {
    var id: String { name }
    var name: String
    var author: String
    var draft: String
    var score: Int
}

struct StyleScore: Codable, Hashable {
    var total: Int
    var parts: [StylePart]
}

struct AnswerMeta: Codable, Hashable {
    var passages: [PassageRef]
    var report: VerificationReport
    var provider: String
    var model: String
    var mode: String
    var style: StyleScore?
    var references: [String]? = nil
    var citeStyle: String? = nil
    var notice: String? = nil
}

enum APA {
    static func surnames(_ authors: String) -> [String] {
        authors
            .replacingOccurrences(of: " and ", with: ",")
            .replacingOccurrences(of: "&", with: ",")
            .replacingOccurrences(of: ";", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func inText(authors: String, year: String) -> String? {
        let names = surnames(authors)
        guard !names.isEmpty else { return nil }
        let y = year.trimmed.isEmpty ? "n.d." : year.trimmed
        switch names.count {
        case 1: return "(\(names[0]), \(y))"
        case 2: return "(\(names[0]) & \(names[1]), \(y))"
        default: return "(\(names[0]) et al., \(y))"
        }
    }

    static func crossref(doi raw: String) async throws -> (title: String, authors: String, year: String) {
        var doi = raw.trimmed
        for prefix in ["https://doi.org/", "http://doi.org/", "https://dx.doi.org/", "doi:"] where doi.lowercased().hasPrefix(prefix) {
            doi = String(doi.dropFirst(prefix.count))
        }
        guard let enc = doi.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://api.crossref.org/works/" + enc) else { throw AppError("That DOI isn't valid.") }
        var req = URLRequest(url: url)
        req.setValue("OpenBookLLM/1.0", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 30
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let m = obj["message"] as? [String: Any] else {
            throw AppError("Crossref has no record of that DOI. Check it for typos.")
        }
        let title = (m["title"] as? [String])?.first ?? ""
        let authors = ((m["author"] as? [[String: Any]]) ?? []).compactMap { $0["family"] as? String }.joined(separator: ", ")
        var year = ""
        for key in ["published-print", "published-online", "issued"] {
            if let d = m[key] as? [String: Any], let parts = d["date-parts"] as? [[Any]], let y = parts.first?.first as? Int {
                year = String(y)
                break
            }
        }
        return (title, authors, year)
    }
}
