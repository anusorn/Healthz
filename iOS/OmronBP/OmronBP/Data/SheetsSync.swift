import Foundation

/// Optional Google Sheets sync (stub). SQLite stays the source of truth; unsynced rows are retried.
/// Auth: Google Sign-In (OAuth user flow) with scopes drive.file + spreadsheets, using the SAME OAuth
/// client project as the other platforms. Plug the access token in via `tokenProvider`.
final class SheetsSync {
    var tokenProvider: (() async throws -> String)?
    var session: URLSession = .shared
    private let cacheKey = "sheets.spreadsheetId"

    var isConfigured: Bool { tokenProvider != nil }

    func findOrCreate(token: String) async throws -> String {
        if let id = UserDefaults.standard.string(forKey: cacheKey) { return id }
        var c = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        c.queryItems = [.init(name: "q", value: SheetsConfig.driveQuery()), .init(name: "fields", value: "files(id,createdTime)")]
        struct List: Decodable { struct F: Decodable { let id: String; let createdTime: String }; let files: [F] }
        let list: List = try await get(c.url!, token: token)
        let id: String
        if let oldest = SheetsConfig.pickOldest(list.files.map { .init(id: $0.id, createdTime: $0.createdTime) }) {
            id = oldest
        } else {
            struct Created: Decodable { let spreadsheetId: String }
            let body: [String: Any] = ["properties": ["title": SheetsConfig.sheetName],
                                       "sheets": [["properties": ["title": SheetsConfig.tab]], ["properties": ["title": "daily_summary"]]]]
            let created: Created = try await post(URL(string: "https://sheets.googleapis.com/v4/spreadsheets")!, body: body, token: token)
            id = created.spreadsheetId
            try await append(id: id, rows: [SheetsConfig.header], token: token, raw: true)
        }
        UserDefaults.standard.set(id, forKey: cacheKey)
        return id
    }

    func sync(store: ReadingStore) async {
        guard let tokenProvider else { return }
        do {
            let token = try await tokenProvider()
            let id = try await findOrCreate(token: token)
            let rows = try store.unsynced()
            guard !rows.isEmpty else { return }
            let values = rows.map { s -> [String] in
                let r = BPReading(unit: .mmHg, systolic: s.systolic, diastolic: s.diastolic, meanArterialPressure: s.map,
                                  pulse: s.pulse, userID: s.user_id.map { UInt8($0) }, status: s.status.map { .init(rawValue: UInt16($0)) })
                return SheetsConfig.row(measuredAt: BPDate.parse(s.measured_at), receivedAt: BPDate.parse(s.received_at) ?? Date(), reading: r)
            }
            try await append(id: id, rows: values, token: token, raw: false)
            try store.markSynced(rows.compactMap(\.id))
        } catch {
            print("Google Sheets sync failed, will retry:", error)
        }
    }

    private func append(id: String, rows: [[String]], token: String, raw: Bool) async throws {
        let mode = raw ? "RAW" : "USER_ENTERED"
        let url = URL(string: "https://sheets.googleapis.com/v4/spreadsheets/\(id)/values/\(SheetsConfig.tab)!A1:append?valueInputOption=\(mode)&insertDataOption=INSERT_ROWS")!
        struct Ignore: Decodable {}
        let _: Ignore = try await post(url, body: ["values": rows], token: token)
    }

    private func get<T: Decodable>(_ url: URL, token: String) async throws -> T {
        var req = URLRequest(url: url); req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await session.data(for: req)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func post<T: Decodable>(_ url: URL, body: Any, token: String) async throws -> T {
        var req = URLRequest(url: url); req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await session.data(for: req)
        return try JSONDecoder().decode(T.self, from: data)
    }
}
