import XCTest
@testable import UsageCore

final class ParserTests: XCTestCase {
    func json(_ s: String) -> JSON { try! parseJSONObject(Data(s.utf8)) }

    func testClaudeLimitsShape() {
        let j = json("""
        {"five_hour":{"utilization":40.0,"resets_at":"2026-11-12T16:19:59.633871+00:00"},
         "limits":[
          {"kind":"session","percent":40,"resets_at":"2026-11-12T16:19:59.633871+00:00","scope":null},
          {"kind":"weekly_all","percent":62,"resets_at":"2026-11-15T01:59:59.633891+00:00","scope":null},
          {"kind":"weekly_scoped","percent":56,"resets_at":"2026-11-15T01:59:59Z","scope":{"model":{"id":null,"display_name":"Opus"}}}],
         "spend":{"used":{"amount_minor":0,"currency":"USD","exponent":2},"limit":null,"enabled":false}}
        """)
        let u = ClaudeProvider.parse(j, plan: "Pro")
        XCTAssertEqual(u.windows.map(\.label), ["Session (5h)", "Weekly", "Weekly · Opus"])
        XCTAssertEqual(u.windows.map(\.usedPercent), [40, 62, 56])
        XCTAssertEqual(u.windows[0].resetsAt, Date(timeIntervalSince1970: 1794500399))
        XCTAssertNotNil(u.windows[2].resetsAt)
    }

    func testClaudeLegacyShapeAndExtraUsage() {
        let j = json("""
        {"five_hour":{"utilization":12.5,"resets_at":"2026-11-12T16:00:00Z"},
         "seven_day":{"utilization":3,"resets_at":null},
         "seven_day_opus":null,
         "spend":{"enabled":true,"used":{"amount_minor":1234,"currency":"USD","exponent":2},
                  "limit":{"amount_minor":5000,"currency":"USD","exponent":2},"percent":24.68}}
        """)
        let u = ClaudeProvider.parse(j, plan: nil)
        XCTAssertEqual(u.windows.map(\.label), ["Session (5h)", "Weekly", "Extra usage"])
        XCTAssertEqual(u.windows[2].detail, "$12.34 of $50.00")
        XCTAssertEqual(u.windows[2].usedPercent!, 24.68, accuracy: 0.001)
    }

    func testClaudePlanName() {
        let c = ClaudeProvider.Credentials(accessToken: "x", expiresAt: nil, subscriptionType: "max", rateLimitTier: "default_claude_max_20x")
        XCTAssertEqual(ClaudeProvider.planName(c), "Max 20x")
    }

    func testCodexLive() {
        let j = json("""
        {"plan_type":"plus","rate_limit":{"allowed":true,"limit_reached":false,
          "primary_window":{"used_percent":6,"limit_window_seconds":18000,"reset_after_seconds":9184,"reset_at":1794500757},
          "secondary_window":{"used_percent":1,"limit_window_seconds":604800,"reset_after_seconds":604241,"reset_at":1795095814}},
         "code_review_rate_limit":null,"additional_rate_limits":null,
         "credits":{"has_credits":false,"unlimited":false,"balance":"0"}}
        """)
        let u = CodexProvider.parseLive(j)
        XCTAssertEqual(u.plan, "Plus")
        XCTAssertEqual(u.windows.map(\.label), ["5-hour", "Weekly"])
        XCTAssertEqual(u.windows.map(\.usedPercent), [6, 1])
        XCTAssertEqual(u.windows[0].resetsAt, Date(timeIntervalSince1970: 1794500757))
        XCTAssertTrue(u.notes.isEmpty)
    }

    func testCodexSessionLogFallback() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dir = home.appendingPathComponent("sessions/2026/11/08")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let now = Date(timeIntervalSince1970: 1794156000)
        let line = """
        {"timestamp":"2026-11-08T11:42:19.404Z","type":"event_msg","payload":{"type":"token_count","info":{},"rate_limits":{"primary":{"used_percent":17.0,"window_minutes":300,"resets_at":1794156131},"secondary":{"used_percent":4.0,"window_minutes":10080,"resets_at":1794000000},"plan_type":"pro"}}}
        """
        try ("{\"type\":\"session_meta\"}\n" + line + "\n{\"type\":\"other\"}\n")
            .write(to: dir.appendingPathComponent("rollout-x.jsonl"), atomically: true, encoding: .utf8)

