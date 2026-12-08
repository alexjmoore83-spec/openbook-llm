import Foundation

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

func newID() -> String { UUID().uuidString.lowercased() }

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    var wordCount: Int { split(whereSeparator: { $0.isWhitespace }).count }

    func replacingRegex(_ pattern: String, with template: String, options: NSRegularExpression.Options = []) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return self }
        return re.stringByReplacingMatches(in: self, range: NSRange(startIndex..., in: self), withTemplate: template)
    }

    func regexGroups(_ pattern: String, options: NSRegularExpression.Options = []) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let ns = self as NSString
        return re.matches(in: self, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i -> String in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
        }
    }
}

extension Array where Element == Float {
    var data: Data { withUnsafeBufferPointer { Data(buffer: $0) } }
    static func from(_ data: Data) -> [Float] {
        var out = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
        _ = out.withUnsafeMutableBufferPointer { data.copyBytes(to: $0) }
        return out
    }
}

enum JSON {
    static func encode<T: Encodable>(_ value: T) -> String? {
        guard let d = try? JSONEncoder().encode(value) else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func decode<T: Decodable>(_ type: T.Type, _ string: String?) -> T? {
        guard let string, let d = string.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: d)
    }
}

enum LibraryPaths {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // OPENBOOK_LIBRARY_DIR points test runs at a copy of a library instead of the real one.
        let override = ProcessInfo.processInfo.environment["OPENBOOK_LIBRARY_DIR"] ?? ""
        let dir = override.isEmpty ? base.appendingPathComponent("OpenBook LLM", isDirectory: true) : URL(fileURLWithPath: override, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir.appendingPathComponent("files", isDirectory: true), withIntermediateDirectories: true)
        return dir
    }
    static var database: URL { root.appendingPathComponent("library.sqlite") }
    static var files: URL { root.appendingPathComponent("files", isDirectory: true) }
}

func runProcess(_ path: String, _ args: [String]) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let err = Pipe()
    p.standardError = err
    p.standardOutput = FileHandle.nullDevice
    try p.run()
    p.waitUntilExit()
    if p.terminationStatus != 0 {
        let msg = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        throw AppError("\((path as NSString).lastPathComponent) failed: \(msg.trimmed)")
    }
}
