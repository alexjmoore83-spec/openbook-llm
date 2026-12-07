import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

enum DBValue {
    case int(Int64), double(Double), text(String), blob(Data), null

    var string: String? {
        switch self {
        case .text(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        default: return nil
        }
    }
    var int: Int64? {
        switch self {
        case .int(let i): return i
        case .double(let d): return Int64(d)
        case .text(let s): return Int64(s)
        default: return nil
        }
    }
    var double: Double? {
        switch self {
        case .double(let d): return d
        case .int(let i): return Double(i)
        case .text(let s): return Double(s)
        default: return nil
        }
    }
    var data: Data? { if case .blob(let d) = self { return d }; return nil }
}

typealias Row = [String: DBValue]

extension Dictionary where Key == String, Value == DBValue {
    func str(_ k: String) -> String { self[k]?.string ?? "" }
    func int(_ k: String) -> Int { Int(self[k]?.int ?? 0) }
    func bool(_ k: String) -> Bool { (self[k]?.int ?? 0) != 0 }
    func date(_ k: String) -> Date { Date(timeIntervalSince1970: self[k]?.double ?? 0) }
    func optStr(_ k: String) -> String? {
        if case .text(let s)? = self[k], !s.isEmpty { return s }
        return nil
    }
}

final class Database {
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()

    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(path, &db, flags, nil) != SQLITE_OK {
            throw AppError("Couldn't open the library database at \(path).")
        }
        try exec("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA busy_timeout=5000;")
    }

    deinit { sqlite3_close(db) }