        let u = try XCTUnwrap(CodexProvider.latestSessionSnapshot(home: home, now: now))
        XCTAssertEqual(u.plan, "Pro")
        XCTAssertEqual(u.windows.map(\.label), ["5-hour", "Weekly"])
        XCTAssertEqual(u.windows[0].usedPercent, 17)
        // Weekly window already reset before `now` → shown as 0.
        XCTAssertEqual(u.windows[1].usedPercent, 0)
        XCTAssertTrue(u.source.hasPrefix("last Codex session"))
    }

    func testGeminiQuota() {
        let j = json("""
        {"buckets":[
          {"remainingFraction":0.75,"resetTime":"2026-11-13T00:00:00Z","tokenType":"REQUESTS","modelId":"gemini-2.5-pro"},
          {"remainingFraction":0.75,"resetTime":"2026-11-13T00:00:00Z","tokenType":"REQUESTS","modelId":"gemini-2.5-pro_vertex"},
          {"remainingFraction":1,"resetTime":"2026-11-13T00:00:00Z","tokenType":"REQUESTS","modelId":"gemini-2.5-flash-lite"},
          {"remainingFraction":0.1,"resetTime":"2026-11-13T00:00:00Z","tokenType":"REQUESTS","modelId":"gemini-3-pro-preview"}]}
        """)
        let u = GeminiProvider.parseQuota(j)
        XCTAssertEqual(u.windows.map(\.label), ["3 Pro Preview", "2.5 Pro", "2.5 Flash Lite"])
        XCTAssertEqual(u.windows[0].usedPercent!, 90, accuracy: 0.001)
        XCTAssertEqual(u.windows[1].usedPercent!, 25, accuracy: 0.001)
        XCTAssertEqual(GeminiProvider.shortTier("Gemini Code Assist in Google One AI Pro"), "AI Pro")
    }

    func testOpenCodeSummary() {
        let now = Date()
        let entries: [OpenCodeProvider.Entry] = [
            .init(provider: "opencode-go", cost: 3, date: now.addingTimeInterval(-3600)),        // 5h, wk, mo
            .init(provider: "opencode-go", cost: 6, date: now.addingTimeInterval(-2 * 86_400)),  // wk, mo
            .init(provider: "opencode-go", cost: 9, date: now.addingTimeInterval(-20 * 86_400)), // mo
            .init(provider: "opencode", cost: 1.5, date: now.addingTimeInterval(-86_400)),       // zen
            .init(provider: "anthropic", cost: 100, date: now),                                  // ignored
        ]
        let u = OpenCodeProvider.summarize(entries, config: nil, now: now)
        XCTAssertEqual(u.windows.map(\.label), ["Go · 5-hour", "Go · Weekly", "Go · Monthly", "Zen · pay as you go"])
        XCTAssertEqual(u.windows[0].usedPercent!, 25, accuracy: 0.001)   // 3/12
        XCTAssertEqual(u.windows[1].usedPercent!, 30, accuracy: 0.001)   // 9/30
        XCTAssertEqual(u.windows[2].usedPercent!, 30, accuracy: 0.001)   // 18/60
        XCTAssertNil(u.windows[3].usedPercent)
        XCTAssertEqual(u.plan, "Go")
    }

    func testFormatting() {
        let now = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(UsageFormat.countdown(to: now.addingTimeInterval(2 * 3600 + 14 * 60), from: now), "2h 14m")
        XCTAssertEqual(UsageFormat.countdown(to: now.addingTimeInterval(3 * 86_400 + 4 * 3600), from: now), "3d 4h")
        XCTAssertEqual(UsageFormat.countdown(to: now.addingTimeInterval(-5), from: now), "now")
        XCTAssertEqual(UsageFormat.windowLabel(seconds: 18_000), "5-hour")
        XCTAssertEqual(UsageFormat.windowLabel(seconds: 604_800), "Weekly")
    }
}
