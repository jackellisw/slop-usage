import Foundation

public enum ProviderID: String, CaseIterable, Codable, Sendable, Identifiable {
    case claude, codex, gemini, opencode

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "ChatGPT / Codex"
        case .gemini: return "Gemini"
        case .opencode: return "OpenCode"
        }
    }

    /// One-letter tag used in the compact menu bar label.
    public var shortTag: String {
        switch self {
        case .claude: return "C"
        case .codex: return "G"
        case .gemini: return "Gm"
        case .opencode: return "O"
        }
    }
}

/// One rate-limit window, e.g. "Session (5h)" at 40%.
public struct UsageWindow: Sendable, Hashable, Codable {
    public var label: String
    /// 0–100. `nil` when there is no known cap (e.g. pay-as-you-go spend).
    public var usedPercent: Double?
    public var resetsAt: Date?
    /// Extra text such as "$4.20 of $12.00".
    public var detail: String?

    public init(label: String, usedPercent: Double?, resetsAt: Date? = nil, detail: String? = nil) {
        self.label = label
        self.usedPercent = usedPercent.map { min(max($0, 0), 100) }
        self.resetsAt = resetsAt
        self.detail = detail
    }
}

public struct ProviderUsage: Sendable, Codable {
    public var plan: String?
    public var windows: [UsageWindow]
    public var notes: [String]
    /// Where the numbers came from ("live", "last Codex session", "local history"...).
    public var source: String

    public init(plan: String? = nil, windows: [UsageWindow] = [], notes: [String] = [], source: String = "live") {
        self.plan = plan
        self.windows = windows
        self.notes = notes
        self.source = source
    }
}

public enum ProviderStatus: Sendable {
    case ok(ProviderUsage)
    /// Not installed / not signed in. Shown greyed out, not as an error.
    case unavailable(String)
    case failed(String)
}

public struct ProviderSnapshot: Sendable, Identifiable {
    public var id: ProviderID
    public var status: ProviderStatus
    public var fetchedAt: Date

    public init(id: ProviderID, status: ProviderStatus, fetchedAt: Date = Date()) {
        self.id = id
        self.status = status
        self.fetchedAt = fetchedAt
    }

    public var usage: ProviderUsage? {
        if case .ok(let u) = status { return u }
        return nil
    }

    /// Highest percentage across this provider's windows — the one closest to a limit.
    public var peakPercent: Double? {
        usage?.windows.compactMap(\.usedPercent).max()
    }
}

public struct UsageError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public protocol UsageProvider: Sendable {
    var id: ProviderID { get }
    func fetch() async throws -> ProviderStatus
}
