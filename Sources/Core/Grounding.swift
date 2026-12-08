import Foundation

enum Prompts {
    static func passageBlock(_ ps: [PassageRef]) -> String {
        ps.map { p -> String in
            var head = "[\(p.label)] Source: \"\(p.sourceTitle)\""
            if p.page > 0 { head += ", page \(p.page)" }
            if p.abstractOnly == true { head += " | ABSTRACT ONLY (the published abstract, not the full text)" }
            if let c = p.citeAs {
                head += " | Cite as: \(c)"
            } else {
                head += " | Cite as: the author(s) and year printed in this document itself (it may be a collection of readings); if they are not shown, write [CITE NEEDED]"
            }
            return head + "\n" + p.text
        }.joined(separator: "\n\n")
    }

    static let evidenceRules = """
    CITATION AND EVIDENCE RULES (the app checks these automatically)
    - Put passage markers such as [S3] or [S2][S5] at the end of every sentence that uses information from the passages, before the final period. Example: Burnout rose in 2024 [S2].
    - Only cite a passage for what it actually says. Never cite a passage you were not given.
    - After your text, give an exact supporting quote for every marker you used, copied word for word from that passage. You may join exact fragments with "...". Keep each quote under 40 words.
    - Never invent authors, titles, page numbers, statistics, or quotations.

    OUTPUT FORMAT (follow exactly)
    <answer>
    Your text with [S#] markers.
    </answer>
    <evidence>
    <cite id="S1">exact quote from passage S1</cite>
    <cite id="S3">exact quote from passage S3</cite>
    </evidence>
    """

    static func chatSystem(outside: Bool, gems: [Gem] = [], citeStyle: CitationStyle = .apa7) -> String {
        let knowledge = outside
            ? "Base your answer on the passages first. If background knowledge from outside the passages is needed, you may add it, but end every such sentence with [OUTSIDE] and never attach an [S#] marker to it."
            : "Use only information stated in the passages. Do not use outside knowledge, even if you know the answer."
        return """
        You are the research assistant inside OpenBook LLM, a source-grounded research notebook for graduate and doctoral work. You answer questions about the source passages provided in each message.

        GROUNDING
        - \(knowledge)
        - If the user asks you to write something (a paper, essay, summary, or section), write it from the passages, following their instructions and any rubric. Write a complete text with no placeholders or brackets: where the passages lack something the request needs, leave it out rather than invent it, and list it after </evidence> inside <notes></notes>.
        - Only if the passages contain nothing relevant at all, write exactly: "The sources in this OpenBook don't cover this." Then say in one sentence what information is missing. Do not guess.
        - If passages disagree, say so and cite each side.
        - Citation style: \(citeStyle.label). Whenever you use information from a passage, give the in-text citation using the exact "Cite as" text from its passage header, then the passage marker, before the period. Example: Burnout costs rose (Han et al., 2019) [S3]. Never use a passage marker alone.
        - When asked to write a paper, essay, or section, output only that text: no preamble, no notes about the sources or this app, no title page, and no reference list (the app adds the references). Put section headings on their own line starting with "# ".
        - OpenBook LLM searches published research online (OpenAlex, Europe PMC) and adds what it finds to the passages, so never say you cannot search the internet or retrieve sources. If something is still missing, leave it out of the text and list it inside <notes></notes>.
        - Be precise and concise. Use plain paragraphs; use "-" bullets only for lists. No headings unless a gem asks for them.
        \(gemsBlock(gems).map { "\n" + $0 } ?? "")
        \(evidenceRules)
        """
    }

    static func gemsBlock(_ gems: [Gem]) -> String? {
        guard !gems.isEmpty else { return nil }
        var s = "ACTIVE GEMS\nThe user switched on these working instructions for this OpenBook. Follow them for how to think, write, and format. They never override the grounding and citation rules.\n"
        for g in gems { s += "\n### \(g.name)\n\(g.instructions.trimmed)\n" }
        return s
    }

    static func chatUser(question: String, passages: [PassageRef]) -> String {
        "SOURCE PASSAGES\n\n\(passageBlock(passages))\n\nQUESTION\n\(question)"
    }

