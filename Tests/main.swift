import Foundation
import AppKit
import CoreText

// OpenBook LLM core tests. Uses only synthetic documents generated here.

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print((ok ? "PASS  " : "FAIL  ") + name + (detail.isEmpty ? "" : "  | " + detail))
}

let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("openbook-test-" + newID())
try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

// Synthetic study text with distinctive facts plus unrelated filler for search tests.
let key = [
    "Methods. This fictional field study followed 412 employees at three regional insurance firms during a twelve-month hybrid work pilot. Participants completed a validated burnout inventory at baseline and again after twelve months.",
    "Burnout results. Mean burnout scores fell by 12.4 percent among employees who worked from home at least two days a week, while scores in the office-only comparison group did not change.",
    "Office costs. Facilities spending dropped by 1.8 million dollars across the three firms because two floors of leased office space were returned to the landlord.",
    "Limitations. The authors note that participation was voluntary, so self-selection bias may have inflated the benefits, and the study did not measure customer satisfaction.",
]
let fillerTopics = ["tomato gardening and soil acidity", "the orbit of Jupiter's moons", "baking sourdough bread at high altitude", "the history of lighthouse design", "migratory patterns of arctic terns", "restoring antique wooden furniture"]
var paragraphs: [String] = []
for (i, t) in fillerTopics.enumerated() {
    paragraphs.append("Background note \(i + 1). This section discusses \(t). " + String(repeating: "It describes \(t) in general terms, with examples and practical observations that are unrelated to workplace research. ", count: 6))
    if i < key.count { paragraphs.append(key[i]) }
}
let article = paragraphs.joined(separator: "\n\n")

// Word document fixture
let attr = NSAttributedString(string: article, attributes: [.font: NSFont.systemFont(ofSize: 12)])
let docxURL = tmp.appendingPathComponent("Fictional Hybrid Work Study.docx")
let docxData = try attr.data(from: NSRange(location: 0, length: attr.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
try docxData.write(to: docxURL)

// PDF fixture (multi-page)
let pdfURL = tmp.appendingPathComponent("Fictional Hybrid Work Study.pdf")
var box = CGRect(x: 0, y: 0, width: 612, height: 792)
let pdfCtx = CGContext(pdfURL as CFURL, mediaBox: &box, nil)!
let setter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: article + "\n\n" + article, attributes: [.font: NSFont.systemFont(ofSize: 13)]))
var pos = 0
let total = (article.count * 2 + 2)
while pos < total {
    pdfCtx.beginPDFPage(nil)
    let frame = CTFramesetterCreateFrame(setter, CFRange(location: pos, length: 0), CGPath(rect: box.insetBy(dx: 72, dy: 72), transform: nil), nil)
    CTFrameDraw(frame, pdfCtx)
    let vis = CTFrameGetVisibleStringRange(frame)
    pdfCtx.endPDFPage()
    if vis.length == 0 { break }
    pos += vis.length
}
pdfCtx.closePDF()

let db = try Database(path: tmp.appendingPathComponent("t.sqlite").path)
try db.exec(Database.schema)
check("database schema (chats, gems, sources)", true)

let doc = try await Extractor.extract(fileURL: docxURL)
let drafts = Chunker.chunk(doc.units)
check("Word extraction", doc.words > 500 && drafts.count >= 4, "\(doc.words) words, \(drafts.count) passages")
check("on-device embeddings", Embedder.shared.vector("employee wellbeing") != nil)

try db.run("INSERT INTO notebooks(id,name,created,updated,outside) VALUES('nb1','Study',0,0,0)")
try db.run("INSERT INTO notebooks(id,name,created,updated,outside) VALUES('nb2','Other',0,0,0)")
func addSource(_ nb: String, _ d: ExtractedDoc) throws {
    let sid = newID()
    try db.run("INSERT INTO sources(id,notebook_id,title,kind,origin,added,words,enabled) VALUES(?,?,?,?,?,?,?,1)",
               [.text(sid), .text(nb), .text(d.title), .text(d.kind), .text(""), .double(0), .int(Int64(d.words))])
    for (i, c) in Chunker.chunk(d.units).enumerated() {
        try db.run("INSERT INTO chunks(source_id,notebook_id,ord,page,text,emb) VALUES(?,?,?,?,?,?)",
                   [.text(sid), .text(nb), .int(Int64(i)), .int(Int64(c.page)), .text(c.text), Embedder.shared.vector(c.text).map { .blob($0.data) } ?? .null])
    }
}
try addSource("nb1", doc)
try addSource("nb2", ExtractedDoc(title: "Unrelated", kind: "text", units: [ExtractedUnit(page: 0, text: "Penguins live in the Southern Hemisphere. Emperor penguins breed during the Antarctic winter.")]))

