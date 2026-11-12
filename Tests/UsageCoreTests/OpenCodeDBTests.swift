import XCTest
@testable import UsageCore

/// Builds a database with OpenCode's `message` table layout and checks the SQLite loader.
final class OpenCodeDBTests: XCTestCase {
    func testLoadsAssistantCostsFromDatabase() throws {
        let python = ["/usr/bin/python3", "/opt/homebrew/bin/python3", "/usr/local/bin/python3"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let python else { throw XCTSkip("python3 needed to build the fixture DB") }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = dir.appendingPathComponent("opencode.db").path
        let nowMs = Int(Date().timeIntervalSince1970 * 1000)

        let script = """
        import sqlite3, json, sys
        c = sqlite3.connect(sys.argv[1]); now = int(sys.argv[2])
        c.execute("create table message (id text primary key, session_id text, time_created integer, time_updated integer, data text)")
        rows = [
          ("a", now - 3600_000, {"role":"assistant","providerID":"opencode-go","cost":2.5,"time":{"created": now - 3600_000}}),
          ("b", now - 60_000,   {"role":"user","providerID":"opencode-go","cost":0,"time":{"created": now - 60_000}}),
          ("c", now - 40*86400_000, {"role":"assistant","providerID":"opencode-go","cost":50,"time":{"created": now - 40*86400_000}}),
          ("d", now - 1000,     {"role":"assistant","providerID":"opencode","cost":0.75}),
        ]
        for id, t, d in rows:
            c.execute("insert into message values (?,?,?,?,?)", (id, "s", t, t, json.dumps(d)))
        c.commit()
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = ["-c", script, db, String(nowMs)]
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)

        let entries = try OpenCodeProvider.loadEntries(dir: dir, since: Date().addingTimeInterval(-31 * 86_400))
            .sorted { $0.cost < $1.cost }
        XCTAssertEqual(entries.map(\.provider), ["opencode", "opencode-go"])
        XCTAssertEqual(entries.map(\.cost), [0.75, 2.5])
    }
}
