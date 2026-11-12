#if os(macOS)
import AppKit
import ServiceManagement
import SwiftUI
import UsageCore

// MARK: - Panel

struct UsagePanel: View {
    @EnvironmentObject var store: UsageStore
    @State private var showSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if showSettings {
                SettingsView(done: { showSettings = false })
            } else if store.snapshots.isEmpty {
                HStack {
                    Spacer()
                    if store.isRefreshing { ProgressView().controlSize(.small) } else { Text("No providers enabled").foregroundStyle(.secondary) }
                    Spacer()
                }
                .padding(24)
            } else {
                VStack(spacing: 8) {
                    ForEach(store.snapshots) { snap in
                        ProviderCard(snapshot: snap, now: store.now)
                    }
                }
                .padding(10)
            }
            Divider()
            footer
        }
        .frame(width: 340)
        .onAppear { store.refreshIfStale() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("AI Usage").font(.headline)
            Spacer()
            if store.isRefreshing {
                ProgressView().controlSize(.small)
            } else if let updated = store.lastUpdated {
                Text(updatedText(updated)).font(.caption).foregroundStyle(.secondary)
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

            Button {
                showSettings.toggle()
            } label: {
                Image(systemName: showSettings ? "xmark.circle" : "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Settings")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var footer: some View {
        HStack {
            Text("Refreshes every \(store.refreshMinutes) min").font(.caption).foregroundStyle(.secondary)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Circle().fill(snapshot.id.tint).frame(width: 8, height: 8)
                Text(snapshot.id.displayName).font(.system(size: 13, weight: .semibold))
                if let plan = snapshot.usage?.plan {
                    Text(plan)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                Spacer()
                if let source = snapshot.usage?.source, source != "live" {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help("Source: \(source)")
                }
            }

            switch snapshot.status {
            case .ok(let usage):
                ForEach(Array(usage.windows.enumerated()), id: \.offset) { _, window in
                    WindowRow(window: window, now: now)
                }
                ForEach(usage.notes, id: \.self) { note in
                    Text(note).font(.caption2).foregroundStyle(.secondary)
                }
            case .unavailable(let message):
                Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            case .failed(let message):
                Label {
                    Text(message).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.caption)
                .foregroundStyle(.orange)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
    }
}

struct WindowRow: View {
    let window: UsageWindow
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.label).font(.system(size: 12))
                Spacer()
                if let pct = window.usedPercent {
                    Text(UsageFormat.percent(pct))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.usage(pct))
                }
            }
            if let pct = window.usedPercent {
                UsageBar(percent: pct)
            }
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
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

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule()
                    .fill(Color.usage(percent))
                    .frame(width: max(geo.size.width * CGFloat(min(percent, 100) / 100), percent > 0 ? 4 : 0))
            }
        }
        .frame(height: 6)
    }
}

extension Color {
    static func usage(_ percent: Double) -> Color {
        if percent >= 90 { return .red }
        if percent >= 70 { return .orange }
        return .green
    }
}

extension ProviderID {
    var tint: Color {
        switch self {
        case .claude: return Color(red: 0.85, green: 0.47, blue: 0.34)
        case .codex: return Color(red: 0.06, green: 0.64, blue: 0.50)
        case .gemini: return Color(red: 0.26, green: 0.52, blue: 0.96)
        case .opencode: return Color(white: 0.55)
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var store: UsageStore
    let done: () -> Void
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Providers").font(.subheadline.weight(.semibold))
            ForEach(ProviderID.allCases) { id in
                Toggle(id.displayName, isOn: Binding(
                    get: { store.enabled.contains(id) },
                    set: { on in
                        if on { store.enabled.insert(id) } else { store.enabled.remove(id) }
                    }
                ))
                .toggleStyle(.checkbox)
            }

            Divider()

            Picker("Refresh every", selection: $store.refreshMinutes) {
                ForEach([1, 2, 5, 10, 15, 30], id: \.self) { Text("\($0) min").tag($0) }
            }
            Picker("Menu bar shows", selection: $store.menuBarStyle) {
                ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
            }

            Toggle("Launch at login", isOn: $launchAtLogin)
                .toggleStyle(.checkbox)
                .onChange(of: launchAtLogin) { on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        loginError = nil
                    } catch {
                        loginError = "Couldn't change login item: \(error.localizedDescription). Move the app to /Applications first."
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            if let loginError {
                Text(loginError).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack {
                Button("Edit config file…") { openConfig() }
                Spacer()
                Button("Done") { done() }.keyboardShortcut(.defaultAction)
            }
            Text("Config sets OpenCode Go limits and Gemini project overrides.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(12)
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
