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
check("APA sentence case: hyphen and ordinary title words", CiteFormatter.sentenceCase("Competency-Based Impact of a Statewide Public Health Leadership Training Program") == "Competency-based impact of a statewide public health leadership training program", CiteFormatter.sentenceCase("Competency-Based Impact of a Statewide Public Health Leadership Training Program"))
check("APA sentence case keeps places", CiteFormatter.sentenceCase("Evaluation Findings From a Public Health Management Training Program in Cambodia").hasSuffix("in Cambodia"), CiteFormatter.sentenceCase("Evaluation Findings From a Public Health Management Training Program in Cambodia"))
check("institutional author records detected", Discover.looksInstitutional([RefPerson(family: "Libraries", given: "T. U. O. N. C. A. C. H. U.")]) && !Discover.looksInstitutional([RefPerson(family: "Wright", given: "Kathleen")]))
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

// Long assignments: named works must reach the model even when a large book dominates the general wording
try db.run("INSERT INTO notebooks(id,name,created,updated,outside) VALUES('nb3','Assignment',0,0,0)")
let hb = newID()
try db.run("INSERT INTO sources(id,notebook_id,title,kind,origin,added,words,enabled) VALUES(?,?,?,?,?,?,?,1)", [.text(hb), .text("nb3"), .text("Handbook"), .text("pdf"), .text(""), .double(1), .int(60000)])
for i in 0..<120 {
    let t = "Program evaluation and policy analysis require clear evaluation questions, logic models, stakeholder engagement, sampling plans, and statistical methods. Evaluators judge the evidence for program effects and report findings to decision makers. Section \(i) discusses evaluation design and policy analysis frameworks in practice."
    try db.run("INSERT INTO chunks(source_id,notebook_id,ord,page,text,emb) VALUES(?,?,?,?,?,?)", [.text(hb), .text("nb3"), .int(Int64(i)), .int(Int64(i / 3 + 1)), .text(t), .null])
}
let rd = newID()
try db.run("INSERT INTO sources(id,notebook_id,title,kind,origin,added,words,enabled) VALUES(?,?,?,?,?,?,?,1)", [.text(rd), .text("nb3"), .text("Course reader"), .text("pdf"), .text(""), .double(2), .int(9000)])
let reader = [
    "Unrelated reading about municipal budgeting and capital planning in mid-sized cities.",
    "Hawley, S. R., and colleagues (2011). Evaluation of the Kansas Public Health Leadership Institute.",
    "The Kansas Public Health Leadership Institute enrolled 94 public health professionals in a year-long program built on a leadership competency framework.",
    "Participants completed pre and post assessments; paired t tests showed gains in collaborative leadership competencies.",
    "Another unrelated reading about transit ridership forecasting.",
]
for (i, t) in reader.enumerated() {
    try db.run("INSERT INTO chunks(source_id,notebook_id,ord,page,text,emb) VALUES(?,?,?,?,?,?)", [.text(rd), .text("nb3"), .int(Int64(i)), .int(Int64(i + 1)), .text(t), .null])
}
let task = """
Paper 1: Policy Analysis. Evaluative Study Analysis. Write a 300-word paper analyzing the evaluative study by Hawley et al. (2011) on the Kansas Public Health Leadership Institute. Describe the problem, the program evaluation frameworks, the sample, the intervention, and the statistical methods. Use APA 7th edition style with in-text citations and a reference list. Follow the policy analysis rubric and evaluation criteria.
"""
let terms = SearchIndex.candidateTerms(task)
check("finds named works in a task", terms.contains("Hawley") && terms.contains(where: { $0.contains("Kansas Public Health Leadership Institute") }), terms.joined(separator: " | "))
let plain = try SearchIndex.shared.search(notebookId: "nb3", query: task, k: 12, db: db)
let smart = try SearchIndex.shared.smartSearch(notebookId: "nb3", query: task, focusText: task, k: 40, maxChars: 60_000, db: db)
let smartIds = Set(smart.map { $0.id })
let readerHits = smart.filter { $0.sourceId == rd }
check("smart retrieval brings in the named article", readerHits.contains { $0.text.contains("94 public health professionals") } && readerHits.contains { $0.text.contains("paired t tests") },
      "plain search reader hits: \(plain.filter { $0.sourceId == rd }.count), smart: \(readerHits.count)")
