import Foundation

/// Optional overrides read from `~/.config/slop-usage/config.json`. Every field is optional.
///
/// ```json
/// {
///   "opencode": { "fiveHourLimit": 12, "weeklyLimit": 30, "monthlyLimit": 60 },
///   "gemini":   { "project": "my-gcp-project" }
/// }
/// ```
public struct AppConfig: Codable, Sendable {
    public struct OpenCode: Codable, Sendable {
        /// Dollar caps for the OpenCode Go plan's rolling windows.
        public var fiveHourLimit: Double?
        public var weeklyLimit: Double?
        public var monthlyLimit: Double?
        /// Override the data directory (defaults to ~/.local/share/opencode).
        public var dataDir: String?
    }

    public struct Gemini: Codable, Sendable {
        /// Google Cloud project to query quota for (defaults to the one Gemini CLI onboarded).
        public var project: String?
        /// OAuth client used to refresh an expired Gemini CLI token. Normally discovered
        /// automatically from the installed Gemini CLI.
        public var clientId: String?
        public var clientSecret: String?
    }

    public var opencode: OpenCode?
    public var gemini: Gemini?

    public init(opencode: OpenCode? = nil, gemini: Gemini? = nil) {
        self.opencode = opencode
        self.gemini = gemini
    }

    public static var fileURL: URL {
        if let xdg = Paths.env("XDG_CONFIG_HOME") {
            return URL(fileURLWithPath: xdg).appendingPathComponent("slop-usage/config.json")
        }
        return Paths.home.appendingPathComponent(".config/slop-usage/config.json")
    }

    public static func load() -> AppConfig {
        guard let data = try? Data(contentsOf: fileURL),
              let cfg = try? JSONDecoder().decode(AppConfig.self, from: data) else { return AppConfig() }
        return cfg
    }
}
