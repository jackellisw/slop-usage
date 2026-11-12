import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// ChatGPT plan limits (shared by Codex CLI / ChatGPT). Uses the Codex CLI login in
/// ~/.codex/auth.json; falls back to the rate-limit snapshot in the newest Codex session log.
public struct CodexProvider: UsageProvider {
    public let id = ProviderID.codex
    public init() {}

    static var codexHome: URL {
        Paths.env("CODEX_HOME").map { URL(fileURLWithPath: $0) } ?? Paths.home.appendingPathComponent(".codex")
    }

    public func fetch() async throws -> ProviderStatus {
        let home = Self.codexHome
        let auth = Paths.readJSON(home.appendingPathComponent("auth.json"))
        let tokens = auth?.dict("tokens")
        var liveError: String?

        if let token = tokens?.string("access_token"), !token.isEmpty {
            var req = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!)
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if let account = tokens?.string("account_id") {
                req.setValue(account, forHTTPHeaderField: "ChatGPT-Account-Id")
            }
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("codex-cli slop-usage", forHTTPHeaderField: "User-Agent")
            do {
                return .ok(Self.parseLive(try await HTTP.json(req)))
            } catch let e as HTTPStatusError where e.status == 401 || e.status == 403 {
                liveError = "Login expired — run `codex` once to refresh it."
            } catch {
                liveError = error.localizedDescription
            }
        }

        if var fromLog = Self.latestSessionSnapshot(home: home) {
            if let liveError { fromLog.notes.append("Live check failed: \(liveError)") }
            return .ok(fromLog)
        }
        if let liveError { return .failed(liveError) }
        if auth?.string("OPENAI_API_KEY") != nil {
            return .unavailable("Codex is using an API key — no ChatGPT plan limits to show.")
        }
        return .unavailable("Not signed in. Run `codex login` with your ChatGPT account.")
    }

    // MARK: Live endpoint

    static func parseLive(_ j: JSON) -> ProviderUsage {
        var windows: [UsageWindow] = []
        var notes: [String] = []

        func addWindows(_ rl: JSON?, prefix: String?) {
            guard let rl else { return }
            for key in ["primary_window", "secondary_window"] {
                guard let w = rl.dict(key), let pct = w.double("used_percent") else { continue }
                let base = w.double("limit_window_seconds").map(UsageFormat.windowLabel(seconds:)) ?? "Limit"
                var reset = Dates.epoch(w.double("reset_at"))
                if reset == nil, let after = w.double("reset_after_seconds") { reset = Date().addingTimeInterval(after) }
                windows.append(UsageWindow(label: prefix.map { "\($0) · \(base)" } ?? base, usedPercent: pct, resetsAt: reset))
            }
        }

        addWindows(j.dict("rate_limit"), prefix: nil)
        if let extra = j["additional_rate_limits"] as? [JSON] {
            for item in extra {
                let name = item.string("limit_name") ?? item.string("metered_feature") ?? item.string("name") ?? "Extra"
                addWindows(item.dict("rate_limit") ?? item, prefix: UsageFormat.titleCase(name))
            }
        }
        addWindows(j.dict("code_review_rate_limit"), prefix: "Code review")

        if j.dict("rate_limit")?.bool("limit_reached") == true { notes.append("Rate limit reached") }
        if let credits = j.dict("credits") {
            if credits.bool("unlimited") == true {
                notes.append("Unlimited credits")
            } else if credits.bool("has_credits") == true, let bal = credits.string("balance") ?? credits.double("balance").map({ String($0) }) {
                notes.append("Credits balance: \(bal)")
            }
        }

        return ProviderUsage(plan: j.string("plan_type").map(UsageFormat.titleCase), windows: windows, notes: notes, source: "live")
    }

    // MARK: Session-log fallback

    /// Codex writes `token_count` events containing `rate_limits` into its session JSONL files.
    static func latestSessionSnapshot(home: URL, now: Date = Date()) -> ProviderUsage? {
        let fm = FileManager.default
        var files: [(URL, Date)] = []
        for dir in ["sessions", "archived_sessions"] {
            guard let e = fm.enumerator(at: home.appendingPathComponent(dir),
                                        includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for case let url as URL in e where url.pathExtension == "jsonl" {
                let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                files.append((url, date))
            }
        }
        for (url, modified) in files.sorted(by: { $0.1 > $1.1 }).prefix(8) {
            guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            try? handle.seek(toOffset: size > 2_000_000 ? size - 2_000_000 : 0)
            guard let data = try? handle.readToEnd() else { continue }
            let text = String(decoding: data, as: UTF8.self)
            for line in text.split(separator: "\n").reversed() where line.contains("\"rate_limits\"") {
                guard let j = try? parseJSONObject(Data(line.utf8)),
                      let rl = j.dict("payload")?.dict("rate_limits") else { continue }
                let parsed = parseSessionRateLimits(rl, now: now)
                if parsed.windows.isEmpty { continue }
                var usage = parsed
                let at = Dates.iso(j.string("timestamp")) ?? modified
                usage.source = "last Codex session, \(UsageFormat.countdown(to: now, from: at)) ago"
                return usage
            }
        }
        return nil
    }

    static func parseSessionRateLimits(_ rl: JSON, now: Date = Date()) -> ProviderUsage {
        var windows: [UsageWindow] = []
        for key in ["primary", "secondary"] {
            guard let w = rl.dict(key), let pct = w.double("used_percent") else { continue }
            let label = w.double("window_minutes").map { UsageFormat.windowLabel(seconds: $0 * 60) } ?? "Limit"
            let reset = Dates.epoch(w.double("resets_at"))
            if let reset, reset < now {
                windows.append(UsageWindow(label: label, usedPercent: 0, detail: "Reset since last session"))
            } else {
                windows.append(UsageWindow(label: label, usedPercent: pct, resetsAt: reset))
            }
        }
        return ProviderUsage(plan: rl.string("plan_type").map(UsageFormat.titleCase), windows: windows, source: "last Codex session")
    }
}
