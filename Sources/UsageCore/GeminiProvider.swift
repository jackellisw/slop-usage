import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Gemini CLI quota for the Google account Gemini CLI is signed in with
/// (free tier / Google AI Pro / Ultra). Uses ~/.gemini/oauth_creds.json and the
/// Code Assist quota endpoint that Gemini CLI's `/stats` uses.
public struct GeminiProvider: UsageProvider {
    public let id = ProviderID.gemini
    let config: AppConfig.Gemini?
    public init(config: AppConfig.Gemini? = nil) { self.config = config }

    static let base = "https://cloudcode-pa.googleapis.com/v1internal"

    static var geminiHome: URL {
        Paths.env("GEMINI_CLI_HOME").map { URL(fileURLWithPath: $0).appendingPathComponent(".gemini") }
            ?? Paths.home.appendingPathComponent(".gemini")
    }

    public func fetch() async throws -> ProviderStatus {
        let credsURL = Self.geminiHome.appendingPathComponent("oauth_creds.json")
        guard let creds = Paths.readJSON(credsURL) else {
            if Paths.exists(Self.geminiHome) {
                return .unavailable("Not signed in with Google. Run `gemini` and choose “Login with Google”.")
            }
            return .unavailable("Gemini CLI not set up. Install it and run `gemini` to sign in.")
        }

        let token = try await TokenCache.shared.accessToken(creds: creds, config: config)

        // 1. Which tier + project is this account on?
        let project = config?.project ?? Paths.env("GOOGLE_CLOUD_PROJECT") ?? Paths.env("GOOGLE_CLOUD_PROJECT_ID")
        var meta: JSON = ["ideType": "IDE_UNSPECIFIED", "platform": "PLATFORM_UNSPECIFIED", "pluginType": "GEMINI"]
        var loadBody: JSON = [:]
        if let project { meta["duetProject"] = project; loadBody["cloudaicompanionProject"] = project }
        loadBody["metadata"] = meta
        let load = try await Self.post("loadCodeAssist", body: loadBody, token: token)

        let tier = load.dict("paidTier")?.string("name") ?? load.dict("currentTier")?.string("name")
        let resolvedProject = project
            ?? load.string("cloudaicompanionProject")
            ?? load.dict("cloudaicompanionProject")?.string("id")
        guard let resolvedProject else {
            return .unavailable("Account not onboarded yet. Run `gemini` once to finish setup.")
        }

        // 2. Per-model request quota.
        let quota = try await Self.post("retrieveUserQuota", body: ["project": resolvedProject], token: token)
        var usage = Self.parseQuota(quota)
        usage.plan = tier.map(Self.shortTier)
        return .ok(usage)
    }

    static func post(_ method: String, body: JSON, token: String) async throws -> JSON {
        var req = URLRequest(url: URL(string: "\(base):\(method)")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("GeminiCLI slop-usage", forHTTPHeaderField: "User-Agent")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        do {
            return try await HTTP.json(req)
        } catch let e as HTTPStatusError where e.status == 401 {
            await TokenCache.shared.invalidate()
            throw UsageError("Google rejected the login (401). Run `gemini` once to refresh it.")
        }
    }

    // MARK: Parsing

    static func parseQuota(_ j: JSON) -> ProviderUsage {
        var byLabel: [String: UsageWindow] = [:]
        for b in j.array("buckets") ?? [] {
            guard let model = b.string("modelId"), !model.hasSuffix("_vertex"),
                  let remaining = b.double("remainingFraction") else { continue }
            let label = prettyModel(model)
            let window = UsageWindow(label: label, usedPercent: (1 - remaining) * 100, resetsAt: Dates.iso(b.string("resetTime")))
            if let existing = byLabel[label], (existing.usedPercent ?? 0) >= (window.usedPercent ?? 0) { continue }
            byLabel[label] = window
        }
        // Newest model families first ("3 Pro" before "2.5 Flash").
        let windows = byLabel.values.sorted { $0.label.localizedStandardCompare($1.label) == .orderedDescending }
        return ProviderUsage(windows: windows, notes: windows.isEmpty ? ["No quota buckets reported"] : [], source: "live")
    }

    /// "gemini-2.5-flash-lite" → "2.5 Flash Lite"
    static func prettyModel(_ id: String) -> String {
        var s = id
        if s.hasPrefix("gemini-") { s.removeFirst("gemini-".count) }
        return s.split(separator: "-").map { part in
            part.first?.isNumber == true ? String(part) : part.prefix(1).uppercased() + part.dropFirst()
        }.joined(separator: " ")
    }

    static func shortTier(_ name: String) -> String {
        let n = name.lowercased()
        if n.contains("ultra") { return "Ultra" }
        if n.contains("pro") { return "AI Pro" }
        if n.contains("free") || n.contains("individual") { return "Free" }
        if n.contains("standard") { return "Standard" }
        return name
    }
}

// MARK: - Token refresh

/// Gemini CLI tokens last an hour and the CLI only refreshes them while it runs, so we
/// refresh in memory (never writing back to the CLI's file) using the CLI's own OAuth client.
actor TokenCache {
    static let shared = TokenCache()
    private var token: String?
    private var expiry: Date = .distantPast

    func invalidate() { token = nil; expiry = .distantPast }

    func accessToken(creds: JSON, config: AppConfig.Gemini?) async throws -> String {
        if let token, expiry > Date().addingTimeInterval(60) { return token }

        let fileExpiry = Dates.epoch(creds.double("expiry_date")) ?? .distantPast
        if let t = creds.string("access_token"), fileExpiry > Date().addingTimeInterval(60) {
            token = t; expiry = fileExpiry
            return t
        }

        guard let refresh = creds.string("refresh_token") else {
            throw UsageError("Gemini login expired. Run `gemini` once to refresh it.")
        }
        guard let client = GeminiOAuthClient.resolve(config: config) else {
            throw UsageError("Gemini login expired and the Gemini CLI install couldn't be found to refresh it. Run `gemini` once.")
        }

        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let form = ["client_id": client.id, "client_secret": client.secret,
                    "refresh_token": refresh, "grant_type": "refresh_token"]
        req.httpBody = form.map { "\($0.key)=\(Self.formEncode($0.value))" }.joined(separator: "&").data(using: .utf8)

        let j: JSON
        do { j = try await HTTP.json(req) } catch {
            throw UsageError("Couldn't refresh Gemini login (\(error.localizedDescription)). Run `gemini` once.")
        }
        guard let t = j.string("access_token") else { throw UsageError("Gemini token refresh returned no token") }
        token = t
        expiry = Date().addingTimeInterval(j.double("expires_in") ?? 3000)
        return t
    }

    static func formEncode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}

/// Finds the (public, "installed app") OAuth client ID/secret that ship inside Gemini CLI.
enum GeminiOAuthClient {
    struct Client { let id: String; let secret: String }