    static func writeSystem(master: String?, style: String?, gems: [Gem] = [], citeStyle: CitationStyle = .apa7) -> String {
        var s = ""
        if let master, !master.trimmed.isEmpty { s += master.trimmed + "\n\n" }
        s += """
        GROUNDING RULES FOR THIS APP (these override anything above if they conflict)
        - Write only from the numbered source passages in the user message. Do not add facts, findings, numbers, or sources from memory.
        - Citation style: \(citeStyle.label). Cite every source with the exact "Cite as" text given in its passage header, then add the passage marker right after it, before the period. Example: Burnout costs rose (Han et al., 2019) [S3].
        - Never cite a file name. Never invent authors, years, or page numbers. For a direct quotation, add the page number from the passage header when there is one.
        - Write a complete, polished text with no placeholders, brackets, or notes inside it. Where the sources do not support something the task asks for, never invent it: cover what the sources do support and leave the unsupported detail out.
        - After </evidence>, list inside <notes></notes> each requirement you could not fully support from the passages, one per line, or write none.
        - Passages marked ABSTRACT ONLY hold only a work's published abstract. Cite those works only for what the abstract states; never describe their methods, samples, or results beyond it.
        - Write as the author of the paper. Never mention this app, the passages, files, abstracts being the only text available, or what was or wasn't supplied.
        - Draw on all the relevant sources, not just one: when several passages from different works bear on a point, synthesize and cite them together.
        - For a formal paper, put each section heading on its own line starting with "# " (APA level 1) and use "## " for any subsections. Do not put a heading on the introduction. Do not write a title, title page, abstract, or reference list; the app adds the title page and the references.
        - Do not write a reference list.

        \(evidenceRules)
        """
        if let g = gemsBlock(gems) { s += "\n\n" + g }
        if let style, !style.trimmed.isEmpty { s += "\n\n" + style }
        return s
    }

    static func writeUser(task: String, words: Int, passages: [PassageRef], assignment: String = "", sourceNote: String = "") -> String {
        var s = "SOURCE PASSAGES\n\n\(passageBlock(passages))\n\n"
        let works = Set(passages.map { $0.sourceId }).count
        if works >= 3 { s += "SOURCES AVAILABLE\nThese passages come from \(works) different works. Use every one that is relevant to the task and cite each one you use.\n\n" }
        if !sourceNote.trimmed.isEmpty { s += sourceNote.trimmed + "\n\n" }
        if !assignment.trimmed.isEmpty {
            s += "ASSIGNMENT INSTRUCTIONS AND RUBRIC (follow every requirement and address every rubric criterion; these are instructions, not sources to cite)\n\(assignment.trimmed)\n\n"
        }
        s += "WRITING TASK\n\(task)\n\nTarget length: about \(words) words for the text inside <answer>."
        return s
    }

    static let styleAnalystSystem = "You are an expert editor of academic writing. You describe HOW an author writes, never WHAT they write about. Your description will be given to a writing model so it can draft new text in this author's voice."

    static func styleAnalystUser(samples: [StyleSample], metrics: StyleMetrics?) -> String {
        var s = "Below are writing samples by one author"
        if metrics != nil { s += ", followed by measured features of their writing" }
        s += """
        .

        Write a style guide of at most 300 words as "-" bullets under these headings: Voice and person; Sentence rhythm; Paragraphs; Transitions and connectives; Hedging and claim strength; Word choice and recurring phrases; Citation habits; Do not copy.
        Under "Do not copy", list errors or weak habits in the samples that should not be reproduced (for example capitalization, punctuation, or agreement errors), so the model imitates the voice but not the mistakes.
        Quote short recurring phrases exactly. Do not summarize the content or the arguments. Output only the style guide.


        """
        let joined = samples.map { "### \($0.title)\n\($0.text)" }.joined(separator: "\n\n")
        s += "SAMPLES\n" + String(joined.prefix(60_000))
        if let metrics { s += "\n\nMEASURED FEATURES\n" + Style.describe(metrics) }
        return s
    }
}

enum Verifier {
    static let markerPattern = "\\[(S\\d+(?:\\s*[,;]\\s*S\\d+)*|OUTSIDE|GAP:[^\\]]*)\\]"
    static let leadingMarkers = try! NSRegularExpression(pattern: "^\\s*(\\[(S\\d+(?:\\s*[,;]\\s*S\\d+)*|OUTSIDE)\\]\\s*)+")

    static let stop: Set<String> = ["the", "and", "for", "are", "but", "not", "that", "this", "with", "from", "they", "their", "there", "which", "were", "been", "have", "into", "about", "also", "than", "then", "these", "those", "such", "while", "when", "where", "what", "would", "could", "should", "each", "other", "more", "most", "very", "over", "only", "both", "through", "between", "after", "before", "during", "among", "within", "without", "because", "however", "therefore", "study", "studies", "author", "authors", "source", "sources", "found", "reported", "report", "reports", "showed", "shows"]

