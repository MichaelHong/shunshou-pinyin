import Foundation
import SQLite3

struct RememberedWord: Identifiable {
    let input: String
    let text: String
    let count: Int
    let lastUsed: Double
    let custom: Bool
    let corrections: Int
    let joins: Int
    let characterSelections: Int
    var id: String { input + "\t" + text }

    func boost(at time: Double) -> Double {
        if custom { return 15 + min(3, log2(1 + Double(count))) }
        let recency = max(0, 1 - max(0, time - lastUsed) / (30 * 86_400))
        let correctionBoost = corrections == 0 ? 0 : 5.5 + min(3, log2(Double(corrections)))
        let joinBoost = joins < 2 ? 0 : 5.9 + min(2.5, log2(Double(joins)))
        let characterBoost = characterSelections == 0 ? 0 : 7 + min(2, log2(Double(characterSelections)))
        return min(8, 1.7 * log2(1 + Double(count))) + 0.55 * recency + max(correctionBoost, joinBoost, characterBoost)
    }
}

final class WordStore {
    private let db: OpaquePointer
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private let lock = NSRecursiveLock()

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Shunshou Pinyin", isDirectory: true)
    }

    init(path: String) throws {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let handle else {
            sqlite3_close(handle)
            throw StoreError.database
        }
        db = handle
        sqlite3_busy_timeout(db, 1200)
        try execute("PRAGMA journal_mode = WAL")
        try execute("PRAGMA secure_delete = ON")
        try execute("""
            CREATE TABLE IF NOT EXISTS profiles (
                name TEXT PRIMARY KEY,
                learning TEXT NOT NULL DEFAULT '1'
            );
            INSERT OR IGNORE INTO profiles (name) VALUES ('我的词库');
            CREATE TABLE IF NOT EXISTS preferences (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS words (
                profile TEXT NOT NULL, input TEXT NOT NULL, text TEXT NOT NULL,
                uses INTEGER NOT NULL, last_used REAL NOT NULL,
                custom INTEGER NOT NULL DEFAULT 0, corrections INTEGER NOT NULL DEFAULT 0,
                joins INTEGER NOT NULL DEFAULT 0, character_selections INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (profile, input, text)
            );
            CREATE INDEX IF NOT EXISTS words_configured_profile ON words(profile) WHERE custom = 1;
            CREATE TABLE IF NOT EXISTS diagnostics (
                slot INTEGER PRIMARY KEY CHECK (slot = 1),
                token TEXT NOT NULL, expires REAL NOT NULL, counts TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS pairs (
                profile TEXT NOT NULL, previous TEXT NOT NULL, next TEXT NOT NULL,
                uses INTEGER NOT NULL, last_used REAL NOT NULL,
                PRIMARY KEY (profile, previous, next)
            );
            """)
        try migrateWords()
        try execute("""
            CREATE INDEX IF NOT EXISTS words_pending_joins ON words(profile, last_used)
            WHERE uses=0 AND custom=0 AND corrections=0 AND joins=1
            """)
    }

    private func migrateWords() throws {
        let addedColumns = ["corrections", "joins", "character_selections"]
        func columns() -> Set<String> {
            Set(query("PRAGMA table_info(words)", []) { Self.string($0, 1) })
        }
        guard !columns().isSuperset(of: addedColumns) else { return }
        try transaction {
            let existing = columns()
            for column in addedColumns where !existing.contains(column) {
                try execute("ALTER TABLE words ADD COLUMN \(column) INTEGER NOT NULL DEFAULT 0")
            }
        }
    }

    deinit { sqlite3_close(db) }

    enum StoreError: LocalizedError {
        case database
        var errorDescription: String? { "个人词库暂时无法读写。" }
    }

    static func local() throws -> WordStore {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return try WordStore(path: directory.appendingPathComponent("profiles.sqlite3").path)
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw StoreError.database }
    }

    private func withStatement<T>(_ sql: String, _ arguments: [String], _ body: (OpaquePointer) throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw StoreError.database
        }
        defer { sqlite3_finalize(statement) }
        for (index, value) in arguments.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, Self.transient) == SQLITE_OK else {
                throw StoreError.database
            }
        }
        return try body(statement)
    }

    private func change(_ sql: String, _ arguments: [String]) throws {
        try withStatement(sql, arguments) { statement in
            guard sqlite3_step(statement) == SQLITE_DONE else { throw StoreError.database }
        }
    }

    private func query<T>(_ sql: String, _ arguments: [String], _ row: (OpaquePointer) -> T) -> [T] {
        (try? withStatement(sql, arguments) { statement in
            var result: [T] = []
            var status = sqlite3_step(statement)
            while status == SQLITE_ROW {
                result.append(row(statement))
                status = sqlite3_step(statement)
            }
            guard status == SQLITE_DONE else { throw StoreError.database }
            return result
        }) ?? []
    }

    private func transaction(_ body: () throws -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private static func string(_ statement: OpaquePointer, _ index: Int32) -> String {
        guard let value = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: value)
    }

    private static func word(_ statement: OpaquePointer) -> RememberedWord {
        RememberedWord(input: string(statement, 0), text: string(statement, 1),
                       count: Int(sqlite3_column_int64(statement, 2)), lastUsed: sqlite3_column_double(statement, 3),
                       custom: sqlite3_column_int(statement, 4) != 0,
                       corrections: Int(sqlite3_column_int64(statement, 5)),
                       joins: Int(sqlite3_column_int64(statement, 6)),
                       characterSelections: Int(sqlite3_column_int64(statement, 7)))
    }

    func preference(_ key: String) -> String? {
        query("SELECT value FROM preferences WHERE key = ?", [key]) { Self.string($0, 0) }.first
    }

    func setPreference(_ key: String, _ value: String) throws {
        try change("INSERT INTO preferences VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [key, value])
    }

    var profile: String { preference("profile") ?? "我的词库" }

    var fontSize: Double {
        min(42, max(20, Double(preference("fontSize") ?? "") ?? 28))
    }

    func profiles() -> [String] {
        query("SELECT name FROM profiles ORDER BY CASE name WHEN '我的词库' THEN 0 ELSE 1 END, name", []) { Self.string($0, 0) }
    }

    func addProfile(_ name: String) throws {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 24,
              !clean.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw StoreError.database
        }
        try transaction {
            try change("INSERT OR IGNORE INTO profiles (name) VALUES (?)", [clean])
            try setPreference("profile", clean)
        }
    }

    func learning(_ profile: String) -> Bool {
        query("SELECT learning FROM profiles WHERE name = ?", [profile]) { Self.string($0, 0) }.first == "1"
    }

    func setLearning(_ enabled: Bool, profile: String) throws {
        try change("UPDATE profiles SET learning = ? WHERE name = ?", [enabled ? "1" : "0", profile])
    }

    func words(matching input: String, profile: String) -> [RememberedWord] {
        query("""
            SELECT input, text, uses, last_used, custom, corrections, joins, character_selections FROM words
            WHERE profile = ? AND input = ? AND (uses > 0 OR custom = 1 OR corrections > 0 OR joins >= 2 OR character_selections > 0)
            ORDER BY custom DESC, character_selections DESC, corrections DESC, joins DESC, uses DESC, last_used DESC LIMIT 40
            """, [profile, input], Self.word)
    }

    func configuredWords(profile: String, maximumLength: Int) -> [RememberedWord] {
        query("""
            SELECT input, text, uses, last_used, custom, corrections, joins, character_selections FROM words
            WHERE profile = ? AND custom = 1 AND length(text) <= CAST(? AS INTEGER)
            """, [profile, String(maximumLength)], Self.word)
    }

    func allWords(profile: String) -> [RememberedWord] {
        query("""
            SELECT input, text, uses, last_used, custom, corrections, joins, character_selections FROM words
            WHERE profile = ? AND (uses > 0 OR custom = 1 OR corrections > 0 OR joins >= 2 OR character_selections > 0)
            ORDER BY last_used DESC
            """, [profile], Self.word)
    }

    func following(_ previous: String, profile: String) -> [RememberedWord] {
        query("""
            SELECT previous, next, uses, last_used, 0, 0, 0, 0 FROM pairs
            WHERE profile = ? AND previous = ? ORDER BY uses DESC, last_used DESC LIMIT 40
            """, [profile, previous], Self.word)
    }

    func record(input: String, text: String, previous: String?, profile: String,
                joins: [PhraseEntry] = [], selectedByCharacter: Bool = false, at time: Double) throws {
        guard !text.isEmpty, text.count <= 48, !input.isEmpty || previous != nil else { return }
        try transaction {
            guard learning(profile) else { return }
            let timestamp = String(time)
            if !input.isEmpty {
                try change("""
                    INSERT INTO words (profile, input, text, uses, last_used, character_selections)
                    VALUES (?, ?, ?, 1, ?, ?)
                    ON CONFLICT(profile, input, text) DO UPDATE SET
                        uses=uses+1, last_used=excluded.last_used,
                        character_selections=character_selections+excluded.character_selections
                    """, [profile, input, text, timestamp, selectedByCharacter ? "1" : "0"])
            }
            if let previous, previous != text {
                try change("""
                    INSERT INTO pairs VALUES (?, ?, ?, 1, ?)
                    ON CONFLICT(profile, previous, next) DO UPDATE SET uses=uses+1, last_used=excluded.last_used
                    """, [profile, previous, text, timestamp])
            }
            if !joins.isEmpty { try recordJoins(joins, profile: profile, at: time) }
        }
    }

    private func recordJoins(_ phrases: [PhraseEntry], profile: String, at time: Double) throws {
        let cutoff = String(time - 14 * 86_400)
        try change("""
            DELETE FROM words WHERE profile=? AND uses=0 AND custom=0 AND corrections=0 AND joins=1 AND last_used<?
            """, [profile, cutoff])
        for phrase in phrases {
            try change("""
                INSERT INTO words (profile, input, text, uses, last_used, joins)
                VALUES (?, ?, ?, 0, ?, 1)
                ON CONFLICT(profile, input, text) DO UPDATE SET
                    joins=CASE
                        WHEN joins < 2 AND last_used < CAST(? AS REAL) THEN 1
                        ELSE MIN(joins+1, 24)
                    END,
                    last_used=excluded.last_used
                WHERE custom=0
                """, [profile, phrase.input, phrase.text, String(time), cutoff])
        }
    }

    func addCustom(input: String, text: String, profile: String) throws {
        let entry = try PhraseEntry(input: input, text: text)
        try change("""
            INSERT INTO words (profile, input, text, uses, last_used, custom)
            VALUES (?, ?, ?, 0, ?, 1)
            ON CONFLICT(profile, input, text) DO UPDATE SET custom=1, last_used=excluded.last_used
            """, [profile, entry.input, entry.text, String(Date().timeIntervalSince1970)])
    }

    func recordCorrection(input: String, wrong: String, corrected: String, previous: String?,
                          profile: String, at time: Double) throws {
        try transaction {
            guard learning(profile) else { return }
            let earlier = [profile, input, wrong]
            try change("""
                UPDATE words SET uses=MAX(0, uses-1)
                WHERE profile=? AND input=? AND text=?
                """, earlier)
            try change("""
                DELETE FROM words WHERE profile=? AND input=? AND text=? AND uses=0 AND custom=0 AND corrections=0 AND joins=0 AND character_selections=0
                """, earlier)
            let stamp = String(time)
            try change("""
                INSERT INTO words (profile, input, text, uses, last_used, corrections) VALUES (?, ?, ?, 1, ?, 1)
                ON CONFLICT(profile, input, text) DO UPDATE SET uses=uses+1, last_used=excluded.last_used, corrections=corrections+1
                """, [profile, input, corrected, stamp])
            if let previous {
                if previous != wrong {
                    try change("""
                        UPDATE pairs SET uses=uses-1 WHERE profile=? AND previous=? AND next=?
                        """, [profile, previous, wrong])
                    try change("""
                        DELETE FROM pairs WHERE profile=? AND previous=? AND next=? AND uses<=0
                        """, [profile, previous, wrong])
                }
                if previous != corrected {
                    try change("""
                        INSERT INTO pairs VALUES (?, ?, ?, 1, ?)
                        ON CONFLICT(profile, previous, next) DO UPDATE SET uses=uses+1, last_used=excluded.last_used
                        """, [profile, previous, corrected, stamp])
                }
            }
        }
    }

    func forget(_ word: RememberedWord, profile: String) throws {
        try transaction {
            try change("DELETE FROM words WHERE profile=? AND input=? AND text=?", [profile, word.input, word.text])
            try change("DELETE FROM pairs WHERE profile=? AND (previous=? OR next=?)", [profile, word.text, word.text])
        }
    }

    func clear(profile: String) throws {
        try transaction {
            try change("DELETE FROM words WHERE profile=?", [profile])
            try change("DELETE FROM pairs WHERE profile=?", [profile])
        }
        try? withStatement("PRAGMA wal_checkpoint(TRUNCATE)", []) { _ = sqlite3_step($0) }
    }

    func beginDiagnostics(at time: TimeInterval = Date().timeIntervalSince1970) throws {
        try transaction {
            guard diagnostics()?.isActive(at: time) != true else { return }
            try change("""
                INSERT INTO diagnostics VALUES (1, ?, ?, ?)
                ON CONFLICT(slot) DO UPDATE SET token=excluded.token, expires=excluded.expires, counts=excluded.counts
                """, [UUID().uuidString, String(time + 20 * 60), try Self.encodeCounts(DiagnosticCounts())])
        }
    }

    func diagnostics() -> DiagnosticRun? {
        query("SELECT expires, counts FROM diagnostics WHERE slot = 1", []) { statement in
            guard let counts = Self.decodeCounts(statement, 1) else { return nil }
            return DiagnosticRun(expiresAt: sqlite3_column_double(statement, 0), counts: counts)
        }.compactMap { $0 }.first
    }

    func diagnosticToken(at time: TimeInterval = Date().timeIntervalSince1970) -> String? {
        query("SELECT token FROM diagnostics WHERE slot = 1 AND expires > ?", [String(time)]) { Self.string($0, 0) }.first
    }

    func stopDiagnostics(at time: TimeInterval = Date().timeIntervalSince1970) throws {
        try change("UPDATE diagnostics SET expires = MIN(expires, CAST(? AS REAL)) WHERE slot = 1", [String(time)])
    }

    func clearDiagnostics() throws {
        try change("DELETE FROM diagnostics WHERE slot = 1", [])
    }

    func addDiagnostic(token: String, outcome: DiagnosticOutcome, edited: Bool = false, paged: Bool = false,
                       delay: TimeInterval? = nil, at time: TimeInterval = Date().timeIntervalSince1970) throws {
        try transaction {
            let selection = "WHERE slot = 1 AND token = ? AND expires > ?"
            let key = [token, String(time)]
            guard var counts = query("SELECT counts FROM diagnostics " + selection, key, { Self.decodeCounts($0, 0) })
                .compactMap({ $0 }).first else { return }
            counts.add(outcome, edited: edited, paged: paged, delay: delay)
            try change("UPDATE diagnostics SET counts = ? " + selection, [try Self.encodeCounts(counts)] + key)
        }
    }

    private static func encodeCounts(_ counts: DiagnosticCounts) throws -> String {
        String(decoding: try JSONEncoder().encode(counts), as: UTF8.self)
    }

    private static func decodeCounts(_ statement: OpaquePointer, _ index: Int32) -> DiagnosticCounts? {
        try? JSONDecoder().decode(DiagnosticCounts.self, from: Data(string(statement, index).utf8))
    }

}
