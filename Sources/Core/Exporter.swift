import Foundation

/// APA 7 student title page fields.
struct TitlePage: Codable, Hashable {
    var title: String = ""
    var author: String = ""
    var affiliation: String = ""
    var course: String = ""
    var instructor: String = ""
    var date: String = ""

    var isEmpty: Bool { [author, affiliation, course, instructor, date].allSatisfy { $0.trimmed.isEmpty } }
}

/// Builds an APA 7 student-paper Word document: Times New Roman 12, double spaced, 1-inch margins, page numbers at
/// the top right, optional title page, level-1 and level-2 headings, first-line indents, and a hanging-indent reference page.
/// Written as plain Office Open XML so Word and Google Docs keep the headings, page breaks, and page numbers.
enum DocxExporter {
    static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    /// Inline markdown (**bold**, *italic*) to Word runs.
    static func runs(_ text: String, bold: Bool = false) -> String {
        let parsed = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        var out = ""
        for run in parsed.runs {
            let s = String(parsed[run.range].characters)
            if s.isEmpty { continue }
            let intent = run.inlinePresentationIntent ?? []
            var rpr = ""
            if bold || intent.contains(.stronglyEmphasized) { rpr += "<w:b/>" }
            if intent.contains(.emphasized) { rpr += "<w:i/>" }
            out += "<w:r>" + (rpr.isEmpty ? "" : "<w:rPr>\(rpr)</w:rPr>") + "<w:t xml:space=\"preserve\">\(esc(s))</w:t></w:r>"
        }
        return out
    }

    static func p(_ content: String, style: String? = nil, align: String? = nil, firstLine: Int = 0, left: Int = 0, hanging: Int = 0, pageBreakBefore: Bool = false) -> String {
        var ppr = ""
        if let style { ppr += "<w:pStyle w:val=\"\(style)\"/>" }
        if pageBreakBefore { ppr += "<w:pageBreakBefore/>" }
        if firstLine > 0 || left > 0 || hanging > 0 {
            ppr += "<w:ind" + (left > 0 ? " w:left=\"\(left)\"" : "") + (firstLine > 0 ? " w:firstLine=\"\(firstLine)\"" : "") + (hanging > 0 ? " w:hanging=\"\(hanging)\"" : "") + "/>"
        }
        if let align { ppr += "<w:jc w:val=\"\(align)\"/>" }
        return "<w:p>" + (ppr.isEmpty ? "" : "<w:pPr>\(ppr)</w:pPr>") + content + "</w:p>"
    }

    static func bodyXML(title: String, body: String, references: [String], heading: String, titlePage: TitlePage?) -> String {
        var x = ""
        let t = title.trimmed
        var needBreak = false
        if let tp = titlePage, !tp.isEmpty {
            for _ in 0..<3 { x += p("") }
            x += p(runs(t.isEmpty ? "Untitled Paper" : t, bold: true), align: "center")
            x += p("")
            for line in [tp.author, tp.affiliation, tp.course, tp.instructor, tp.date] where !line.trimmed.isEmpty {
                x += p(runs(line.trimmed), align: "center")
            }
            needBreak = true
        }
        if !t.isEmpty {
            x += p(runs(t, bold: true), align: "center", pageBreakBefore: needBreak)
            needBreak = false
        }
        for raw in body.components(separatedBy: .newlines) {
            let line = raw.trimmed
            if line.isEmpty { continue }
            if line.hasPrefix("## ") || line.hasPrefix("### ") {
                x += p(runs(String(line.drop(while: { $0 == "#" })).trimmed, bold: true), style: "Heading2", pageBreakBefore: needBreak)
            } else if line.hasPrefix("#") {
                let h = String(line.drop(while: { $0 == "#" })).trimmed
                if !t.isEmpty && Verifier.norm(h) == Verifier.norm(t) { continue }
                x += p(runs(h, bold: true), style: "Heading1", align: "center", pageBreakBefore: needBreak)
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                x += p(runs("\u{2022}\t" + String(line.dropFirst(2))), left: 720, hanging: 360, pageBreakBefore: needBreak)
            } else {
                x += p(runs(line), firstLine: 720, pageBreakBefore: needBreak)
            }
            needBreak = false
        }
        if !references.isEmpty {
            x += p(runs(heading, bold: true), align: "center", pageBreakBefore: true)
            for r in references { x += p(runs(r), left: 720, hanging: 720) }
        }
        return x
    }

    static let contentTypes = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/header1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml"/></Types>
    """

    static let rootRels = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
    """

    static let docRels = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" Target="header1.xml"/></Relationships>
    """

    static let styles = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Times New Roman" w:hAnsi="Times New Roman" w:eastAsia="Times New Roman" w:cs="Times New Roman"/><w:sz w:val="24"/><w:szCs w:val="24"/><w:lang w:val="en-US"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:before="0" w:after="0" w:line="480" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style><w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:jc w:val="center"/><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:color w:val="000000"/><w:sz w:val="24"/></w:rPr></w:style><w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:outlineLvl w:val="1"/></w:pPr><w:rPr><w:b/><w:color w:val="000000"/><w:sz w:val="24"/></w:rPr></w:style><w:style w:type="paragraph" w:styleId="Header"><w:name w:val="header"/><w:basedOn w:val="Normal"/><w:pPr><w:spacing w:line="240" w:lineRule="auto"/></w:pPr></w:style></w:styles>
    """

    static let header = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:p><w:pPr><w:pStyle w:val="Header"/><w:jc w:val="right"/></w:pPr><w:fldSimple w:instr=" PAGE "><w:r><w:t>1</w:t></w:r></w:fldSimple></w:p></w:hdr>
    """

    static func document(_ body: String) -> String {
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><w:body>"
            + body
            + "<w:sectPr><w:headerReference w:type=\"default\" r:id=\"rId2\"/><w:pgSz w:w=\"12240\" w:h=\"15840\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"720\" w:footer=\"720\" w:gutter=\"0\"/></w:sectPr></w:body></w:document>"
    }

    static func docx(title: String, body: String, references: [String], heading: String = "References", titlePage: TitlePage? = nil) throws -> Data {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("openbook-docx-" + newID())
        let fm = FileManager.default
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir.appendingPathComponent("_rels"), withIntermediateDirectories: true)
        try fm.createDirectory(at: dir.appendingPathComponent("word/_rels"), withIntermediateDirectories: true)
        let files: [(String, String)] = [
            ("[Content_Types].xml", contentTypes),
            ("_rels/.rels", rootRels),
            ("word/_rels/document.xml.rels", docRels),
            ("word/styles.xml", styles),
            ("word/header1.xml", header),
            ("word/document.xml", document(bodyXML(title: title, body: body, references: references, heading: heading, titlePage: titlePage))),
        ]
        for (name, text) in files { try Data(text.utf8).write(to: dir.appendingPathComponent(name)) }
        let out = dir.appendingPathComponent("out.docx")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        proc.currentDirectoryURL = dir
        proc.arguments = ["-X", "-q", "-r", out.path, "[Content_Types].xml", "_rels", "word"]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { throw AppError("Couldn't build the Word file (zip failed).") }
        return try Data(contentsOf: out)
    }
}
