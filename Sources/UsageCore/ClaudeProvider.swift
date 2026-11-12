import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Claude Pro/Max limits, via the same endpoint Claude Code's `/usage` screen uses.
/// Reads the OAuth token Claude Code already stored (macOS Keychain, or ~/.claude/.credentials.json).
public struct ClaudeProvider: UsageProvider {
    public let id = ProviderID.claude
    public init() {}

    struct Credentials {
        var accessToken: String
        var expiresAt: Date?
        var subscriptionType: String?
        var rateLimitTier: String?
    }

    public func fetch() async throws -> ProviderStatus {
        guard let creds = Self.loadCredentials() else {
            return .unavailable("Not signed in. Run `claude` and log in with your subscription.")
        }
        if let exp = creds.expiresAt, exp < Date() {
            return .failed("Login token expired. Open Claude Code once and it will refresh.")
        }

        var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        req.setValue("Bearer \(creds.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("claude-code/2.0 slop-usage", forHTTPHeaderField: "User-Agent")

        do {
            let json = try await HTTP.json(req)
            return .ok(Self.parse(json, plan: Self.planName(creds)))
        } catch let e as HTTPStatusError where e.status == 401 || e.status == 403 {
            return .failed("Token rejected (\(e.status)). Open Claude Code once to refresh your login.")
        }
    }

    // MARK: Parsing

    static func parse(_ j: JSON, plan: String?) -> ProviderUsage {
        var windows: [UsageWindow] = []

        if let limits = j.array("limits"), !limits.isEmpty {
            for l in limits {
                let kind = l.string("kind") ?? ""
                let model = l.dict("scope")?.dict("model")?.string("display_name")
                let label: String
                switch kind {
                case "session": label = "Session (5h)"
                case "weekly_all": label = "Weekly"
                case "weekly_scoped": label = "Weekly · \(model ?? "scoped")"
                default: label = UsageFormat.titleCase(kind) + (model.map { " · \($0)" } ?? "")
                }
                windows.append(UsageWindow(label: label,
                                           usedPercent: l.double("percent"),
                                           resetsAt: Dates.iso(l.string("resets_at"))))
            }
        } else {
            // Older response shape.
            let legacy: [(String, String)] = [
                ("five_hour", "Session (5h)"), ("seven_day", "Weekly"),
                ("seven_day_opus", "Weekly · Opus"), ("seven_day_sonnet", "Weekly · Sonnet"),
            ]
            for (key, label) in legacy {
                guard let w = j.dict(key), let pct = w.double("utilization") else { continue }
                windows.append(UsageWindow(label: label, usedPercent: pct, resetsAt: Dates.iso(w.string("resets_at"))))
            }
        }

        if let spend = j.dict("spend"), spend.bool("enabled") == true {
            let used = money(spend.dict("used"))
            let limit = money(spend.dict("limit"))
            if let used {
                let text = limit.map { "\(used) of \($0)" } ?? used
                windows.append(UsageWindow(label: "Extra usage", usedPercent: limit != nil ? spend.double("percent") : nil, detail: text))
            }
        } else if let extra = j.dict("extra_usage"), extra.bool("is_enabled") == true,
                  let used = extra.double("used_credits") {
            let limit = extra.double("monthly_limit")
            let text = limit.map { "\(String(format: "%.2f", used)) of \(String(format: "%.2f", $0)) credits" }
                ?? "\(String(format: "%.2f", used)) credits"
            windows.append(UsageWindow(label: "Extra usage", usedPercent: extra.double("utilization"), detail: text))
        }

        return ProviderUsage(plan: plan, windows: windows, source: "live")
    }

    /// `{"amount_minor": 1234, "currency": "USD", "exponent": 2}` → "$12.34"
    static func money(_ m: JSON?) -> String? {
        guard let m, let minor = m.double("amount_minor") else { return nil }
        let exp = m.double("exponent") ?? 2
        return UsageFormat.money(minor / pow(10, exp), currency: m.string("currency") ?? "USD")
    }

    static func planName(_ c: Credentials) -> String? {
        let tier = c.rateLimitTier?.lowercased() ?? ""
        if tier.contains("max_20x") { return "Max 20x" }
        if tier.contains("max_5x") { return "Max 5x" }
        return c.subscriptionType.map(UsageFormat.titleCase)
    }

    // MARK: Credentials

    static func loadCredentials() -> Credentials? {
        var candidates: [Credentials] = []

        #if os(macOS)
        // Claude Code stores its login in the login keychain via /usr/bin/security,
        // so reading it the same way doesn't trigger a keychain prompt.
        if let raw = Shell.run("/usr/bin/security", ["find-generic-password", "-s", "Claude Code-credentials", "-w"]),
           let c = parseCredentials(Data(raw.utf8)) {
            candidates.append(c)
        }
        #endif

        let dir = Paths.env("CLAUDE_CONFIG_DIR").map { URL(fileURLWithPath: $0) }
            ?? Paths.home.appendingPathComponent(".claude")
        if let data = try? Data(contentsOf: dir.appendingPathComponent(".credentials.json")),
           let c = parseCredentials(data) {
            candidates.append(c)
        }

        // Prefer whichever token lives longest.
        return candidates.max { ($0.expiresAt ?? .distantPast) < ($1.expiresAt ?? .distantPast) }
    }

    static func parseCredentials(_ data: Data) -> Credentials? {
        guard let j = try? parseJSONObject(data), let o = j.dict("claudeAiOauth"),
              let token = o.string("accessToken"), !token.isEmpty else { return nil }
        return Credentials(accessToken: token,
                           expiresAt: Dates.epoch(o.double("expiresAt")),
                           subscriptionType: o.string("subscriptionType"),
                           rateLimitTier: o.string("rateLimitTier"))
    }
}