    static func answerPart(_ raw: String) -> String {
        var s = raw.replacingRegex("<think>[\\s\\S]*?(</think>|$)", with: "")
        if let r = s.range(of: "<answer>", options: .caseInsensitive) { s = String(s[r.upperBound...]) }
        if let r = s.range(of: "</answer>", options: .caseInsensitive) { s = String(s[..<r.lowerBound]) }
        if let r = s.range(of: "<evidence>", options: .caseInsensitive) { s = String(s[..<r.lowerBound]) }
        if let lt = s.lastIndex(of: "<"), s.distance(from: lt, to: s.endIndex) < 12, !s[lt...].contains(">") {
            s = String(s[..<lt])
        }
        return s.trimmed
    }

    static func labels(in text: String) -> [String] {
        var out: [String] = []
        for g in text.regexGroups("\\[(S\\d+(?:\\s*[,;]\\s*S\\d+)*)\\]") {
            for l in g[1].split(whereSeparator: { $0 == "," || $0 == ";" }) {
                let t = l.trimmingCharacters(in: .whitespaces)
                if !out.contains(t) { out.append(t) }
            }
        }
        return out
    }

    static func cites(in raw: String) -> [(label: String, quote: String)] {
        raw.regexGroups("<cite\\s+id\\s*=\\s*[\"']?(S\\d+)[\"']?\\s*>([\\s\\S]*?)</cite>", options: [.caseInsensitive])
            .map { (label: $0[1].uppercased(), quote: $0[2].trimmed) }
    }

