#if os(macOS)
import AppKit
import SwiftUI
import UsageCore

@main
struct SlopUsageApp: App {
    @StateObject private var store = UsageStore()

    var body: some Scene {
        MenuBarExtra {
            UsagePanel()
                .environmentObject(store)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarLabel: View {
    @ObservedObject var store: UsageStore

    var body: some View {
        let values = store.labelSnapshots.map(\.peakPercent)
        if values.isEmpty {
            Image(systemName: "chart.bar.fill")
        } else {
            switch store.menuBarStyle {
            case .barsAndPercent:
                HStack(spacing: 4) {
                    Image(nsImage: BarsIcon.make(values))
                    Text(store.peakText)
                }
            case .bars:
                Image(nsImage: BarsIcon.make(values))
            case .perProvider:
                Text(store.perProviderText)
            case .highest:
                HStack(spacing: 4) {
                    Image(systemName: "chart.bar.fill")
                    Text(store.peakText)
                }
            }
        }
    }
}

/// A tiny template image: one vertical bar per provider, filled to its highest usage.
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
        image.isTemplate = true // adapts to light/dark menu bars
        return image
    }
}
#endif
