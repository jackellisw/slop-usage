import Foundation
import UsageCore

// Terminal view of the same data the menu bar app shows.
//   slop-usage            pretty output
//   slop-usage --json     machine-readable
//   slop-usage claude     only the named providers

let args = Array(CommandLine.arguments.dropFirst())
let asJSON = args.contains("--json")
let picked = Set(args.compactMap(ProviderID.init(rawValue:)))

let service = UsageService(enabled: picked.isEmpty ? Set(ProviderID.allCases) : picked)
let snapshots = await service.fetchAll()

if asJSON {
    struct Out: Encodable {
        let provider: String
        let status: String
        let message: String?
        let usage: ProviderUsage?
    }
    let out = snapshots.map { s -> Out in
        switch s.status {
        case .ok(let u): return Out(provider: s.id.rawValue, status: "ok", message: nil, usage: u)
        case .unavailable(let m): return Out(provider: s.id.rawValue, status: "unavailable", message: m, usage: nil)
        case .failed(let m): return Out(provider: s.id.rawValue, status: "error", message: m, usage: nil)
        }
    }
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    enc.dateEncodingStrategy = .iso8601
    print(String(decoding: try enc.encode(out), as: UTF8.self))
    exit(0)
}

let tty = isatty(STDOUT_FILENO) != 0
func color(_ s: String, _ code: String) -> String { tty ? "\u{1B}[\(code)m\(s)\u{1B}[0m" : s }

func bar(_ pct: Double, width: Int = 20) -> String {
    let filled = Int((pct / 100 * Double(width)).rounded())
    let s = String(repeating: "█", count: filled) + String(repeating: "░", count: width - filled)
    return color(s, pct >= 90 ? "31" : pct >= 70 ? "33" : "32")
}

func pad(_ s: String, _ n: Int) -> String { s.count >= n ? s : s + String(repeating: " ", count: n - s.count) }

for s in snapshots {
    var header = color(s.id.displayName, "1")
    if let plan = s.usage?.plan { header += color("  \(plan)", "2") }
    print(header)
    switch s.status {
    case .ok(let u):
        for w in u.windows {
            var line = "  " + pad(w.label, 22)
            if let p = w.usedPercent {
                line += bar(p) + " " + pad(UsageFormat.percent(p), 5)
            } else {
                line += pad("", 26)
            }
            var extra: [String] = []
            if let d = w.detail { extra.append(d) }
            if let r = w.resetsAt { extra.append("resets in \(UsageFormat.countdown(to: r))") }
            print(line + color(extra.joined(separator: " · "), "2"))
        }
        for n in u.notes { print(color("  · \(n)", "2")) }
        if u.source != "live" { print(color("  source: \(u.source)", "2")) }
    case .unavailable(let m):
        print(color("  \(m)", "2"))
    case .failed(let m):
        print(color("  ⚠ \(m)", "33"))
    }
    print()
}