let h1 = try SearchIndex.shared.search(notebookId: "nb1", query: "How much did office facilities spending fall?", k: 3, db: db)
check("search finds office-cost passage", h1.contains { $0.text.contains("1.8 million") }, String(h1.first?.text.prefix(70) ?? "none"))
let h2 = try SearchIndex.shared.search(notebookId: "nb1", query: "self-selection bias limitation", k: 3, db: db)
check("search finds limitations passage", h2.contains { $0.text.contains("self-selection") })
let h3 = try SearchIndex.shared.search(notebookId: "nb1", query: "emperor penguins Antarctic", k: 5, db: db)
check("OpenBooks keep sources separate", !h3.contains { $0.text.contains("penguins") })
let cov = try SearchIndex.shared.coverage(notebookId: "nb1", maxChunks: 6, db: db)
check("coverage sampling", cov.count >= 2 && cov.count <= 6, "\(cov.count) passages")

let pdf = try await Extractor.extract(fileURL: pdfURL)
let pc = Chunker.chunk(pdf.units)
check("PDF extraction with page numbers", pdf.units.count >= 2 && pc.contains { $0.page > 1 }, "\(pdf.units.count) pages, \(pc.count) passages")

let ps = [
    PassageRef(label: "S1", sourceId: "a", sourceTitle: "Study", page: 2, text: key[1], citeAs: "(Rivera et al., 2025)"),
    PassageRef(label: "S2", sourceId: "a", sourceTitle: "Study", page: 3, text: key[2], citeAs: "(Rivera et al., 2025)"),
]
let raw1 = """
<answer>
Burnout scores fell by 12.4 percent among hybrid workers (Rivera et al., 2025) [S1]. Facilities spending dropped by 1.8 million dollars [S2]. The pilot also doubled employee salaries in every firm [S2]. Leaders should adopt hybrid work across all industries immediately and without further study.
</answer>
<evidence>
<cite id="S1">Mean burnout scores fell by 12.4 percent among employees who worked from home</cite>
<cite id="S2">Facilities spending dropped by 1.8 million dollars across the three firms</cite>
</evidence>
"""
let (a1, r1) = Verifier.verify(raw: raw1, passages: ps)
check("verifier: real quotes verified", r1.verified == 2 && r1.failed == 0, "\(r1.verified)/\(r1.total)")
check("verifier: invented claim flagged", r1.flagged.contains { $0.text.contains("salaries") })
check("verifier: uncited sentence flagged", r1.flagged.contains { $0.text.contains("Leaders should") })
check("verifier: real claims pass", !r1.flagged.contains { $0.text.contains("12.4") || $0.text.contains("1.8") })
check("clean copy removes markers", !Verifier.cleanText(a1).contains("[S"))

let raw2 = """
<answer>
Burnout scores fell by 20 percent [S1]. Spending dropped by 1.8 million dollars. [S2] Customer loyalty improved sharply [S7].
</answer>
<evidence>
<cite id="S1">burnout scores fell by 20 percent among all employees</cite>
<cite id="S2">Facilities spending dropped by 1.8 million dollars</cite>
</evidence>
"""
let (_, r2) = Verifier.verify(raw: raw2, passages: ps)
check("verifier: fabricated quote caught", r2.checks.contains { $0.label == "S1" && $0.status == .notFound })
check("verifier: wrong number caught", r2.flagged.contains { $0.issue.contains("20") })
check("verifier: marker after period attached", !r2.flagged.contains { $0.text.hasPrefix("Spending dropped") })
check("verifier: unknown passage caught", r2.labelStatus["S7"] == .unknownPassage)
let (_, r3) = Verifier.verify(raw: "<answer>\nThe sources in this OpenBook don't cover this. They do not discuss customer satisfaction scores.\n</answer>", passages: ps)
check("verifier: honest not-covered answer", r3.notCovered && r3.flagged.isEmpty)

let gemMD = "# Test Gem\n<!-- icon: wand.and.stars -->\n\nAlways answer in two paragraphs."
let g = Gem.parse(markdown: gemMD, fallbackName: "x")
check("gem markdown round trip", g.name == "Test Gem" && g.icon == "wand.and.stars" && g.instructions == "Always answer in two paragraphs.")
let sys = Prompts.chatSystem(outside: false, gems: [Gem(id: "g", name: g.name, icon: g.icon, instructions: g.instructions, created: Date())])
check("active gems reach the prompt", sys.contains("ACTIVE GEMS") && sys.contains("two paragraphs") && sys.contains("<evidence>"))

let author = """
The pilot was evaluated across three firms with respect to burnout, cost, and retention, which allowed the team to compare outcomes as well as implementation barriers within each site. For example, managers at the largest firm reported scheduling friction during the first quarter, while managers at the smaller firms reported almost none.
Likewise, the cost data were collected from facilities budgets rather than estimates, which strengthens the comparison between sites with respect to real savings. Therefore, it appears that the financial results are more reliable than the self-reported wellbeing results, which may reflect who chose to participate.
For example, employees with long commutes were more likely to volunteer, as well as more likely to report improvement, which complicates the interpretation of the burnout findings across all three firms.
"""
let am = Style.metrics(author)
check("style: sample matches itself", Style.score(draft: am, author: am).total >= 95)
let generic = "Moreover, this groundbreaking study delves into the multifaceted landscape of work. Furthermore, it highlights crucial insights. We leverage a novel paradigm. It is pivotal. Additionally, the results showcase profound synergies that pave the way forward in today's world."
let gs = Style.score(draft: Style.metrics(generic), author: am).total
check("style: generic AI text scores lower", gs < 70, "\(gs)")

