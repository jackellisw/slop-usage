#if !os(macOS)
// The menu bar app is macOS-only; this keeps `swift build` working elsewhere (CI / Linux)
// so the shared UsageCore library and CLI can still be built and tested.
@main
struct SlopUsageStub {
    static func main() {
        print("Slop Usage is a macOS menu bar app. Use the `slop-usage` CLI on this platform.")
    }
}
#endif