check("smart retrieval keeps the large book too", smart.contains { $0.sourceId == hb })
check("smart retrieval stays within budget", smart.reduce(0) { $0 + $1.text.count } <= 64_000 && smartIds.count == smart.count)

let cited = Verifier.citedWorks("The institute improved skills (Hawley et al., 2011). Smith and Jones (2019) disagree, as do others (Lee, 2020; Park & Kim, 2018).")
check("finds author-date citations in a draft", cited.contains { $0.surname == "Hawley" && $0.year == "2011" } && cited.contains { $0.surname == "Smith" && $0.year == "2019" } && cited.contains { $0.surname == "Lee" } && cited.contains { $0.surname == "Park" },
      cited.map { "\($0.surname) \($0.year)" }.joined(separator: ", "))
let unknown = PassageRef(label: "S1", sourceId: "x", sourceTitle: "Course reader", page: 2, text: "t", citeAs: nil)
check("unreferenced sources ask for the printed author or [CITE NEEDED]", Prompts.passageBlock([unknown]).contains("[CITE NEEDED]"))
check("assignment instructions reach the writer", Prompts.writeUser(task: "Write", words: 300, passages: [unknown], assignment: "Rubric: address the sample.").contains("ASSIGNMENT INSTRUCTIONS AND RUBRIC"))
check("chat writes partial drafts instead of refusing", Prompts.chatSystem(outside: false).contains("leave it out rather than invent it") && Prompts.chatSystem(outside: false).contains("<notes>"))

// Finding sources online (offline checks with recorded index records)
let inv: [String: Any] = ["Leadership": [0], "training": [1], "improves": [2], "competencies": [3], "and": [4], "public": [5], "health": [6]]
check("OpenAlex abstract rebuilt in order", Discover.abstract(fromInverted: inv) == "Leadership training improves competencies and public health")
let oaRecord: [String: Any] = [
    "display_name": "Evaluating the Effectiveness of Public Health Leadership Training: The NEPHLI Experience",
    "doi": "https://doi.org/10.2105/AJPH.94.7.1245", "publication_year": 2004, "type": "article", "cited_by_count": 51,
    "authorships": [["author": ["display_name": "Elaine Saleh"]], ["author": ["display_name": "Karl Umble"]]],
    "primary_location": ["source": ["display_name": "American Journal of Public Health"], "landing_page_url": "https://doi.org/10.2105/ajph.94.7.1245"],
    "biblio": ["volume": "94", "issue": "7", "first_page": "1245", "last_page": "1249"],
    "ids": ["pmcid": "https://www.ncbi.nlm.nih.gov/pmc/articles/1448428"],
    "locations": [["is_oa": true, "pdf_url": NSNull(), "landing_page_url": "https://pmc.ncbi.nlm.nih.gov/articles/PMC1448428/"]],
    "abstract_inverted_index": inv,
]
let fw = Discover.parseOpenAlex(oaRecord)
check("OpenAlex record parsed", fw?.ref.doi == "10.2105/ajph.94.7.1245" && fw?.pmcid == "PMC1448428" && fw?.ref.container == "American Journal of Public Health" && fw?.ref.pages == "1245-1249" && fw?.ref.authors.first?.family == "Saleh",
      "\(fw?.ref.doi ?? "nil") \(fw?.pmcid ?? "") \(fw?.ref.pages ?? "")")
