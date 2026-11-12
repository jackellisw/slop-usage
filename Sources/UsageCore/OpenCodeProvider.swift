import Foundation

/// OpenCode Go / Zen usage. OpenCode has no public usage API, so this sums the cost
/// OpenCode records for every assistant message in its local history (opencode.db, or
/// the older storage/message/*.json files) over rolling 5-hour / 7-day / 30-day windows.
///
/// Only spend on this Mac is counted; use on other machines won't show up.
public struct OpenCodeProvider: UsageProvider {
    public let id = ProviderID.opencode
    let config: AppConfig.OpenCode?
    public init(config: AppConfig.OpenCode? = nil) { self.config = config }

    /// OpenCode Go plan caps (USD of model usage). Override in config.json if they change.
    static let defaultGoLimits = (fiveHour: 12.0, weekly: 30.0, monthly: 60.0)

    struct Entry { let provider: String; let cost: Double; let date: Date }

    public func fetch() async throws -> ProviderStatus {
        guard let dir = dataDirectory() else {
            return .unavailable("OpenCode not found. Install it and sign in to OpenCode Go or Zen.")
        }
        let since = Date().addingTimeInterval(-31 * 86_400)
        let entries = try Self.loadEntries(dir: dir, since: since)
        let usage = Self.summarize(entries, config: config)
        if !Self.hasOpenCodeLogin(dir: dir) && usage.windows.allSatisfy({ ($0.usedPercent ?? 0) == 0 }) {
            return .unavailable("Not signed in to OpenCode Go/Zen. Run `opencode auth login`.")
        }
        return .ok(usage)
    }

    func dataDirectory() -> URL? {
        var candidates: [URL] = []
        if let custom = config?.dataDir { candidates.append(Paths.expand(custom)) }
        if let xdg = Paths.env("XDG_DATA_HOME") { candidates.append(URL(fileURLWithPath: xdg).appendingPathComponent("opencode")) }
        candidates.append(Paths.home.appendingPathComponent(".local/share/opencode"))
        candidates.append(Paths.home.appendingPathComponent("Library/Application Support/opencode"))
        return candidates.first { Paths.exists($0.appendingPathComponent("opencode.db")) || Paths.exists($0.appendingPathComponent("storage")) }
            ?? candidates.first { Paths.exists($0.appendingPathComponent("auth.json")) }
    }

    static func hasOpenCodeLogin(dir: URL) -> Bool {
        guard let auth = Paths.readJSON(dir.appendingPathComponent("auth.json")) else { return false }
        return auth.keys.contains { $0.hasPrefix("opencode") }
    }

    // MARK: Loading

    static func loadEntries(dir: URL, since: Date) throws -> [Entry] {
        var entries: [Entry] = []
        let db = dir.appendingPathComponent("opencode.db")
        if Paths.exists(db) {
            let rows = try SQLite.query(db.path, """
                SELECT json_extract(data, '$.providerID'),
                       json_extract(data, '$.cost'),
                       COALESCE(json_extract(data, '$.time.created'), time_created)
                FROM message
                WHERE json_extract(data, '$.role') = 'assistant'
                  AND json_extract(data, '$.cost') > 0
                """)
            for row in rows where row.count == 3 {
                guard let provider = row[0].string, let cost = row[1].double,
                      let date = Dates.epoch(row[2].double), date >= since else { continue }
                entries.append(Entry(provider: provider, cost: cost, date: date))
            }
        }

        // Legacy layout (OpenCode < 1.0): storage/message/<session>/<message>.json
        let legacy = dir.appendingPathComponent("storage/message")
        if let e = FileManager.default.enumerator(at: legacy, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for case let url as URL in e where url.pathExtension == "json" {
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                if let modified, modified < since { continue }
                guard let j = Paths.readJSON(url), j.string("role") == "assistant",
                      let provider = j.string("providerID"), let cost = j.double("cost"), cost > 0,
                      let date = Dates.epoch(j.dict("time")?.double("created")), date >= since else { continue }
                entries.append(Entry(provider: provider, cost: cost, date: date))
            }
        }
        return entries
    }

    // MARK: Summary

    static func summarize(_ entries: [Entry], config: AppConfig.OpenCode?, now: Date = Date()) -> ProviderUsage {
        func spend(_ provider: (String) -> Bool, last seconds: TimeInterval) -> Double {
            let cutoff = now.addingTimeInterval(-seconds)
            return entries.filter { provider($0.provider) && $0.date >= cutoff }.reduce(0) { $0 + $1.cost }
        }
        let isGo: (String) -> Bool = { $0 == "opencode-go" }
        let isZen: (String) -> Bool = { $0 == "opencode" }

        let limits = (
            fiveHour: config?.fiveHourLimit ?? defaultGoLimits.fiveHour,
            weekly: config?.weeklyLimit ?? defaultGoLimits.weekly,
            monthly: config?.monthlyLimit ?? defaultGoLimits.monthly
        )

        var windows: [UsageWindow] = []
        for (label, seconds, limit) in [("5-hour", 5 * 3_600.0, limits.fiveHour),
                                        ("Weekly", 7 * 86_400.0, limits.weekly),
                                        ("Monthly", 30 * 86_400.0, limits.monthly)] {
            let used = spend(isGo, last: seconds)
            windows.append(UsageWindow(label: "Go · \(label)",
                                       usedPercent: limit > 0 ? used / limit * 100 : nil,
                                       detail: "\(UsageFormat.money(used)) of \(UsageFormat.money(limit))"))
        }

        let zen30 = spend(isZen, last: 30 * 86_400)
        if zen30 > 0 {
            let zen7 = spend(isZen, last: 7 * 86_400)
            windows.append(UsageWindow(label: "Zen · pay as you go", usedPercent: nil,
                                       detail: "\(UsageFormat.money(zen7)) this week · \(UsageFormat.money(zen30)) in 30 days"))
        }

        let usedGo = entries.contains { isGo($0.provider) }
        return ProviderUsage(plan: usedGo ? "Go" : (zen30 > 0 ? "Zen" : nil), windows: windows,
                             notes: ["Rolling windows from this Mac's OpenCode history"],
                             source: "local history")
    }
}
