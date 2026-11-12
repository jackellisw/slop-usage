import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Loose JSON access (these are undocumented APIs; tolerate shape drift)

public typealias JSON = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func dict(_ key: String) -> JSON? { self[key] as? JSON }
    func array(_ key: String) -> [JSON]? { self[key] as? [JSON] }
    func string(_ key: String) -> String? { self[key] as? String }

    func double(_ key: String) -> Double? {
        switch self[key] {
        case let v as Double: return v
        case let v as Int: return Double(v)
        case let v as NSNumber: return v.doubleValue
        case let v as String: return Double(v)
        default: return nil
        }
    }

    func bool(_ key: String) -> Bool? {
        switch self[key] {
        case let v as Bool: return v
        case let v as NSNumber: return v.boolValue
        default: return nil
        }
    }
}

func parseJSONObject(_ data: Data) throws -> JSON {
    guard let obj = try JSONSerialization.jsonObject(with: data) as? JSON else {
        throw UsageError("Unexpected response format")
    }
    return obj
}

// MARK: - Dates

enum Dates {
    /// ISO-8601 with or without (any number of) fractional-second digits.
    static func iso(_ string: String?) -> Date? {
        guard var s = string, !s.isEmpty else { return nil }
        if let r = s.range(of: #"\.\d+"#, options: .regularExpression) { s.removeSubrange(r) }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    /// Unix timestamp in seconds or milliseconds.
    static func epoch(_ value: Double?) -> Date? {
        guard let v = value, v > 0 else { return nil }
        return Date(timeIntervalSince1970: v > 1e12 ? v / 1000 : v)
    }
}

// MARK: - HTTP

public struct HTTPStatusError: LocalizedError, Sendable {
    public let status: Int
    public let body: String
    public var errorDescription: String? {
        let snippet = body.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160)
        return "HTTP \(status)" + (snippet.isEmpty ? "" : ": \(snippet)")
    }
}

enum HTTP {
    static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var req = request
        req.timeoutInterval = 20
        return try await withCheckedThrowingContinuation { cont in
            URLSession.shared.dataTask(with: req) { data, response, error in
                if let error {
                    cont.resume(throwing: error)
                } else if let http = response as? HTTPURLResponse {
                    cont.resume(returning: (data ?? Data(), http))
                } else {
                    cont.resume(throwing: UsageError("No HTTP response"))
                }
            }.resume()
        }
    }

    static func json(_ request: URLRequest) async throws -> JSON {
        let (data, response) = try await send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw HTTPStatusError(status: response.statusCode, body: String(decoding: data.prefix(400), as: UTF8.self))
        }
        return try parseJSONObject(data)
    }
}

// MARK: - Files / processes

enum Paths {
    static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    static func env(_ key: String) -> String? {
        guard let v = ProcessInfo.processInfo.environment[key], !v.isEmpty else { return nil }
        return v
    }

    static func expand(_ path: String) -> URL {
        if path.hasPrefix("~/") { return home.appendingPathComponent(String(path.dropFirst(2))) }
        return URL(fileURLWithPath: path)
    }

    static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    static func readJSON(_ url: URL) -> JSON? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? parseJSONObject(data)
    }
}

enum Shell {
    /// Runs an executable and returns trimmed stdout, or nil on non-zero exit.
    static func run(_ executable: String, _ args: [String], timeout: TimeInterval = 10) -> String? {
        guard FileManager.default.isExecutableFile(atPath: executable) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()
        guard p.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Formatting helpers shared by the app and CLI

public enum UsageFormat {
    public static func money(_ value: Double, currency: String = "USD") -> String {
        let symbol = currency.uppercased() == "USD" ? "$" : currency.uppercased() + " "
        return symbol + String(format: "%.2f", value)
    }

    public static func percent(_ value: Double) -> String {
        "\(Int(value.rounded()))%"
    }

    /// "2h 14m", "3d 4h", "12m", "now".
    public static func countdown(to date: Date, from now: Date = Date()) -> String {
        let secs = Int(date.timeIntervalSince(now))
        if secs <= 0 { return "now" }
        let d = secs / 86_400, h = (secs % 86_400) / 3_600, m = (secs % 3_600) / 60
        if d > 0 { return h > 0 ? "\(d)d \(h)h" : "\(d)d" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(max(m, 1))m"
    }

    public static func windowLabel(seconds: Double) -> String {
        let s = Int(seconds)
        switch s {
        case 18_000: return "5-hour"
        case 86_400: return "Daily"
        case 604_800: return "Weekly"
        default:
            if s >= 86_400 && s % 86_400 == 0 { return "\(s / 86_400)-day" }
            if s >= 3_600 { return "\(Int((seconds / 3_600).rounded()))-hour" }
            return "\(max(s / 60, 1))-min"
        }
    }

    static func titleCase(_ s: String) -> String {
        s.replacingOccurrences(of: "_", with: " ")
            .split(separator: " ")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}
