#if os(macOS)
import AppKit
import ServiceManagement
import SwiftUI
import UsageCore

// MARK: - Colours

/// Explicit light/dark colours. Translucent `.primary` tints looked muddy on the dark
/// popover material, so cards, tracks and status colours are tuned per scheme.
struct Palette {
    let scheme: ColorScheme
    private var dark: Bool { scheme == .dark }

    var card: Color { dark ? Color.white.opacity(0.07) : Color.white.opacity(0.85) }
    var cardBorder: Color { dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08) }
    var track: Color { dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08) }
    var secondary: Color { dark ? Color.white.opacity(0.62) : Color.black.opacity(0.55) }
    var warning: Color { dark ? Color(red: 1.00, green: 0.72, blue: 0.32) : Color(red: 0.80, green: 0.45, blue: 0.00) }

    func usage(_ percent: Double) -> Color {
        if percent >= 90 { return dark ? Color(red: 1.00, green: 0.45, blue: 0.42) : Color(red: 0.84, green: 0.19, blue: 0.17) }
        if percent >= 70 { return warning }
        return dark ? Color(red: 0.36, green: 0.84, blue: 0.52) : Color(red: 0.13, green: 0.62, blue: 0.30)
    }

    func tint(_ id: ProviderID) -> Color {
        switch id {
        case .claude: return dark ? Color(red: 0.93, green: 0.56, blue: 0.43) : Color(red: 0.80, green: 0.40, blue: 0.27)
        case .codex: return dark ? Color(red: 0.25, green: 0.80, blue: 0.64) : Color(red: 0.05, green: 0.56, blue: 0.43)
        case .gemini: return dark ? Color(red: 0.48, green: 0.67, blue: 1.00) : Color(red: 0.18, green: 0.42, blue: 0.90)
        case .opencode: return dark ? Color(white: 0.72) : Color(white: 0.42)
        }
    }
}

// MARK: - Panel

struct UsagePanel: View {
    @EnvironmentObject var store: UsageStore
    @Environment(\.colorScheme) private var scheme
    @State private var showSettings = false

    var body: some View {
        let palette = Palette(scheme: scheme)
        VStack(alignment: .leading, spacing: 0) {
            header(palette)
            Divider()
            if showSettings {
                SettingsView(done: { showSettings = false })
            } else if store.snapshots.isEmpty {
                HStack {
                    Spacer()
                    if store.isRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("No providers enabled").foregroundStyle(palette.secondary)
                    }
                    Spacer()
                }
                .padding(28)
            } else {
                VStack(spacing: 8) {
                    ForEach(store.snapshots) { snap in
                        ProviderCard(snapshot: snap, now: store.now)
                    }
                }
                .padding(10)
            }
            Divider()
            footer(palette)
        }
        .frame(width: 340)
        // Report the full natural height so the popover grows/shrinks with the content.
        .fixedSize(horizontal: false, vertical: true)
    }

    private func header(_ palette: Palette) -> some View {
        HStack(spacing: 10) {
            Text(showSettings ? "Settings" : "AI Usage").font(.system(size: 13, weight: .semibold))
            Spacer()
            if !showSettings {
                if store.isRefreshing {
                    ProgressView().controlSize(.small)
                } else if let updated = store.lastUpdated {
                    Text(updatedText(updated)).font(.system(size: 11)).foregroundStyle(palette.secondary)
                }
                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(store.isRefreshing)
                .keyboardShortcut("r")
                .help("Refresh now (⌘R)")
            }
            Button {
                showSettings.toggle()
            } label: {
                Image(systemName: showSettings ? "chevron.backward" : "gearshape")
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(",")
            .help(showSettings ? "Back" : "Settings (⌘,)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func footer(_ palette: Palette) -> some View {
        HStack {
            Text("Refreshes every \(store.refreshMinutes) min").font(.system(size: 11)).foregroundStyle(palette.secondary)
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.borderless)
                .keyboardShortcut("q")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func updatedText(_ date: Date) -> String {
        let secs = Int(store.now.timeIntervalSince(date))
        return secs < 60 ? "Updated just now" : "Updated \(UsageFormat.countdown(to: store.now, from: date)) ago"
    }
}

// MARK: - Provider card

struct ProviderCard: View {
    let snapshot: ProviderSnapshot
    let now: Date
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme: scheme)
        let tint = palette.tint(snapshot.id)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(tint).frame(width: 8, height: 8)
                Text(snapshot.id.displayName).font(.system(size: 13, weight: .semibold))
                if let plan = snapshot.usage?.plan {
                    Text(plan)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(tint.opacity(scheme == .dark ? 0.22 : 0.14)))
                }
                Spacer()
                if let source = snapshot.usage?.source, source != "live" {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondary)
                        .help("Source: \(source)")
                }
            }

            switch snapshot.status {
            case .ok(let usage):
                ForEach(Array(usage.windows.enumerated()), id: \.offset) { _, window in
                    WindowRow(window: window, now: now)
                }
                ForEach(usage.notes, id: \.self) { note in
                    Text(note)
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .unavailable(let message):
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .failed(let message):
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(message).fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(palette.warning)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(palette.card)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(palette.cardBorder, lineWidth: 0.5))
        )
    }
}