let exportURL = tmp.appendingPathComponent("export.docx")
try DocxExporter.docx(title: "Draft", body: "First **bold** paragraph about burnout (Rivera et al., 2025).\n\n- a bullet point", references: ["Rivera. (2025). *Hybrid work*."]).write(to: exportURL)
let back = try await Extractor.extract(fileURL: exportURL)
let backText = back.units.map { $0.text }.joined()
check("Word export round trip", backText.contains("First bold paragraph") && backText.contains("References") && backText.contains("a bullet point"), String(backText.prefix(60)))

// Citations and references
var han = RefMeta()
han.type = "article"
han.authors = [RefPerson(family: "Han", given: "Shasha"), RefPerson(family: "Shanafelt", given: "Tait D."), RefPerson(family: "Goh", given: "Joel")]
han.year = "2019"
han.title = "Estimating the Attributable Cost of Physician Burnout in the United States"
han.container = "Annals of Internal Medicine"
han.volume = "170"
han.issue = "11"
han.pages = "784-790"
han.doi = "10.7326/M18-1422"
let apaRef = CiteFormatter.reference(han, style: .apa7)
check("APA 7 journal reference", apaRef == "Han, S., Shanafelt, T. D., & Goh, J. (2019). Estimating the attributable cost of physician burnout in the United States. *Annals of Internal Medicine, 170*(11), 784\u{2013}790. https://doi.org/10.7326/M18-1422", apaRef)
check("APA 7 in-text, 3+ authors", CiteFormatter.inText(han, style: .apa7) == "(Han et al., 2019)")
var yin = RefMeta()
yin.type = "book"
yin.authors = [RefPerson(family: "Yin", given: "Robert K.")]
yin.year = "2018"
yin.title = "Case Study Research and Applications: Design and Methods"
yin.edition = "6"
yin.publisher = "SAGE Publications"
let bookRef = CiteFormatter.reference(yin, style: .apa7)
check("APA 7 book reference", bookRef == "Yin, R. K. (2018). *Case study research and applications: Design and methods* (6th ed.). SAGE Publications.", bookRef)
check("APA 7 in-text, 1 author", CiteFormatter.inText(yin, style: .apa7) == "(Yin, 2018)")
check("MLA in-text", CiteFormatter.inText(yin, style: .mla9) == "(Yin)")
check("IEEE in-text", CiteFormatter.inText(han, style: .ieee, number: 2) == "[2]")
check("DOI detection", RefFinder.findDOI("Available at https://doi.org/10.7326/M18-1422.") == "10.7326/M18-1422")
check("ISBN detection", RefFinder.findISBN("ISBN 978-1-5063-3616-9 (pbk)") == "9781506336169")
let p = PassageRef(label: "S1", sourceId: "x", sourceTitle: "T", page: 3, text: "t", citeAs: "(Han et al., 2019)", number: 1)
check("write prompt uses chosen style", Prompts.writeSystem(master: nil, style: nil, gems: [], citeStyle: .apa7).contains("APA 7th edition") && Prompts.passageBlock([p]).contains("Cite as: (Han et al., 2019)"))

if ProcessInfo.processInfo.environment["OPENBOOK_NET_TESTS"] == "1" {
    let cr = await RefFinder.crossref(doi: "10.7326/M18-1422")
    check("network: Crossref DOI lookup", cr?.authors.count == 8 && cr?.year == "2019", cr.map { CiteFormatter.reference($0, style: .apa7) } ?? "nil")
    let gb = await RefFinder.book(isbn: "9781506336169")
    check("network: ISBN book lookup", gb?.title.lowercased().contains("case study") == true, gb.map { CiteFormatter.reference($0, style: .apa7) } ?? "nil")
    let byTitle = await RefFinder.lookup(doi: "", isbn: "", title: "Estimating the attributable cost of physician burnout in the United States", author: "Han")
    check("network: title lookup", byTitle?.doi.lowercased() == "10.7326/m18-1422", byTitle?.doi ?? "nil")
}

// Optional private smoke test: extra file paths passed on the command line are only extracted and counted.
for path in CommandLine.arguments.dropFirst() {
    let d = try await Extractor.extract(fileURL: URL(fileURLWithPath: path))
    check("local file: " + (path as NSString).lastPathComponent, d.words > 100, "\(d.words) words, \(Chunker.chunk(d.units).count) passages")
}

print(failures == 0 ? "\nALL TESTS PASSED" : "\n\(failures) TEST(S) FAILED")
try? FileManager.default.removeItem(at: tmp)
exit(failures == 0 ? 0 : 1)
