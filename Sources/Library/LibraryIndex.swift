import Foundation
import SQLite3

public struct LibraryIndexError: Error, CustomStringConvertible {
    public let description: String
}

/// The library's search index: one SQLite file (the system libsqlite3) with a full-text (FTS5)
/// table over title, tags, summary, recognised text and app name. It holds descriptions only,
/// never pixels, so each capture costs a few KB.
///
/// Thread-safe: every call takes one lock, and calls are short (one statement or one small
/// transaction), so callers can use it from any queue.
public final class LibraryIndex: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSLock()
    static let schemaVersion: Int32 = 1

    /// Opens (creating if needed) the index at `url`, or an in-memory index when `url` is nil.
    public init(url: URL?) throws {
        if let url {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let path = url?.path(percentEncoded: false) ?? ":memory:"
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory"
            sqlite3_close(db)
            db = nil
            throw LibraryIndexError(description: "Couldn't open the library index: \(message)")
        }
        try migrate()
    }

    deinit { sqlite3_close(db) }

    // MARK: Schema

    private func migrate() throws {
        try exec("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;")
        let version = try int("PRAGMA user_version")
        guard version < Self.schemaVersion else { return }
        try exec("""
            BEGIN;
            CREATE TABLE IF NOT EXISTS captures (
                id INTEGER PRIMARY KEY,
                path TEXT NOT NULL UNIQUE,
                kind TEXT NOT NULL,
                created REAL NOT NULL,
                width INTEGER NOT NULL DEFAULT 0,
                height INTEGER NOT NULL DEFAULT 0,
                app TEXT NOT NULL DEFAULT '',
                title TEXT NOT NULL DEFAULT '',
                summary TEXT NOT NULL DEFAULT '',
                tags TEXT NOT NULL DEFAULT '',
                text TEXT NOT NULL DEFAULT ''
            );
            CREATE INDEX IF NOT EXISTS captures_created ON captures(created DESC);
            CREATE VIRTUAL TABLE IF NOT EXISTS captures_fts USING fts5(
                title, tags, summary, text, app,
                content='captures', content_rowid='id',
                tokenize='unicode61 remove_diacritics 2'
            );
            CREATE TRIGGER IF NOT EXISTS captures_ai AFTER INSERT ON captures BEGIN
                INSERT INTO captures_fts(rowid, title, tags, summary, text, app)
                VALUES (new.id, new.title, new.tags, new.summary, new.text, new.app);
            END;
            CREATE TRIGGER IF NOT EXISTS captures_ad AFTER DELETE ON captures BEGIN
                INSERT INTO captures_fts(captures_fts, rowid, title, tags, summary, text, app)
                VALUES ('delete', old.id, old.title, old.tags, old.summary, old.text, old.app);
            END;
            CREATE TRIGGER IF NOT EXISTS captures_au AFTER UPDATE ON captures BEGIN
                INSERT INTO captures_fts(captures_fts, rowid, title, tags, summary, text, app)
                VALUES ('delete', old.id, old.title, old.tags, old.summary, old.text, old.app);
                INSERT INTO captures_fts(rowid, title, tags, summary, text, app)
                VALUES (new.id, new.title, new.tags, new.summary, new.text, new.app);
            END;
            PRAGMA user_version = \(Self.schemaVersion);
            COMMIT;
            """)
    }

    // MARK: Writing

    /// Adds the entry, or replaces the one with the same path.
    public func upsert(_ entry: LibraryEntry) throws {
        try locked {
            let sql = """
                INSERT INTO captures (path, kind, created, width, height, app, title, summary, tags, text)
                VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)
                ON CONFLICT(path) DO UPDATE SET kind = excluded.kind, created = excluded.created,
                    width = excluded.width, height = excluded.height, app = excluded.app,
                    title = excluded.title, summary = excluded.summary, tags = excluded.tags, text = excluded.text
                """
            try run(sql, [.text(entry.path), .text(entry.kind.rawValue), .real(entry.created.timeIntervalSince1970),
                          .int(entry.pixelWidth), .int(entry.pixelHeight), .text(entry.app ?? ""),
                          .text(entry.description.title), .text(entry.description.summary),
                          .text(entry.description.tags.joined(separator: " ")), .text(entry.description.text)])
        }
    }

    /// Removes the entry for `path`, if there is one.
    public func remove(path: String) throws {
        try locked { try run("DELETE FROM captures WHERE path = ?1", [.text(path)]) }
    }

    /// Moves an entry to a new path (after a rename), keeping its description.
    public func move(from old: String, to new: String) throws {
        try locked { try run("UPDATE captures SET path = ?2 WHERE path = ?1", [.text(old), .text(new)]) }
    }

    /// Removes every entry whose path `exists` says is gone. Returns how many went.
    @discardableResult
    public func prune(exists: (String) -> Bool) throws -> Int {
        try locked {
            let paths = try rows("SELECT path FROM captures", []) { String(cString: sqlite3_column_text($0, 0)) }
            let gone = paths.filter { !exists($0) }
            guard !gone.isEmpty else { return 0 }
            try exec("BEGIN")
            do {
                for path in gone { try run("DELETE FROM captures WHERE path = ?1", [.text(path)]) }
                try exec("COMMIT")
            } catch {
                try? exec("ROLLBACK")
                throw error
            }
            return gone.count
        }
    }

    // MARK: Reading

    public var count: Int {
        (try? locked { try int("SELECT count(*) FROM captures") }).map(Int.init) ?? 0
    }

    public func entry(path: String) throws -> LibraryEntry? {
        try locked {
            try rows("SELECT \(Self.columns) FROM captures WHERE path = ?1", [.text(path)], Self.decode).first
        }
    }

    /// Entries matching every word of `query` (each word also matches as a prefix: "set" finds
    /// "settings"), best match first: title counts most, then tags, app, summary and text.
    /// An empty query lists the newest first.
    public func search(_ query: String, kind: CaptureKind? = nil, limit: Int = 50) throws -> [LibraryEntry] {
        let match = Self.matchExpression(query)
        return try locked {
            var args: [Value] = []
            var sql: String
            if let match {
                sql = """
                    SELECT \(Self.qualifiedColumns)
                    FROM captures_fts JOIN captures c ON c.id = captures_fts.rowid
                    WHERE captures_fts MATCH ?1
                    """
                args.append(.text(match))
                if let kind {
                    sql += " AND c.kind = ?2"
                    args.append(.text(kind.rawValue))
                }
                // bm25 weights follow the FTS column order: title, tags, summary, text, app.
                sql += " ORDER BY bm25(captures_fts, 10.0, 5.0, 3.0, 1.0, 4.0), c.created DESC LIMIT \(max(1, limit))"
            } else {
                sql = "SELECT \(Self.columns) FROM captures"
                if let kind {
                    sql += " WHERE kind = ?1"
                    args.append(.text(kind.rawValue))
                }
                sql += " ORDER BY created DESC LIMIT \(max(1, limit))"
            }
            return try rows(sql, args, Self.decode)
        }
    }

    /// The FTS5 query for what the user typed. Each word is split where the index's tokenizer
    /// (unicode61) splits text, at anything but letters and digits, and its pieces become one
    /// quoted phrase matched as a prefix: "qr-code" finds the tag qr-code, "user@example.com" the
    /// address, and `-`, `:`, `"`, `*` and FTS keywords are plain text. Nil when there are no words.
    static func matchExpression(_ query: String) -> String? {
        let phrases = query.split(whereSeparator: \.isWhitespace).compactMap { word -> String? in
            let pieces = word.split(whereSeparator: { !($0.isLetter || $0.isNumber) })
            return pieces.isEmpty ? nil : "\"" + pieces.joined(separator: " ") + "\"*"
        }
        return phrases.isEmpty ? nil : phrases.joined(separator: " ")
    }

    private static let columns = "path, kind, created, width, height, app, title, summary, tags, text"
    private static let qualifiedColumns = "c.path, c.kind, c.created, c.width, c.height, c.app, c.title, c.summary, c.tags, c.text"

    private static func decode(_ stmt: OpaquePointer) -> LibraryEntry {
        func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
        let app = text(5)
        return LibraryEntry(
            path: text(0), kind: CaptureKind(rawValue: text(1)) ?? .screenshot,
            created: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2)),
            pixelWidth: Int(sqlite3_column_int64(stmt, 3)), pixelHeight: Int(sqlite3_column_int64(stmt, 4)),
            app: app.isEmpty ? nil : app,
            description: CaptureDescription(title: text(6), summary: text(7),
                                            tags: text(8).split(separator: " ").map(String.init), text: text(9)))
    }

    // MARK: SQLite plumbing

    enum Value {
        case text(String), int(Int), real(Double)
    }

    private func locked<T>(_ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        guard db != nil else { throw LibraryIndexError(description: "The library index is closed.") }
        return try body()
    }

    private func error(_ what: String) -> LibraryIndexError {
        LibraryIndexError(description: "\(what): \(String(cString: sqlite3_errmsg(db)))")
    }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error("Library index") }
    }

    private func prepare(_ sql: String, _ args: [Value]) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw error("Library query") }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, arg) in args.enumerated() {
            let index = Int32(i + 1)
            switch arg {
            case .text(let s): sqlite3_bind_text(stmt, index, s, -1, transient)
            case .int(let n): sqlite3_bind_int64(stmt, index, Int64(n))
            case .real(let d): sqlite3_bind_double(stmt, index, d)
            }
        }
        return stmt
    }

    private func run(_ sql: String, _ args: [Value]) throws {
        let stmt = try prepare(sql, args)
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw error("Library update") }
    }

    private func rows<T>(_ sql: String, _ args: [Value], _ decode: (OpaquePointer) -> T) throws -> [T] {
        let stmt = try prepare(sql, args)
        defer { sqlite3_finalize(stmt) }
        var out: [T] = []
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: out.append(decode(stmt))
            case SQLITE_DONE: return out
            default: throw error("Library query")
            }
        }
    }

    private func int(_ sql: String) throws -> Int32 {
        try rows(sql, []) { sqlite3_column_int($0, 0) }.first ?? 0
    }
}
