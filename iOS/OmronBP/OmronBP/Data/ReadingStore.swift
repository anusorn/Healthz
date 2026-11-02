import Foundation
import GRDB

/// One stored row (same schema as the Python versions).
struct StoredReading: Codable, FetchableRecord, MutablePersistableRecord, Identifiable, Hashable {
    static let databaseTableName = "readings"
    var id: Int64?
    var measured_at: String?
    var received_at: String
    var systolic: Double?
    var diastolic: Double?
    var map: Double?
    var pulse: Double?
    var unit: String
    var user_id: Int?
    var status: Int?
    var synced: Int = 0

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }

    var date: Date { BPDate.parse(measured_at) ?? BPDate.parse(received_at) ?? .distantPast }
    var level: BPLevel { BPLevel(systolic: systolic, diastolic: diastolic) }

    init(_ r: BPReading, receivedAt: Date = Date()) {
        func r1(_ v: Double?) -> Double? { v.map { ($0 * 10).rounded() / 10 } }
        measured_at = r.timestamp.map(BPDate.store)
        received_at = BPDate.store(receivedAt)
        systolic = r1(r.systolicMmHg); diastolic = r1(r.diastolicMmHg); map = r1(r.mapMmHg)
        pulse = r.pulse; unit = "mmHg"; user_id = r.userID.map(Int.init); status = r.status.map { Int($0.rawValue) }
    }
}

/// SQLite through GRDB. UNIQUE(measured_at, systolic, diastolic, pulse) + INSERT OR IGNORE.
final class ReadingStore {
    let db: DatabaseQueue

    init(path: String? = nil) throws {
        if let path { db = try DatabaseQueue(path: path) } else { db = try DatabaseQueue() }   // nil = in-memory
        try Self.migrator.migrate(db)
    }

    static func defaultPath() throws -> String {
        let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return dir.appendingPathComponent("bp_readings.db").path
    }

    static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()
        m.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS readings (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    measured_at TEXT, received_at TEXT NOT NULL,
                    systolic REAL, diastolic REAL, map REAL, pulse REAL,
                    unit TEXT, user_id INTEGER, status INTEGER,
                    UNIQUE(measured_at, systolic, diastolic, pulse))
                """)
        }
        m.registerMigration("v2-synced") { db in
            let cols = try db.columns(in: "readings").map(\.name)
            if !cols.contains("synced") {
                try db.execute(sql: "ALTER TABLE readings ADD COLUMN synced INTEGER NOT NULL DEFAULT 0")
            }
        }
        return m
    }

    /// Returns true when a new row was stored, false for a duplicate.
    @discardableResult
    func save(_ r: BPReading, receivedAt: Date = Date()) throws -> Bool {
        try db.write { db in
            var row = StoredReading(r, receivedAt: receivedAt)
            try row.insert(db, onConflict: .ignore)
            return db.changesCount > 0
        }
    }

    func recent(_ n: Int = 10) throws -> [StoredReading] {
        try db.read { db in
            try StoredReading.fetchAll(db, sql: "SELECT * FROM readings ORDER BY COALESCE(measured_at, received_at) DESC LIMIT ?", arguments: [n])
        }
    }

    func unsynced() throws -> [StoredReading] {
        try db.read { try StoredReading.fetchAll($0, sql: "SELECT * FROM readings WHERE synced = 0 ORDER BY COALESCE(measured_at, received_at), id") }
    }

    func markSynced(_ ids: [Int64]) throws {
        try db.write { db in
            for id in ids { try db.execute(sql: "UPDATE readings SET synced = 1 WHERE id = ?", arguments: [id]) }
        }
    }
}