    private static let lock = NSLock()
    private static var cached: Client??

    static func resolve(config: AppConfig.Gemini?) -> Client? {
        if let id = config?.clientId, let secret = config?.clientSecret { return Client(id: id, secret: secret) }
        if let id = Paths.env("GEMINI_OAUTH_CLIENT_ID"), let secret = Paths.env("GEMINI_OAUTH_CLIENT_SECRET") {
            return Client(id: id, secret: secret)
        }
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        let found = discover()
        cached = .some(found)
        return found
    }

    static func discover() -> Client? {
        for root in packageRoots() {
            if let c = scan(root) { return c }
        }
        return nil
    }

    /// Candidate @google/gemini-cli package directories.
    static func packageRoots() -> [URL] {
        let fm = FileManager.default
        var bins: [String] = (Paths.env("PATH") ?? "").split(separator: ":").map(String.init)
        bins += ["/opt/homebrew/bin", "/usr/local/bin", "~/.local/bin", "~/.npm-global/bin", "~/.bun/bin", "~/.volta/bin"]
            .map { Paths.expand($0).path }
        let nvm = Paths.home.appendingPathComponent(".nvm/versions/node")
        if let versions = try? fm.contentsOfDirectory(atPath: nvm.path) {
            bins += versions.map { nvm.appendingPathComponent("\($0)/bin").path }
        }

        var roots: [URL] = []
        for dir in bins {
            let bin = URL(fileURLWithPath: dir).appendingPathComponent("gemini")
            guard fm.fileExists(atPath: bin.path) else { continue }
            var url = bin.resolvingSymlinksInPath()
            // Walk up to the package root.
            for _ in 0..<6 {
                url.deleteLastPathComponent()
                let pkg = url.appendingPathComponent("package.json")
                if let j = Paths.readJSON(pkg), j.string("name") == "@google/gemini-cli" { roots.append(url); break }
            }
        }
        for prefix in ["/opt/homebrew/lib", "/usr/local/lib", "~/.npm-global/lib"] {
            let u = Paths.expand(prefix).appendingPathComponent("node_modules/@google/gemini-cli")
            if fm.fileExists(atPath: u.path) { roots.append(u) }
        }
        var seen = Set<String>()
        return roots.filter { seen.insert($0.path).inserted }
    }

    static func scan(_ root: URL) -> Client? {
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return nil }
        var jsFiles: [URL] = []
        for case let url as URL in e where url.pathExtension == "js" {
            jsFiles.append(url)
            if jsFiles.count > 20_000 { break }
        }
        // The constants live in code_assist/oauth2.js (or a bundle); check likely files first.
        jsFiles.sort { rank($0) < rank($1) }
        for url in jsFiles.prefix(4_000) {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  data.range(of: Data("GOCSPX-".utf8)) != nil else { continue }
            let text = String(decoding: data, as: UTF8.self)
            if let id = firstMatch(#"(\d+-[a-z0-9]+\.apps\.googleusercontent\.com)"#, in: text),
               let secret = firstMatch(#"(GOCSPX-[A-Za-z0-9_\-]+)"#, in: text) {
                return Client(id: id, secret: secret)
            }
        }
        return nil
    }

    private static func rank(_ url: URL) -> Int {
        let p = url.path
        if p.hasSuffix("code_assist/oauth2.js") { return 0 }
        if p.contains("/bundle/") || p.hasSuffix("gemini.js") { return 1 }
        if p.contains("gemini-cli-core") { return 2 }
        return 3
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }
}