    func exec(_ sql: String) throws {
        lock.lock(); defer { lock.unlock() }
        var err: UnsafeMutablePointer<CChar>? = nil
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "unknown error"
            sqlite3_free(err)
            throw AppError("Database error: \(msg)")
        }
    }

    private func lastError() -> AppError {
        AppError("Database error: " + String(cString: sqlite3_errmsg(db)))
    }

    private func prepare(_ sql: String, _ params: [DBValue]) throws -> OpaquePointer {
        var stmt: OpaquePointer? = nil
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { throw lastError() }
        for (i, p) in params.enumerated() {
            let idx = Int32(i + 1)
            switch p {
            case .int(let v): sqlite3_bind_int64(s, idx, v)
            case .double(let v): sqlite3_bind_double(s, idx, v)
            case .text(let v): sqlite3_bind_text(s, idx, v, -1, sqliteTransient)
            case .blob(let v):
                _ = v.withUnsafeBytes { buf in
                    sqlite3_bind_blob(s, idx, buf.baseAddress, Int32(v.count), sqliteTransient)
                }
            case .null: sqlite3_bind_null(s, idx)
            }
        }
        return s
    }

    @discardableResult
    func run(_ sql: String, _ params: [DBValue] = []) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        let s = try prepare(sql, params)
        defer { sqlite3_finalize(s) }
        let rc = sqlite3_step(s)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else { throw lastError() }
        return sqlite3_last_insert_rowid(db)
    }

    func query(_ sql: String, _ params: [DBValue] = []) throws -> [Row] {
        lock.lock(); defer { lock.unlock() }
        let s = try prepare(sql, params)
        defer { sqlite3_finalize(s) }
        var rows: [Row] = []
        while true {
            let rc = sqlite3_step(s)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw lastError() }
            var row: Row = [:]
            for c in 0..<sqlite3_column_count(s) {
                let name = String(cString: sqlite3_column_name(s, c))
                switch sqlite3_column_type(s, c) {
                case SQLITE_INTEGER: row[name] = .int(sqlite3_column_int64(s, c))
                case SQLITE_FLOAT: row[name] = .double(sqlite3_column_double(s, c))
                case SQLITE_TEXT:
                    if let t = sqlite3_column_text(s, c) { row[name] = .text(String(cString: t)) } else { row[name] = .text("") }
                case SQLITE_BLOB:
                    let n = Int(sqlite3_column_bytes(s, c))
                    if let p = sqlite3_column_blob(s, c), n > 0 { row[name] = .blob(Data(bytes: p, count: n)) } else { row[name] = .blob(Data()) }
                default: row[name] = .null
                }
            }
            rows.append(row)
        }
        return rows
    }

    func transaction(_ body: () throws -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        try exec("BEGIN IMMEDIATE")
        do {
            try body()
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    static let schema = """
    CREATE TABLE IF NOT EXISTS notebooks(id TEXT PRIMARY KEY, name TEXT NOT NULL, about TEXT NOT NULL DEFAULT '', color INTEGER NOT NULL DEFAULT 0, symbol TEXT NOT NULL DEFAULT 'book.closed.fill', created REAL NOT NULL, updated REAL NOT NULL DEFAULT 0, provider_id TEXT, model TEXT NOT NULL DEFAULT '', thinking TEXT NOT NULL DEFAULT 'off', outside INTEGER NOT NULL DEFAULT 0);
    CREATE TABLE IF NOT EXISTS sources(id TEXT PRIMARY KEY, notebook_id TEXT NOT NULL, title TEXT NOT NULL, kind TEXT NOT NULL, origin TEXT NOT NULL DEFAULT '', added REAL NOT NULL, words INTEGER NOT NULL DEFAULT 0, enabled INTEGER NOT NULL DEFAULT 1, authors TEXT NOT NULL DEFAULT '', year TEXT NOT NULL DEFAULT '', doi TEXT NOT NULL DEFAULT '');
    CREATE INDEX IF NOT EXISTS sources_nb ON sources(notebook_id);
    CREATE TABLE IF NOT EXISTS chunks(id INTEGER PRIMARY KEY AUTOINCREMENT, source_id TEXT NOT NULL, notebook_id TEXT NOT NULL, ord INTEGER NOT NULL, page INTEGER NOT NULL DEFAULT 0, text TEXT NOT NULL, emb BLOB);
    CREATE INDEX IF NOT EXISTS chunks_nb ON chunks(notebook_id);
    CREATE INDEX IF NOT EXISTS chunks_src ON chunks(source_id);
    CREATE TABLE IF NOT EXISTS chats(id TEXT PRIMARY KEY, notebook_id TEXT NOT NULL, title TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL);
    CREATE INDEX IF NOT EXISTS chats_nb ON chats(notebook_id, updated);
    CREATE TABLE IF NOT EXISTS messages(id TEXT PRIMARY KEY, notebook_id TEXT NOT NULL, chat_id TEXT NOT NULL, role TEXT NOT NULL, content TEXT NOT NULL, created REAL NOT NULL, meta TEXT);
    CREATE INDEX IF NOT EXISTS messages_chat ON messages(chat_id, created);
    CREATE TABLE IF NOT EXISTS notes(id TEXT PRIMARY KEY, notebook_id TEXT NOT NULL, title TEXT NOT NULL, content TEXT NOT NULL, created REAL NOT NULL);
    CREATE TABLE IF NOT EXISTS style_samples(id TEXT PRIMARY KEY, title TEXT NOT NULL, text TEXT NOT NULL, added REAL NOT NULL);
    CREATE TABLE IF NOT EXISTS providers(id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL, base_url TEXT NOT NULL, model TEXT NOT NULL DEFAULT '', models TEXT NOT NULL DEFAULT '[]', sort INTEGER NOT NULL DEFAULT 0, builtin INTEGER NOT NULL DEFAULT 0);
    CREATE TABLE IF NOT EXISTS gems(id TEXT PRIMARY KEY, name TEXT NOT NULL, icon TEXT NOT NULL DEFAULT 'sparkles', instructions TEXT NOT NULL, created REAL NOT NULL);
    CREATE TABLE IF NOT EXISTS notebook_gems(notebook_id TEXT NOT NULL, gem_id TEXT NOT NULL, PRIMARY KEY(notebook_id, gem_id));
    CREATE TABLE IF NOT EXISTS kv(k TEXT PRIMARY KEY, v TEXT NOT NULL);
    """
}
