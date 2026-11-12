import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Minimal read-only SQLite access, loaded with dlopen so the package needs no
/// SQLite headers or module maps (works the same on macOS and Linux).
enum SQLite {
    private typealias OpenV2 = @convention(c) (UnsafePointer<CChar>?, UnsafeMutablePointer<OpaquePointer?>?, Int32, UnsafePointer<CChar>?) -> Int32
    private typealias Prepare = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, Int32, UnsafeMutablePointer<OpaquePointer?>?, UnsafeMutablePointer<UnsafePointer<CChar>?>?) -> Int32
    private typealias Step = @convention(c) (OpaquePointer?) -> Int32
    private typealias ColumnCount = @convention(c) (OpaquePointer?) -> Int32
    private typealias ColumnType = @convention(c) (OpaquePointer?, Int32) -> Int32
    private typealias ColumnDouble = @convention(c) (OpaquePointer?, Int32) -> Double
    private typealias ColumnText = @convention(c) (OpaquePointer?, Int32) -> UnsafePointer<UInt8>?
    private typealias Finalize = @convention(c) (OpaquePointer?) -> Int32
    private typealias Close = @convention(c) (OpaquePointer?) -> Int32
    private typealias ErrMsg = @convention(c) (OpaquePointer?) -> UnsafePointer<CChar>?
    private typealias BusyTimeout = @convention(c) (OpaquePointer?, Int32) -> Int32

    private struct API {
        let open: OpenV2, prepare: Prepare, step: Step, columnCount: ColumnCount
        let columnType: ColumnType, columnDouble: ColumnDouble, columnText: ColumnText
        let finalize: Finalize, close: Close, errmsg: ErrMsg, busyTimeout: BusyTimeout
    }

    private static let api: API? = {
        let names = ["/usr/lib/libsqlite3.dylib", "libsqlite3.dylib", "libsqlite3.so.0", "libsqlite3.so"]
        guard let h = names.lazy.compactMap({ dlopen($0, RTLD_NOW) }).first else { return nil }
        func sym<T>(_ name: String, _: T.Type) -> T? {
            dlsym(h, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let open = sym("sqlite3_open_v2", OpenV2.self),
              let prepare = sym("sqlite3_prepare_v2", Prepare.self),
              let step = sym("sqlite3_step", Step.self),
              let columnCount = sym("sqlite3_column_count", ColumnCount.self),
              let columnType = sym("sqlite3_column_type", ColumnType.self),
              let columnDouble = sym("sqlite3_column_double", ColumnDouble.self),
              let columnText = sym("sqlite3_column_text", ColumnText.self),
              let finalize = sym("sqlite3_finalize", Finalize.self),
              let close = sym("sqlite3_close", Close.self),
              let errmsg = sym("sqlite3_errmsg", ErrMsg.self),
              let busy = sym("sqlite3_busy_timeout", BusyTimeout.self) else { return nil }
        return API(open: open, prepare: prepare, step: step, columnCount: columnCount, columnType: columnType,
                   columnDouble: columnDouble, columnText: columnText, finalize: finalize, close: close,
                   errmsg: errmsg, busyTimeout: busy)
    }()

    enum Value { case number(Double), text(String), null }

    /// Runs a query against a database opened read-only and returns every row.
    static func query(_ path: String, _ sql: String) throws -> [[Value]] {
        guard let api else { throw UsageError("SQLite library not available") }
        var db: OpaquePointer?
        let SQLITE_OPEN_READONLY: Int32 = 0x1
        guard api.open(path, &db, SQLITE_OPEN_READONLY, nil) == 0, let db else {
            if let db { _ = api.close(db) }
            throw UsageError("Couldn't open \(path)")
        }
        defer { _ = api.close(db) }
        _ = api.busyTimeout(db, 3000)

        var stmt: OpaquePointer?
        guard api.prepare(db, sql, -1, &stmt, nil) == 0, let stmt else {
            throw UsageError("SQLite: " + (api.errmsg(db).map { String(cString: $0) } ?? "prepare failed"))
        }
        defer { _ = api.finalize(stmt) }

        let SQLITE_ROW: Int32 = 100, SQLITE_DONE: Int32 = 101
        var rows: [[Value]] = []
        let cols = api.columnCount(stmt)
        while true {
            let rc = api.step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else {
                throw UsageError("SQLite: " + (api.errmsg(db).map { String(cString: $0) } ?? "step failed (\(rc))"))
            }
            var row: [Value] = []
            for i in 0..<cols {
                switch api.columnType(stmt, i) {
                case 1, 2: row.append(.number(api.columnDouble(stmt, i)))
                case 3: row.append(api.columnText(stmt, i).map { .text(String(cString: $0)) } ?? .null)
                default: row.append(.null)
                }
            }
            rows.append(row)
        }
        return rows
    }
}

extension SQLite.Value {
    var double: Double? {
        switch self {
        case .number(let d): return d
        case .text(let s): return Double(s)
        case .null: return nil
        }
    }
    var string: String? {
        if case .text(let s) = self { return s }
        return nil
    }
}