var dup = fw!
dup.pmcid = ""
dup.abstract = String(repeating: "Longer abstract words here. ", count: 20)
var junk = fw!
junk.key = "10.1/erratum"
junk.ref.title = "Erratum to: leadership training"
var have = fw!
have.key = "10.9/already"
have.ref.title = "A study already in the notebook"
let ranked = Discover.rank([[fw!, have], [dup]], task: "public health leadership training evaluation", excludeKeys: ["10.9/already"], excludeTitles: [])
check("found works merged, deduplicated, and existing ones skipped", ranked.count == 1 && ranked[0].pmcid == "PMC1448428" && ranked[0].abstract.wordCount > 40, "\(ranked.count)")
check("junk titles skipped", Discover.isJunkTitle("Erratum to: leadership training") && !Discover.isJunkTitle(fw!.ref.title))
let jats = "<article><front><abstract><p>Short abstract &amp; aims.</p></abstract></front><body><sec><title>Methods</title><p>We surveyed 94 staff <xref ref-type=\"bibr\" rid=\"r1\">[1]</xref>.</p><table><tr><td>99</td></tr></table></sec></body><back><ref-list><ref>Smith 2001</ref></ref-list></back></article>"
let jt = Discover.jatsText(jats) ?? ""
check("PubMed Central XML to text", jt.contains("Abstract. Short abstract & aims.") && jt.contains("Methods") && jt.contains("We surveyed 94 staff.") && !jt.contains("99") && !jt.contains("Smith 2001"), jt)
let tpText = "PUBLIC POLICY Origins, Practice, and Analysis Kimberly Martin | Keith E. Lee Jr | John Powell Hall Published by: University of North Georgia Press ISBN: 978-1-940771-83-0"
let tpRef = RefFinder.verifiedTitlePageRef(["type": "book", "title": "Public Policy: Origins, Practice, and Analysis", "authors": "Martin, Kimberly; Lee, Keith E., Jr.; Hall, John Powell; Smith, Invented", "year": "2019", "publisher": "University of North Georgia Press", "isbn": "9781940771830"], text: tpText)
check("title-page reference keeps only what is printed", tpRef?.authors.map { $0.family } == ["Martin", "Lee", "Hall"] && tpRef?.year == "" && tpRef?.publisher == "University of North Georgia Press" && tpRef?.isbn == "9781940771830", "\(tpRef?.authors.map { $0.family } ?? []) year '\(tpRef?.year ?? "nil")'")
check("title-page reference rejects a title not on the page", RefFinder.verifiedTitlePageRef(["title": "Advanced Quantum Gardening"], text: tpText) == nil)
check("HTML codes removed from references", { var m = RefMeta(); m.type = "article"; m.title = "Policy"; m.authors = [RefPerson(family: "Gilson", given: "Lucy")]; m.year = "2016"; m.container = "Health Systems &amp; Reform"; return CiteFormatter.reference(m, style: .apa7) }().contains("Health Systems & Reform"))
check("chat answers use APA in-text citations", Prompts.chatSystem(outside: false, citeStyle: .apa7).contains("Never use a passage marker alone"))
check("chat requests for outside sources are recognized", Discover.asksForSources("find ouside sources out there in the internet to fill gaps") && Discover.asksForSources("Add 3 more references please") && !Discover.asksForSources("What does chapter 2 say about agenda setting?"))
check("search queries from a model reply", Discover.parseQueries("1. public health leadership training\n- competency based evaluation\nQueries:\n\"Kansas Public Health Leadership Institute\"") == ["public health leadership training", "competency based evaluation", "Kansas Public Health Leadership Institute"])
let lq = Discover.localQueries(task: task, assignment: "")
check("search queries without a model", lq.contains(where: { $0.contains("Kansas Public Health Leadership Institute") }) && lq.count >= 2, lq.joined(separator: " | "))
let ap = PassageRef(label: "S1", sourceId: "x", sourceTitle: "Hawley", page: 0, text: "Abstract. ...", citeAs: "(Hawley et al., 2011)", number: 1, abstractOnly: true)
check("abstract-only passages are labeled for the writer", Prompts.passageBlock([ap]).contains("ABSTRACT ONLY") && Prompts.writeSystem(master: nil, style: nil).contains("ABSTRACT ONLY hold only"))

// APA Word export with a title page
let tpDoc = try DocxExporter.docx(title: "Evaluating a Leadership Institute", body: "Intro paragraph (Hawley et al., 2011).\n\n# Problem Identification\n\nBody text.", references: ["Hawley, S. R. (2011). *Title*."],
                                  titlePage: TitlePage(title: "Evaluating a Leadership Institute", author: "Alex Moore", affiliation: "University", course: "DEL 904", instructor: "Dr. X", date: "December 13, 2026"))
let tpURL = tmp.appendingPathComponent("tp.docx")
try tpDoc.write(to: tpURL)
let unz = Process()
unz.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
unz.arguments = ["-p", tpURL.path, "word/document.xml"]
let pipe = Pipe()
unz.standardOutput = pipe
try unz.run()
let docXML = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
unz.waitUntilExit()
check("APA export: title page, page break, heading style, page numbers", docXML.contains("Alex Moore") && docXML.contains("<w:pageBreakBefore/>") && docXML.contains("Heading1") && docXML.contains("headerReference"))
let tpBack = try await Extractor.extract(fileURL: tpURL)
check("APA export opens as a Word document", tpBack.units.map { $0.text }.joined().contains("Problem Identification"))

