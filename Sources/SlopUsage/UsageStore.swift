#if os(macOS)
import AppKit
import Foundation
import ServiceManagement
import UsageCore

enum MenuBarStyle: String, CaseIterable, Identifiable {
    case barsAndPercent, bars, perProvider, highest

    var id: String { rawValue }
    var title: String {
        switch self {
        case .barsAndPercent: return "Bars + highest %"
        case .bars: return "Bars only"
        case .perProvider: return "% per provider"
        case .highest: return "Highest % only"
        }
    }
}

enum AppTheme: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
    /// nil = follow macOS.
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var snapshots: [ProviderSnapshot] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastUpdated: Date?
    /// Ticks every 30s so "resets in…" countdowns stay current.
    @Published private(set) var now = Date()

    // UI state lives here rather than in SwiftUI `@State`: on the macOS 27 SDK `@State` is a
    // macro whose plugin ships only with full Xcode, so `@State` breaks Command Line Tools builds.
    @Published var showSettings = false {
        didSet { if showSettings { syncLaunchAtLogin() } }
    }
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published private(set) var loginError: String?

    @Published var refreshMinutes: Int {
        didSet { defaults.set(refreshMinutes, forKey: Keys.refresh); scheduleTimer() }
    }
    @Published var menuBarStyle: MenuBarStyle {
        didSet { defaults.set(menuBarStyle.rawValue, forKey: Keys.style) }
    }
    @Published var theme: AppTheme {
        didSet { defaults.set(theme.rawValue, forKey: Keys.theme) }
    }
    @Published var enabled: Set<ProviderID> {
        didSet {
            defaults.set(ProviderID.allCases.filter { !enabled.contains($0) }.map(\.rawValue), forKey: Keys.disabled)
            snapshots.removeAll { !enabled.contains($0.id) }
            Task { await refresh() }
        }
    }

    private enum Keys {
        static let refresh = "refreshMinutes", style = "menuBarStyle", theme = "theme", disabled = "disabledProviders"
    }
    private let defaults = UserDefaults.standard
    private var refreshTimer: Timer?
    private var clockTimer: Timer?

    init() {
        let stored = UserDefaults.standard
        let mins = stored.integer(forKey: Keys.refresh)
        refreshMinutes = mins > 0 ? mins : 5
        menuBarStyle = MenuBarStyle(rawValue: stored.string(forKey: Keys.style) ?? "") ?? .barsAndPercent
        theme = AppTheme(rawValue: stored.string(forKey: Keys.theme) ?? "") ?? .system
        let disabled = Set((stored.stringArray(forKey: Keys.disabled) ?? []).compactMap(ProviderID.init(rawValue:)))
        enabled = Set(ProviderID.allCases).subtracting(disabled)

        scheduleTimer()
        clockTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.now = Date() }
        }
        _ = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 5_000_000_000) // let the network come back
                await self?.refresh()
            }
        }
        Task { await refresh() }
    }

    private func scheduleTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(refreshMinutes * 60), repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
    }

    func refreshIfStale() {
        if let lastUpdated, Date().timeIntervalSince(lastUpdated) < 60 { return }
        Task { await refresh() }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let service = UsageService(enabled: enabled, config: AppConfig.load())
        let fresh = await service.fetchAll()

        // If a provider that was working fails transiently (network blip), keep showing the
        // last good numbers with a note rather than blanking the card.
        snapshots = fresh.map { new in
            guard case .failed(let message) = new.status,
                  let old = snapshots.first(where: { $0.id == new.id }),
                  var usage = old.usage else { return new }
            usage.notes.removeAll { $0.hasPrefix("Refresh failed") }
            usage.notes.append("Refresh failed: \(message)")
            return ProviderSnapshot(id: new.id, status: .ok(usage), fetchedAt: old.fetchedAt)
        }
        lastUpdated = Date()
        now = Date()
    }

    // MARK: Launch at login

    private func syncLaunchAtLogin() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ on: Bool) {
        guard on != (SMAppService.mainApp.status == .enabled) else { return syncLaunchAtLogin() }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Couldn't change the login item (\(error.localizedDescription)). Move the app to /Applications first."
        }
        syncLaunchAtLogin()
    }

    // MARK: Menu bar label data

    /// Snapshots worth showing in the menu bar (skips providers you aren't signed in to).
    var labelSnapshots: [ProviderSnapshot] {
        snapshots.filter {
            if case .unavailable = $0.status { return false }
            return true
        }
    }

    var peak: Double? { labelSnapshots.compactMap(\.peakPercent).max() }

    var peakText: String { peak.map(UsageFormat.percent) ?? "–" }

    var perProviderText: String {
        let parts = labelSnapshots.map { s in
            "\(s.id.shortTag) " + (s.peakPercent.map { String(Int($0.rounded())) } ?? "–")
        }
        return parts.isEmpty ? "–" : parts.joined(separator: " · ")
    }
}
#endif
