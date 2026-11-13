#if os(macOS)
import AppKit
import Combine
import SwiftUI
import UsageCore

@main
struct SlopUsageApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    // Everything lives in the status item + popover owned by AppDelegate.
    var body: some Scene {
        Settings { EmptyView() }
    }
}

/// Uses NSStatusItem + NSPopover rather than SwiftUI's MenuBarExtra: MenuBarExtra's window
/// doesn't resize when its content changes (the settings view got clipped), and doesn't
/// let us force a light/dark appearance.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: UsageStore!
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        store = UsageStore()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        }

        let host = NSHostingController(rootView: UsagePanel().environmentObject(store))
        host.sizingOptions = .preferredContentSize // popover follows the SwiftUI content's height
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true

        // objectWillChange fires *before* the change; hop to the next run loop pass to read new values.
        store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.render() }
            .store(in: &cancellables)
        render()
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            store.refreshIfStale()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func render() {
        popover.appearance = store.theme.appearance
        guard let button = statusItem?.button else { return }

        let values = store.labelSnapshots.map(\.peakPercent)
        let symbol = NSImage(systemSymbolName: "chart.bar.fill", accessibilityDescription: "AI usage")
        var image: NSImage?
        var title = ""

        if values.isEmpty {
            image = symbol
        } else {
            switch store.menuBarStyle {
            case .barsAndPercent: image = BarsIcon.make(values); title = store.peakText
            case .bars: image = BarsIcon.make(values)
            case .perProvider: title = store.perProviderText
            case .highest: image = symbol; title = store.peakText
            }
        }
        button.image = image
        button.title = title
        button.toolTip = store.labelSnapshots
            .map { "\($0.id.displayName): \($0.peakPercent.map(UsageFormat.percent) ?? "–")" }
            .joined(separator: "\n")
    }
}

/// A tiny template image: one vertical bar per provider, filled to its highest usage.
/// Template images are tinted by macOS, so it matches light and dark menu bars.
enum BarsIcon {
    static func make(_ values: [Double?]) -> NSImage {
        let barWidth: CGFloat = 4, gap: CGFloat = 2.5, height: CGFloat = 15
        let count = CGFloat(max(values.count, 1))
        let size = NSSize(width: count * barWidth + (count - 1) * gap, height: height)

        let image = NSImage(size: size, flipped: false) { _ in
            for (i, value) in values.enumerated() {
                let x = CGFloat(i) * (barWidth + gap)
                NSColor.black.withAlphaComponent(0.28).setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: barWidth, height: height), xRadius: 1.5, yRadius: 1.5).fill()
                guard let value, value > 0 else { continue }
                let filled = max(height * CGFloat(min(value, 100)) / 100, 2)
                NSColor.black.setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: barWidth, height: filled), xRadius: 1.5, yRadius: 1.5).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
#endif
