import Foundation

/// Fetches every enabled provider concurrently.
public struct UsageService: Sendable {
    public let providers: [UsageProvider]

    public init(enabled: Set<ProviderID> = Set(ProviderID.allCases), config: AppConfig = .load()) {
        let all: [UsageProvider] = [
            ClaudeProvider(),
            CodexProvider(),
            GeminiProvider(config: config.gemini),
            OpenCodeProvider(config: config.opencode),
        ]
        providers = all.filter { enabled.contains($0.id) }
    }

    public func fetchAll() async -> [ProviderSnapshot] {
        await withTaskGroup(of: ProviderSnapshot.self) { group in
            for p in providers {
                group.addTask { await Self.fetch(p) }
            }
            var results: [ProviderSnapshot] = []
            for await r in group { results.append(r) }
            let order = providers.map(\.id)
            return results.sorted { order.firstIndex(of: $0.id)! < order.firstIndex(of: $1.id)! }
        }
    }

    public static func fetch(_ provider: UsageProvider) async -> ProviderSnapshot {
        do {
            return ProviderSnapshot(id: provider.id, status: try await provider.fetch())
        } catch {
            return ProviderSnapshot(id: provider.id, status: .failed(error.localizedDescription))
        }
    }
}
