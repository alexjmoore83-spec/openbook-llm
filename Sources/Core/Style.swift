import Foundation

struct StyleMetrics: Codable, Hashable {
    var words: Int
    var sentences: Int
    var avgSentence: Double
    var sdSentence: Double
    var longPct: Double
    var transitionPct: Double
    var firstPersonPer1k: Double
    var hedgesPer1k: Double
    var passivePct: Double
    var openers: [String]
    var connectives: [String]
    var bannedHits: [String]
    var emDashes: Int
}

enum Style {
    static let connectives = ["however", "therefore", "thus", "likewise", "for example", "for instance", "in addition", "consequently", "in contrast", "as well as", "while", "whereas", "namely", "although", "similarly", "specifically", "overall", "in particular", "as a result", "with respect to", "because", "moreover", "furthermore", "additionally"]
    static let hedges = ["may", "might", "could", "suggests", "suggest", "appears", "appear", "likely", "possibly", "perhaps", "seems", "indicate", "indicates", "tend to"]
    static let firstPerson: Set<String> = ["i", "me", "my", "mine", "myself", "we", "our", "ours", "us", "ourselves"]
    static let banned = ["elevate", "hustle", "revolutionize", "fostering", "reimagine", "subsequently", "showcase", "profound", "groundbreaking", "to bridge", "highlight", "whispering", "delve", "it's like having", "synergies", "insights", "whisper", "enablement", "meanwhile", "there's no denying", "game changer", "deep dive", "leverage", "unleash", "harness", "paradigm", "ecosystem", "cross-functional", "think outside the box", "touch point", "across different", "human oversight", "tapestry", "multifaceted", "landscape", "pivotal", "crucial", "underscores", "testament", "realm", "shed light on", "plays a vital role", "in today's world", "intricate", "seamless", "paves the way", "opens new avenues", "of paramount importance", "serves as", "additionally", "furthermore", "moreover"]

    static let passiveRegex = try! NSRegularExpression(pattern: "\\b(is|are|was|were|be|been|being)\\s+(\\w+ly\\s+)?\\w+(ed|en)\\b", options: [.caseInsensitive])

