import Foundation

struct IndexedChunk {
    let id: Int64
    let sourceId: String
    let page: Int
    let text: String
    let emb: [Float]?
    let terms: [String: Int]
    let length: Int
}

final class SearchIndex {
    static let shared = SearchIndex()
    private var cache: [String: [IndexedChunk]] = [:]
    private let lock = NSLock()

    static let stop: Set<String> = ["the", "and", "for", "are", "but", "not", "you", "all", "any", "can", "had", "her", "was", "one", "our", "out", "has", "have", "this", "that", "with", "from", "they", "them", "then", "than", "there", "their", "what", "which", "who", "whom", "will", "would", "about", "into", "more", "most", "such", "also", "been", "being", "were", "does", "did", "its", "his", "she", "him", "how", "why", "when", "where", "these", "those", "each", "other", "some", "only", "over", "very", "just", "may", "might", "could", "should", "between", "through", "during", "after", "before", "under", "while", "both", "same", "own", "your"]

    func invalidate(_ notebookId: String) {
        lock.lock(); cache[notebookId] = nil; lock.unlock()
    }

    func invalidateAll() {
        lock.lock(); cache = [:]; lock.unlock()
    }

    static func tokens(_ s: String) -> [String] {
        s.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber) })
            .map { w -> String in
                var t = String(w)
                if t.count > 4 && t.hasSuffix("s") && !t.hasSuffix("ss") { t.removeLast() }
                return t
            }
            .filter { $0.count > 1 && !stop.contains($0) }
    }

    func chunks(for notebookId: String, db: Database) throws -> [IndexedChunk] {
        lock.lock()
        if let c = cache[notebookId] { lock.unlock(); return c }
        lock.unlock()
        let rows = try db.query("""
            SELECT c.id, c.source_id, c.page, c.text, c.emb FROM chunks c
            JOIN sources s ON s.id = c.source_id
            WHERE c.notebook_id = ? AND s.enabled = 1
            ORDER BY s.added, c.ord
            """, [.text(notebookId)])
        let list: [IndexedChunk] = rows.map { r in
            let text = r.str("text")
            var tf: [String: Int] = [:]
            let toks = SearchIndex.tokens(text)
            for t in toks { tf[t, default: 0] += 1 }
            var emb: [Float]? = nil
            if let d = r["emb"]?.data, !d.isEmpty { emb = [Float].from(d) }
            return IndexedChunk(id: r["id"]?.int ?? 0, sourceId: r.str("source_id"), page: r.int("page"), text: text, emb: emb, terms: tf, length: max(toks.count, 1))
        }
        lock.lock(); cache[notebookId] = list; lock.unlock()
        return list
    }

    func search(notebookId: String, query: String, k: Int, db: Database) throws -> [IndexedChunk] {
        let all = try chunks(for: notebookId, db: db)
        if all.isEmpty { return [] }
        let qTerms = Array(Set(SearchIndex.tokens(query)))
        var bm: [(Int, Double)] = []
        if !qTerms.isEmpty {
            let n = Double(all.count)
            let avg = max(1.0, Double(all.reduce(0) { $0 + $1.length }) / n)
            var df: [String: Double] = [:]
            for t in qTerms { df[t] = Double(all.filter { $0.terms[t] != nil }.count) }
            for (i, c) in all.enumerated() {
                var s = 0.0
                for t in qTerms {
                    guard let f = c.terms[t] else { continue }
                    let d = df[t] ?? 0
                    let idf = log(1 + (n - d + 0.5) / (d + 0.5))
                    let tf = Double(f)
                    s += idf * (tf * 2.2) / (tf + 1.2 * (0.25 + 0.75 * Double(c.length) / avg))
                }
                if s > 0 { bm.append((i, s)) }
            }
            bm.sort { $0.1 > $1.1 }
        }
        var em: [(Int, Double)] = []
        if let qv = Embedder.shared.vector(query) {
            for (i, c) in all.enumerated() {
                guard let e = c.emb, e.count == qv.count else { continue }
                var dot: Float = 0
                for j in 0..<e.count { dot += e[j] * qv[j] }
                em.append((i, Double(dot)))
            }
            em.sort { $0.1 > $1.1 }
        }
        var fused: [Int: Double] = [:]
        for (rank, item) in bm.prefix(80).enumerated() { fused[item.0, default: 0] += 1.0 / (60.0 + Double(rank)) }
        for (rank, item) in em.prefix(80).enumerated() { fused[item.0, default: 0] += 1.0 / (60.0 + Double(rank)) }
        return fused.sorted { $0.value > $1.value }.prefix(k).map { all[$0.key] }
    }

    func coverage(notebookId: String, maxChunks: Int, db: Database) throws -> [IndexedChunk] {
        let all = try chunks(for: notebookId, db: db)
        var bySource: [String: [IndexedChunk]] = [:]
        var order: [String] = []
        for c in all {
            if bySource[c.sourceId] == nil { order.append(c.sourceId) }
            bySource[c.sourceId, default: []].append(c)
        }
        guard !order.isEmpty else { return [] }
        let per = max(2, maxChunks / order.count)
        var out: [IndexedChunk] = []
        for sid in order {
            let list = bySource[sid] ?? []
            if list.count <= per {
                out += list
            } else {
                let step = Double(list.count) / Double(per)
                for i in 0..<per { out.append(list[Int(Double(i) * step)]) }
            }
        }
        return out
    }
}