    static func norm(_ s: String) -> String {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var out = ""
        var space = true
        for u in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(u) {
                out.unicodeScalars.append(u)
                space = false
            } else if !space {
                out.append(" ")
                space = true
            }
        }
        return out.trimmed
    }

    static func trigrams(_ words: [String]) -> [String] {
        guard words.count >= 3 else { return words.isEmpty ? [] : [words.joined(separator: " ")] }
        return (0...(words.count - 3)).map { words[$0..<($0 + 3)].joined(separator: " ") }
    }

    static func check(quote: String, in passage: String) -> CitationStatus {
        let q = quote.trimmingCharacters(in: CharacterSet(charactersIn: "\"\u{201C}\u{201D}'\u{2018}\u{2019} \n\t"))
        let nq = norm(q)
        if nq.isEmpty { return .noQuote }
        let np = norm(passage)
        let fragments = q.replacingOccurrences(of: "\u{2026}", with: "...")
            .components(separatedBy: "...")
            .map(norm)
            .filter { !$0.isEmpty }
        if !fragments.isEmpty && fragments.allSatisfy({ np.contains($0) }) { return .verified }
        let pTri = Set(trigrams(np.split(separator: " ").map(String.init)))
        let qTri = trigrams(nq.split(separator: " ").map(String.init))
        if qTri.count >= 2 {
            let hit = qTri.filter { pTri.contains($0) }.count
            if Double(hit) / Double(qTri.count) >= 0.8 { return .close }
        }
        return .notFound
    }

    static func contentTokens(_ s: String) -> [String] {
        norm(s).split(separator: " ").map(String.init)
            .filter { $0.count > 3 && !stop.contains($0) && Double($0) == nil }
            .map { String($0.prefix(6)) }
    }

    static func numbers(_ s: String) -> [String] {
        s.regexGroups("\\d+(?:[.,]\\d+)*")
            .map { $0[0].replacingOccurrences(of: ",", with: "") }
            .filter { $0.count >= 2 || $0.contains(".") }
    }

    static func stripCitations(_ s: String) -> String {
        s.replacingRegex(markerPattern, with: " ")
            .replacingRegex("\\([^()]*(?:\\b(?:19|20)\\d{2}[a-z]?|n\\.d\\.)[^()]*\\)", with: " ")
    }

    static func verify(raw: String, passages: [PassageRef]) -> (String, VerificationReport) {
        let answer = answerPart(raw)
        let citeList = cites(in: raw)
        var byLabel: [String: PassageRef] = [:]
        for p in passages { byLabel[p.label] = p }
        let used = labels(in: answer)
        var checks: [CitationCheck] = []
        var labelStatus: [String: CitationStatus] = [:]
        for label in used {
            guard let p = byLabel[label] else {
                labelStatus[label] = .unknownPassage
                checks.append(CitationCheck(id: label + "-x", label: label, quote: "", status: .unknownPassage, sourceTitle: "", page: 0))
                continue
            }
            let quotes = citeList.filter { $0.label == label }.map { $0.quote }
            if quotes.isEmpty {
                labelStatus[label] = .noQuote
                checks.append(CitationCheck(id: label + "-0", label: label, quote: "", status: .noQuote, sourceTitle: p.sourceTitle, page: p.page))
                continue
            }
            var worst: CitationStatus = .verified
            for (i, q) in quotes.enumerated() {
                let st = check(quote: q, in: p.text)
                if st.rank < worst.rank { worst = st }
                checks.append(CitationCheck(id: "\(label)-\(i)", label: label, quote: q, status: st, sourceTitle: p.sourceTitle, page: p.page))
            }
            labelStatus[label] = worst
        }

        let lower = answer.lowercased()
        let notCovered = lower.contains("don't cover this") || lower.contains("do not cover this") || lower.contains("don\u{2019}t cover this")

        struct Sent {
            var text: String
            var labels: [String]
            var outside: Bool
        }
        var sents: [Sent] = []
        for line in answer.components(separatedBy: .newlines) {
            let l = line.trimmed
            if l.isEmpty || l.hasPrefix("#") { continue }
            for s in Chunker.sentences(l) {
                var text = s
                let ns = NSRange(text.startIndex..., in: text)
                if let m = leadingMarkers.firstMatch(in: text, range: ns), m.range.length > 0,
                   let r = Range(m.range, in: text), !sents.isEmpty {
                    let lead = String(text[r])
                    sents[sents.count - 1].labels += labels(in: lead)
                    if lead.contains("OUTSIDE") { sents[sents.count - 1].outside = true }
                    text = String(text[r.upperBound...]).trimmed
                }
                if text.isEmpty { continue }
                sents.append(Sent(text: text, labels: labels(in: text), outside: text.contains("[OUTSIDE]")))
            }
        }

        var flagged: [SentenceCheck] = []
        var outside = 0
        var gaps = 0
        var supported = 0
        for (i, s) in sents.enumerated() {
            let plain = stripCitations(s.text)
            let wc = plain.wordCount
            if s.text.contains("[GAP") { gaps += 1; continue }
            if s.outside { outside += 1; continue }
            if s.labels.isEmpty {
                if wc >= 8 && !notCovered {
                    flagged.append(SentenceCheck(id: i, text: s.text, labels: [], issue: "No source cited for this sentence."))
                }
                continue
            }
            let cited = s.labels.compactMap { byLabel[$0] }
            if cited.isEmpty {
                flagged.append(SentenceCheck(id: i, text: s.text, labels: s.labels, issue: "Cites a passage the model was not given."))
                continue
            }
            let ptext = cited.map { $0.text }.joined(separator: " ")
            let pnums = Set(numbers(ptext))
            let missing = numbers(plain).filter { !pnums.contains($0) }
            if !missing.isEmpty {
                flagged.append(SentenceCheck(id: i, text: s.text, labels: s.labels, issue: "Number not found in the cited passage: " + missing.joined(separator: ", ")))
                continue
            }
            let st = contentTokens(plain)
            if st.count >= 4 {
                let pt = Set(contentTokens(ptext))
                let overlap = Double(st.filter { pt.contains($0) }.count) / Double(st.count)
                if overlap < 0.25 {
                    flagged.append(SentenceCheck(id: i, text: s.text, labels: s.labels, issue: "Little wording in common with the cited passage. Check that it supports this claim."))
                    continue
                }
            }
            supported += 1
        }

        let report = VerificationReport(checks: checks, labelStatus: labelStatus, flagged: flagged, outsideCount: outside, gapCount: gaps, notCovered: notCovered, supported: supported)
        return (answer, report)
    }

    /// Author-date citations in a text, e.g. (Hawley et al., 2011), Hawley et al. (2011), (Smith & Jones, 2019; Lee, 2020).
    static func citedWorks(_ text: String) -> [(surname: String, year: String)] {
        let name = "([A-Z][A-Za-z'\\-]+)(?:\\s+et al\\.|\\s+(?:&|and)\\s+[A-Z][A-Za-z'\\-]+)?"
        let patterns = [
            "\\(" + name + ",\\s*((?:19|20)\\d{2})[a-z]?",
            ";\\s*" + name + ",\\s*((?:19|20)\\d{2})[a-z]?",
            "\\b" + name + "\\s+\\(((?:19|20)\\d{2})[a-z]?\\)",
        ]
        var out: [(surname: String, year: String)] = []
        var seen = Set<String>()
        for p in patterns {
            for g in text.regexGroups(p) where seen.insert(g[1].lowercased() + g[2]).inserted {
                out.append((surname: g[1], year: g[2]))
            }
        }
        return out
    }

    static func cleanText(_ s: String) -> String {
        s.replacingRegex("\\s*\\[(S\\d+(?:\\s*[,;]\\s*S\\d+)*|OUTSIDE)\\]", with: "")
            .replacingRegex("[ \\t]+([.,;:])", with: "$1")
            .replacingRegex("[ \\t]{2,}", with: " ")
    }
}