    static func countPhrase(_ phrase: String, in lower: String) -> Int {
        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: phrase) + "\\b"
        guard let re = try? NSRegularExpression(pattern: pattern) else { return 0 }
        return re.numberOfMatches(in: lower, range: NSRange(lower.startIndex..., in: lower))
    }

    static func opener(_ s: String) -> (String, Bool) {
        let words = s.split(separator: " ").prefix(4).map(String.init)
        for (i, w) in words.enumerated() where w.hasSuffix(",") {
            return (words[0...i].joined(separator: " "), true)
        }
        let first = (words.first ?? "").trimmingCharacters(in: .punctuationCharacters)
        return (first, false)
    }

    static func metrics(_ text: String) -> StyleMetrics {
        let clean = text.replacingRegex("\\[(S\\d+[^\\]]*|OUTSIDE|GAP[^\\]]*)\\]", with: "")
        var lens: [Int] = []
        var openerCounts: [String: Int] = [:]
        var transitions = 0
        var passive = 0
        var sents: [String] = []
        for para in clean.components(separatedBy: .newlines) {
            let p = para.trimmed
            guard p.wordCount >= 6 else { continue }
            for s in Chunker.sentences(p) {
                let wc = s.wordCount
                guard wc >= 3 else { continue }
                sents.append(s)
                lens.append(wc)
                let (o, isTransition) = opener(s)
                if !o.isEmpty { openerCounts[o, default: 0] += 1 }
                if isTransition { transitions += 1 }
                if passiveRegex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil { passive += 1 }
            }
        }
        let n = max(lens.count, 1)
        let words = lens.reduce(0, +)
        let avg = Double(words) / Double(n)
        let sd = sqrt(lens.reduce(0.0) { $0 + pow(Double($1) - avg, 2) } / Double(n))
        let lower = sents.joined(separator: " ").lowercased()
        let tokens = lower.split(whereSeparator: { !($0.isLetter || $0 == "'") }).map(String.init)
        let fp = tokens.filter { firstPerson.contains($0) }.count
        func per1k(_ x: Int) -> Double { words > 0 ? Double(x) * 1000.0 / Double(words) : 0 }
        let hedgeCount = hedges.reduce(0) { $0 + countPhrase($1, in: lower) }
        let conn = connectives.map { ($0, countPhrase($0, in: lower)) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .prefix(8)
            .map { $0.0 }
        let topOpeners = openerCounts.filter { $0.value >= 2 }
            .sorted { $0.value > $1.value }
            .prefix(8)
            .map { $0.key }
        let bannedHits = banned.filter { countPhrase($0, in: lower) > 0 }
        let em = text.filter { $0 == "\u{2014}" }.count
        return StyleMetrics(
            words: words,
            sentences: lens.count,
            avgSentence: avg,
            sdSentence: sd,
            longPct: Double(lens.filter { $0 > 30 }.count) * 100 / Double(n),
            transitionPct: Double(transitions) * 100 / Double(n),
            firstPersonPer1k: per1k(fp),
            hedgesPer1k: per1k(hedgeCount),
            passivePct: Double(passive) * 100 / Double(n),
            openers: Array(topOpeners),
            connectives: Array(conn),
            bannedHits: bannedHits,
            emDashes: em)
    }

    static func f1(_ x: Double) -> String { String(format: "%.1f", x) }

    static func describe(_ m: StyleMetrics) -> String {
        var lines = [
            "- Average sentence length: \(f1(m.avgSentence)) words (typical range \(Int(max(3, m.avgSentence - m.sdSentence))) to \(Int(m.avgSentence + m.sdSentence)))",
            "- Sentences over 30 words: \(Int(m.longPct.rounded()))%",
            "- Sentences opening with a transition phrase and a comma: \(Int(m.transitionPct.rounded()))%",
            "- Hedging words: \(f1(m.hedgesPer1k)) per 1,000 words",
            "- First person: " + (m.firstPersonPer1k < 1 ? "essentially none" : "\(f1(m.firstPersonPer1k)) per 1,000 words"),
            "- Passive-voice sentences: about \(Int(m.passivePct.rounded()))%",
        ]
        if !m.openers.isEmpty { lines.append("- Common sentence openers: " + m.openers.map { "\"\($0)\"" }.joined(separator: ", ")) }
        if !m.connectives.isEmpty { lines.append("- Preferred connectives: " + m.connectives.joined(separator: ", ")) }
        return lines.joined(separator: "\n")
    }

    static func score(draft d: StyleMetrics, author a: StyleMetrics) -> StyleScore {
        func clamp(_ x: Double) -> Int { Int(max(0, min(100, x)).rounded()) }
        var parts: [StylePart] = []
        parts.append(StylePart(name: "Sentence length", author: "\(f1(a.avgSentence)) words", draft: "\(f1(d.avgSentence)) words",
                               score: clamp(100 - abs(d.avgSentence - a.avgSentence) / max(a.avgSentence, 1) * 150)))
        parts.append(StylePart(name: "Long sentences (>30 words)", author: "\(Int(a.longPct.rounded()))%", draft: "\(Int(d.longPct.rounded()))%",
                               score: clamp(100 - abs(d.longPct - a.longPct) * 1.5)))
        parts.append(StylePart(name: "Transition openers", author: "\(Int(a.transitionPct.rounded()))%", draft: "\(Int(d.transitionPct.rounded()))%",
                               score: clamp(100 - abs(d.transitionPct - a.transitionPct) * 2)))
        parts.append(StylePart(name: "Hedging (per 1,000 words)", author: f1(a.hedgesPer1k), draft: f1(d.hedgesPer1k),
                               score: clamp(100 - abs(d.hedgesPer1k - a.hedgesPer1k) / max(a.hedgesPer1k, 3) * 60)))
        parts.append(StylePart(name: "First person (per 1,000 words)", author: f1(a.firstPersonPer1k), draft: f1(d.firstPersonPer1k),
                               score: clamp(100 - abs(d.firstPersonPer1k - a.firstPersonPer1k) * 8)))
        parts.append(StylePart(name: "Passive sentences", author: "\(Int(a.passivePct.rounded()))%", draft: "\(Int(d.passivePct.rounded()))%",
                               score: clamp(100 - abs(d.passivePct - a.passivePct) * 1.5)))
        var hits = d.bannedHits
        if d.emDashes > 0 { hits.append("em dash x\(d.emDashes)") }
        parts.append(StylePart(name: "Banned words and em dashes", author: "avoided", draft: hits.isEmpty ? "none" : hits.joined(separator: ", "),
                               score: clamp(100 - Double(hits.count) * 20)))
        let weights: [Double] = [25, 15, 12, 15, 10, 8, 15]
        var sum = 0.0
        for (p, w) in zip(parts, weights) { sum += Double(p.score) * w }
        let total = sum / weights.reduce(0, +)
        return StyleScore(total: Int(total.rounded()), parts: parts)
    }

    static func excerpts(_ samples: [StyleSample], maxWords: Int) -> String {
        var out: [String] = []
        var count = 0
        for s in samples.sorted(by: { $0.text.wordCount > $1.text.wordCount }) {
            for p in s.text.components(separatedBy: .newlines).map({ $0.trimmed }) where p.wordCount >= 25 {
                if count + p.wordCount > maxWords { break }
                out.append(p)
                count += p.wordCount
            }
            if count >= maxWords - 25 { break }
        }
        return out.joined(separator: "\n\n")
    }
}