struct WindowRow: View {
    let window: UsageWindow
    let now: Date
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme: scheme)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.label).font(.system(size: 12))
                Spacer()
                if let pct = window.usedPercent {
                    Text(UsageFormat.percent(pct))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.usage(pct))
                }
            }
            if let pct = window.usedPercent {
                UsageBar(percent: pct, fill: palette.usage(pct), track: palette.track)
            }
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.secondary)
                    .help(window.resetsAt.map { "Resets \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "")
            }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let d = window.detail { parts.append(d) }
        if let r = window.resetsAt {
            let countdown = UsageFormat.countdown(to: r, from: now)
            parts.append(countdown == "now" ? "Resetting now" : "Resets in \(countdown) · \(Self.resetClock(r, now: now))")
        }
        return parts.joined(separator: " · ")
    }

    /// "3:00 PM" today, otherwise "Sat 3:00 PM".
    private static func resetClock(_ date: Date, now: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDate(date, inSameDayAs: now) ? "h:mm a" : "EEE h:mm a"
        return f.string(from: date)
    }
}

struct UsageBar: View {
    let percent: Double
    let fill: Color
    let track: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule()
                    .fill(fill)
                    .frame(width: max(geo.size.width * CGFloat(min(percent, 100) / 100), percent > 0 ? 5 : 0))
            }
        }
        .frame(height: 6)
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var store: UsageStore
    @Environment(\.colorScheme) private var scheme
    let done: () -> Void
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        let palette = Palette(scheme: scheme)
        VStack(alignment: .leading, spacing: 14) {
            section("Appearance") {
                row("Theme") {
                    Picker("Theme", selection: $store.theme) {
                        ForEach(AppTheme.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 180)
                }
                row("Menu bar") {
                    Picker("Menu bar", selection: $store.menuBarStyle) {
                        ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
            }

            section("Providers") {
                ForEach(ProviderID.allCases) { id in
                    Toggle(isOn: Binding(
                        get: { store.enabled.contains(id) },
                        set: { on in
                            if on { store.enabled.insert(id) } else { store.enabled.remove(id) }
                        }
                    )) {
                        HStack(spacing: 6) {
                            Circle().fill(palette.tint(id)).frame(width: 7, height: 7)
                            Text(id.displayName)
                        }
                    }
                    .toggleStyle(.checkbox)
                }
            }

            section("General") {
                row("Refresh every") {
                    Picker("Refresh every", selection: $store.refreshMinutes) {
                        ForEach([1, 2, 5, 10, 15, 30], id: \.self) { Text("\($0) min").tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .toggleStyle(.checkbox)
                    .onChange(of: launchAtLogin) { on in setLaunchAtLogin(on) }
                if let loginError {
                    Text(loginError)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Edit config file…") { openConfig() }
                    Spacer()
                    Button("Done") { done() }.keyboardShortcut(.defaultAction)
                }
                Text("The config file sets OpenCode Go limits and a Gemini project override.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 12))
        .padding(12)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette(scheme: scheme).secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(label)
            Spacer()
            control()
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        let current = SMAppService.mainApp.status == .enabled
        guard on != current else { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Couldn't change the login item (\(error.localizedDescription)). Move the app to /Applications first."
            launchAtLogin = current
        }
    }

    private func openConfig() {
        let url = AppConfig.fileURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let template = """
            {
              "opencode": { "fiveHourLimit": 12, "weeklyLimit": 30, "monthlyLimit": 60 },
              "gemini": {}
            }

            """
            try? template.write(to: url, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(url)
    }
}
#endif
