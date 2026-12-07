import AppKit

/// Builds an APA-style Word document (Times New Roman 12, double spaced, first-line indents, hanging-indent references).
enum DocxExporter {
    static func font(_ size: CGFloat, bold: Bool = false, italic: Bool = false) -> NSFont {
        var f = NSFont(name: "Times New Roman", size: size) ?? NSFont.systemFont(ofSize: size)
        if bold { f = NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) }
        if italic { f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }
        return f
    }

    static func para(first: CGFloat, head: CGFloat = 0, align: NSTextAlignment = .natural) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineHeightMultiple = 2.0
        p.firstLineHeadIndent = first
        p.headIndent = head
        p.alignment = align
        return p
    }

    static func inline(_ text: String, style: NSParagraphStyle) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let parsed = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        for run in parsed.runs {
            let s = String(parsed[run.range].characters)
            let intent = run.inlinePresentationIntent ?? []
            out.append(NSAttributedString(string: s, attributes: [
                .font: font(12, bold: intent.contains(.stronglyEmphasized), italic: intent.contains(.emphasized)),
                .paragraphStyle: style,
            ]))
        }
        return out
    }

    static func newline(_ style: NSParagraphStyle) -> NSAttributedString {
        NSAttributedString(string: "\n", attributes: [.font: font(12), .paragraphStyle: style])
    }

    static func attributed(title: String, body: String, references: [String], heading: String = "References") -> NSAttributedString {
        let doc = NSMutableAttributedString()
        let centered = para(first: 0, align: .center)
        let t = title.trimmed
        if !t.isEmpty {
            doc.append(NSAttributedString(string: t, attributes: [.font: font(12, bold: true), .paragraphStyle: centered]))
            doc.append(newline(centered))
        }
        for raw in body.components(separatedBy: .newlines) {
            let line = raw.trimmed
            if line.isEmpty { continue }
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                let style = para(first: 18, head: 36)
                doc.append(inline("\u{2022}\t" + String(line.dropFirst(2)), style: style))
                doc.append(newline(style))
            } else if line.hasPrefix("#") {
                let h = String(line.drop(while: { $0 == "#" })).trimmed
                doc.append(NSAttributedString(string: h, attributes: [.font: font(12, bold: true), .paragraphStyle: centered]))
                doc.append(newline(centered))
            } else {
                let style = para(first: 36)
                doc.append(inline(line, style: style))
                doc.append(newline(style))
            }
        }
        if !references.isEmpty {
            doc.append(NSAttributedString(string: heading, attributes: [.font: font(12, bold: true), .paragraphStyle: centered]))
            doc.append(newline(centered))
            let hanging = para(first: 0, head: 36)
            for r in references {
                doc.append(inline(r, style: hanging))
                doc.append(newline(hanging))
            }
        }
        return doc
    }

    static func docx(title: String, body: String, references: [String], heading: String = "References") throws -> Data {
        let a = attributed(title: title, body: body, references: references, heading: heading)
        return try a.data(from: NSRange(location: 0, length: a.length),
                          documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
    }
}
