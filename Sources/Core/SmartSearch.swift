import Foundation

extension SearchIndex {
    /// Names and phrases a task mentions (cited authors, programs, places, quoted titles). Used to pull the matching passages in directly.
    static func candidateTerms(_ text: String) -> [String] {
        var terms: [String] = []
        for g in text.regexGroups("\\b([A-Z][A-Za-z'\\-]{2,})(?:\\s+et al\\.?|\\s+(?:and|&)\\s+[A-Z][A-Za-z'\\-]+)?,?\\s*\\(?\\s*(?:19|20)\\d{2}") {
            terms.append(g[1])
        }
        for g in text.regexGroups("\\b([A-Z][A-Za-z\\-]+(?:\\s+(?:of|for|and|the|in|on|&)?\\s*[A-Z][A-Za-z\\-]+){1,7})") {
            let p = g[1].trimmed
            if p.split(separator: " ").count >= 2 { terms.append(p) }
        }
        for g in text.regexGroups("[\"\u{201C}]([^\"\u{201D}]{8,120})[\"\u{201D}]") { terms.append(g[1].trimmed) }
        var seen = Set<String>()
        return terms.filter { seen.insert($0.lowercased()).inserted }
    }

    /// Retrieval for long tasks such as assignments: passages that mention the task's distinctive names first (with their
    /// neighbors, so whole articles come through), then several searches over the task's parts, then at least one passage per source.
    func smartSearch(notebookId: String, query: String, focusText: String, k: Int, maxChars: Int, db: Database) throws -> [IndexedChunk] {
        let all = try chunks(for: notebookId, db: db)
        guard !all.isEmpty else { return [] }
        let lowered = all.map { $0.text.lowercased() }
        var focusHits: [Int: Int] = [:]
        for term in SearchIndex.candidateTerms(focusText) {
            let t = term.lowercased()
            let idx = lowered.indices.filter { lowered[$0].contains(t) }
            if idx.isEmpty || Double(idx.count) > max(3.0, Double(all.count) * 0.3) { continue }
            for i in idx { focusHits[i, default: 0] += 1 }
        }
        // Follow-up terms: names that appear in the best-matching passages (for example the full title of a cited
        // article on its first page) pull in the rest of that work.
        let seeds = focusHits.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }.prefix(3).map { $0.key }
        let known = Set(SearchIndex.candidateTerms(focusText).map { $0.lowercased() })
        for i in seeds {
            for term in SearchIndex.candidateTerms(all[i].text) where term.split(separator: " ").count >= 3 && !known.contains(term.lowercased()) {
                let t = term.lowercased()
                let idx = lowered.indices.filter { lowered[$0].contains(t) }
                if idx.count < 2 || Double(idx.count) > Double(all.count) * 0.15 { continue }
                for j in idx { focusHits[j, default: 0] += 1 }
            }
        }
        var chosen = Set<Int>()
        var chars = 0
        func take(_ i: Int, limit: Int) -> Bool {
            if chosen.contains(i) { return true }
            if chars + all[i].text.count > limit { return false }
            chosen.insert(i)
            chars += all[i].text.count
            return true
        }
        let focusLimit = Int(Double(maxChars) * 0.6)
        // The densest match is usually the cited article itself: keep a wider window of it.
        if let top = focusHits.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) })?.key {
            for j in (top - 6)...(top + 6) where j >= 0 && j < all.count && all[j].sourceId == all[top].sourceId {
                _ = take(j, limit: focusLimit)
            }
        }
        focusLoop: for (i, _) in focusHits.sorted(by: { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }).prefix(40) {
            for j in [i, i - 1, i + 1, i - 2, i + 2] where j >= 0 && j < all.count && all[j].sourceId == all[i].sourceId {
                if !take(j, limit: focusLimit) { break focusLoop }
            }
        }
        var segments = query.components(separatedBy: CharacterSet(charactersIn: "\n.;?!")).map { $0.trimmed }.filter { $0.split(separator: " ").count >= 4 }
        if segments.count > 14 { segments = Array(segments.prefix(14)) }
        var byId: [Int64: Int] = [:]
        for (i, c) in all.enumerated() { byId[c.id] = i }
        var fused: [Int64: Double] = [:]
        for (w, seg) in ([query] + segments).enumerated() {
            let hits = try search(notebookId: notebookId, query: String(seg.prefix(2000)), k: 15, db: db)
            for (rank, h) in hits.enumerated() { fused[h.id, default: 0] += (w == 0 ? 1.5 : 1.0) / (60.0 + Double(rank)) }
        }
        let ranked = fused.sorted { $0.value > $1.value }.compactMap { byId[$0.key] }
        for i in ranked {
            if chosen.count >= k { break }
            if !take(i, limit: maxChars) { break }
        }
        // Every source gets at least a few of its best passages, so smaller works are not crowded out by a large book.
        var perSource: [String: Int] = [:]
        for i in chosen { perSource[all[i].sourceId, default: 0] += 1 }
        var sourceIds: [String] = []
        for c in all where !sourceIds.contains(c.sourceId) { sourceIds.append(c.sourceId) }
        let extra = maxChars + min(24_000, maxChars / 4)
        for sid in sourceIds where (perSource[sid] ?? 0) < 3 {
            for i in ranked where all[i].sourceId == sid && !chosen.contains(i) {
                if (perSource[sid] ?? 0) >= 3 { break }
                if take(i, limit: extra) { perSource[sid, default: 0] += 1 }
            }
            if (perSource[sid] ?? 0) == 0, let first = all.firstIndex(where: { $0.sourceId == sid }), take(first, limit: extra) { perSource[sid, default: 0] += 1 }
        }
        return chosen.sorted().map { all[$0] }
    }
}