if ProcessInfo.processInfo.environment["OPENBOOK_NET_TESTS"] == "1" {
    let lists = await Discover.searchAll(["public health leadership training evaluation"], rows: 8, apiKey: nil)
    let found = Discover.rank(lists, task: "public health leadership training evaluation", excludeKeys: [], excludeTitles: [])
    check("network: finds published works", found.count >= 3, found.prefix(3).map { $0.ref.title }.joined(separator: " | "))
    let hw = await Discover.findNamed(surname: "Hawley", year: "2011", context: task, apiKey: nil)
    check("network: finds the assigned article", hw?.ref.doi == "10.1177/1524839909349163" && (hw?.abstract.contains("Wilcoxon") ?? false), hw.map { "\($0.ref.doi) abstract \($0.abstract.wordCount) words" } ?? "nil")
    let wa = await Discover.authorsFor(doi: "10.2105/ajph.90.8.1202", title: "Competency development in public health leadership", apiKey: nil)
    check("network: repairs a record with institutional authors", wa?.first?.family == "Wright", wa?.map { $0.family }.joined(separator: ", ") ?? "nil")
    var fullRead: FetchedWork? = nil
    var tried: [String] = []
    for w in found.filter({ $0.fullTextLikely }).prefix(6) {
        tried.append(w.pmcid.isEmpty ? "pdf" : w.pmcid)
        if let got = await Discover.read(w), got.fullText { fullRead = got; break }
    }
    check("network: reads open-access full text", (fullRead?.doc.words ?? 0) > 1000, "\(fullRead?.doc.kind ?? "none") \(fullRead?.doc.words ?? 0) words; tried \(tried.joined(separator: ","))")
}

// Local-only check against a real library (never in the repository): OPENBOOK_RETRIEVAL_DB, OPENBOOK_RETRIEVAL_NB, OPENBOOK_RETRIEVAL_QUERY_FILE
let envR = ProcessInfo.processInfo.environment
if let rdb = envR["OPENBOOK_RETRIEVAL_DB"], let rnb = envR["OPENBOOK_RETRIEVAL_NB"], let qf = envR["OPENBOOK_RETRIEVAL_QUERY_FILE"] {
    let real = try Database(path: rdb)
    let q = try String(contentsOfFile: qf, encoding: .utf8)
    let base = try SearchIndex.shared.search(notebookId: rnb, query: q, k: 12, db: real)
    let got = try SearchIndex.shared.smartSearch(notebookId: rnb, query: q, focusText: q, k: 70, maxChars: 90_000, db: real)
    let titles = try real.query("SELECT id, title FROM sources WHERE notebook_id=?", [.text(rnb)])
    var name: [String: String] = [:]
    for t in titles { name[t.str("id")] = t.str("title") }
    func summary(_ list: [IndexedChunk]) -> String {
        var counts: [String: Int] = [:]
        for c in list { counts[name[c.sourceId] ?? c.sourceId, default: 0] += 1 }
        return counts.map { "\($0.key): \($0.value)" }.sorted().joined(separator: ", ")
    }
    print("      terms: " + SearchIndex.candidateTerms(q).prefix(12).joined(separator: " | "))
    print("      old search: " + summary(base) + " | mentions Kansas: \(base.filter { $0.text.lowercased().contains("kansas") }.count)")
    print("      new search: " + summary(got) + " | mentions Kansas: \(got.filter { $0.text.lowercased().contains("kansas") }.count) | chars \(got.reduce(0) { $0 + $1.text.count })")
}

// Optional private smoke test: extra file paths passed on the command line are only extracted and counted.
for path in CommandLine.arguments.dropFirst() {
    let d = try await Extractor.extract(fileURL: URL(fileURLWithPath: path))
    check("local file: " + (path as NSString).lastPathComponent, d.words > 100, "\(d.words) words, \(Chunker.chunk(d.units).count) passages")
}

print(failures == 0 ? "\nALL TESTS PASSED" : "\n\(failures) TEST(S) FAILED")
try? FileManager.default.removeItem(at: tmp)
exit(failures == 0 ? 0 : 1)
