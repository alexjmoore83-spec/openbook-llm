import Foundation
import PDFKit
import AppKit
import NaturalLanguage

struct ExtractedUnit {
    var page: Int
    var text: String
}

struct ExtractedDoc {
    var title: String
    var kind: String
    var units: [ExtractedUnit]
    var hint: RefHint? = nil
    var words: Int { units.reduce(0) { $0 + $1.text.wordCount } }
}

struct ChunkDraft {
    var page: Int
    var text: String
}

enum Extractor {
    static let fileExtensions = ["pdf", "docx", "doc", "rtf", "rtfd", "odt", "txt", "md", "markdown", "html", "htm"]

    static func extract(fileURL url: URL) async throws -> ExtractedDoc {
        let ext = url.pathExtension.lowercased()
        let title = url.deletingPathExtension().lastPathComponent
        switch ext {
        case "pdf":
            guard let doc = PDFDocument(url: url) else { throw AppError("Couldn't open the PDF \(url.lastPathComponent).") }
            return ExtractedDoc(title: title, kind: "pdf", units: pdfUnits(doc), hint: pdfHint(doc))
        case "txt", "md", "markdown":
            let s: String
            if let utf = try? String(contentsOf: url, encoding: .utf8) { s = utf } else { s = try String(contentsOf: url, encoding: .isoLatin1) }
            return ExtractedDoc(title: title, kind: "text", units: [ExtractedUnit(page: 0, text: s)])
        case "html", "htm":
            let data = try Data(contentsOf: url)
            let s = try await htmlText(data)
            return ExtractedDoc(title: title, kind: "web", units: [ExtractedUnit(page: 0, text: s)])
        default:
            let type: NSAttributedString.DocumentType
            switch ext {
            case "docx": type = .officeOpenXML
            case "doc": type = .docFormat
            case "rtf": type = .rtf
            case "rtfd": type = .rtfd
            case "odt": type = .openDocument
            default: throw AppError("\(url.lastPathComponent) isn't a supported file type.")
            }
            let attr = try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil)
            return ExtractedDoc(title: title, kind: ext == "doc" ? "docx" : ext, units: [ExtractedUnit(page: 0, text: attr.string)])
        }
    }

    static func pdfUnits(_ doc: PDFDocument) -> [ExtractedUnit] {
        var out: [ExtractedUnit] = []
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i), let s = page.string, !s.trimmed.isEmpty else { continue }
            out.append(ExtractedUnit(page: i + 1, text: s))
        }
        return out
    }

    @MainActor
    static func htmlText(_ data: Data) throws -> String {
        var html = String(decoding: data, as: UTF8.self)
        html = html.replacingRegex("<(script|style|noscript|svg|nav|footer|form|aside)\\b[^>]*>.*?</\\1>", with: " ", options: [.caseInsensitive, .dotMatchesLineSeparators])
        let attr = try NSAttributedString(
            data: Data(html.utf8),
            options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
            documentAttributes: nil)
        return attr.string
    }

    static func extract(webURL: URL) async throws -> ExtractedDoc {
        var req = URLRequest(url: webURL)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 60
        let (data, resp) = try await URLSession.shared.data(for: req)
        let http = resp as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw AppError("\(webURL.host ?? "The site") returned error \(code). Some sites block apps; save the page as a PDF and add the file instead.")
        }
        let ctype = (http?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if ctype.contains("pdf") || webURL.pathExtension.lowercased() == "pdf" {
            guard let doc = PDFDocument(data: data) else { throw AppError("Couldn't read the PDF at that address.") }
            let name = webURL.deletingPathExtension().lastPathComponent
            return ExtractedDoc(title: name.isEmpty ? (webURL.host ?? "PDF") : name, kind: "pdf", units: pdfUnits(doc), hint: pdfHint(doc))
        }
        let html = String(decoding: data, as: UTF8.self)
        let rawTitle = html.regexGroups("<title[^>]*>(.*?)</title>", options: [.caseInsensitive, .dotMatchesLineSeparators]).first?[1].trimmed ?? ""
        let text = try await htmlText(data)
        let title = rawTitle.isEmpty ? (webURL.host ?? webURL.absoluteString) : decodeEntities(rawTitle)
        return ExtractedDoc(title: title, kind: "web", units: [ExtractedUnit(page: 0, text: text)], hint: RefHint(html: html, url: webURL.absoluteString))
    }

    static func pdfHint(_ doc: PDFDocument) -> RefHint {
        let attrs = doc.documentAttributes ?? [:]
        return RefHint(pdfTitle: attrs[PDFDocumentAttribute.titleAttribute] as? String, pdfAuthor: attrs[PDFDocumentAttribute.authorAttribute] as? String)
    }

    static func decodeEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#8211;", with: "-")
            .replacingOccurrences(of: "&#8212;", with: "-")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }
}

enum Chunker {
    static func normalize(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\u{00AD}", with: "")
        t = t.replacingRegex("(\\p{L})-\\s*\\n\\s*(\\p{Ll})", with: "$1$2")
        t = t.replacingRegex("\\s+", with: " ")
        return t.trimmed
    }

    static func sentences(_ text: String) -> [String] {
        let tok = NLTokenizer(unit: .sentence)
        tok.string = text
        var out: [String] = []
        tok.enumerateTokens(in: text.startIndex..<text.endIndex) { r, _ in
            let s = text[r].trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty { out.append(s) }
            return true
        }
        return out
    }

    static func chunk(_ units: [ExtractedUnit], target: Int = 1200) -> [ChunkDraft] {
        var result: [ChunkDraft] = []
        for u in units {
            let text = normalize(u.text)
            if text.isEmpty { continue }
            var sents: [String] = []
            for s in sentences(text) {
                if s.count <= target * 2 {
                    sents.append(s)
                } else {
                    let chars = Array(s)
                    var i = 0
                    while i < chars.count {
                        sents.append(String(chars[i..<min(i + target, chars.count)]))
                        i += target
                    }
                }
            }
            var cur: [String] = []
            var len = 0
            var hasNew = false
            for s in sents {
                if len + s.count > target && !cur.isEmpty {
                    if hasNew {
                        result.append(ChunkDraft(page: u.page, text: cur.joined(separator: " ")))
                        let overlap = cur.last!
                        cur = overlap.count < target / 2 ? [overlap] : []
                    } else {
                        cur = []
                    }
                    len = cur.reduce(0) { $0 + $1.count + 1 }
                    hasNew = false
                }
                cur.append(s)
                len += s.count + 1
                hasNew = true
            }
            if hasNew && !cur.isEmpty {
                result.append(ChunkDraft(page: u.page, text: cur.joined(separator: " ")))
            }
        }
        return result
    }
}

final class Embedder {
    static let shared = Embedder()
    private let lock = NSLock()
    private var model: NLEmbedding?
    private var loaded = false

    func vector(_ text: String) -> [Float]? {
        lock.lock(); defer { lock.unlock() }
        if !loaded {
            model = NLEmbedding.sentenceEmbedding(for: .english)
            loaded = true
        }
        guard let m = model, let v = m.vector(for: String(text.prefix(3000))) else { return nil }
        var f = v.map { Float($0) }
        let norm = sqrt(f.reduce(0) { $0 + $1 * $1 })
        if norm > 0 { f = f.map { $0 / norm } }
        return f
    }
}
