import Foundation
import SQLite3

/// A notification captured from macOS Notification Center's database.
struct CapturedNotification: Identifiable, Equatable {
    let id: Int64
    let bundleID: String
    let title: String
    let subtitle: String
    let body: String
    let date: Date
}

/// Watches the Notification Center SQLite database (read-only) and reports new rows.
///
/// macOS has no public API to observe other apps' notifications, but `usernoted` persists
/// every delivered notification to a SQLite DB. Reading it requires Full Disk Access.
final class NotificationSource {
    enum Status: Equatable {
        case starting
        case running(path: String)
        case noAccess          // DB exists but TCC blocks us -> needs Full Disk Access
        case notFound          // no known DB location on this macOS version
        case error(String)
    }

    var onNew: (([CapturedNotification]) -> Void)?
    var onStatus: ((Status) -> Void)?
    private(set) var status: Status = .starting { didSet { if status != oldValue { report(status) } } }

    private let queue = DispatchQueue(label: "notch.source")
    private var db: OpaquePointer?
    private var lastSeen: Int64 = -1
    private var timer: DispatchSourceTimer?

    static var candidatePaths: [String] {
        var paths = [NSHomeDirectory() + "/Library/Group Containers/group.com.apple.usernoted/db2/db"]
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        if confstr(_CS_DARWIN_USER_DIR, &buf, buf.count) > 0 {   // pre-Sequoia location
            paths.append(String(cString: buf) + "com.apple.notificationcenter/db2/db")
        }
        return paths
    }

    func start(pollInterval: TimeInterval = 0.75) {
        queue.async { [weak self] in
            guard let self else { return }
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.schedule(deadline: .now(), repeating: pollInterval, leeway: .milliseconds(100))
            t.setEventHandler { [weak self] in self?.poll() }
            t.resume()
            self.timer = t
        }
    }

    /// Most recent notifications already in the DB (for the history menu at launch).
    func recent(limit: Int) -> [CapturedNotification] {
        queue.sync {
            guard openIfNeeded() else { return [] }
            return query("SELECT rec_id, data, delivered_date FROM record ORDER BY rec_id DESC LIMIT \(limit)")
        }
    }

    // MARK: - Private

    private func report(_ s: Status) {
        DispatchQueue.main.async { self.onStatus?(s) }
    }

    private func openIfNeeded() -> Bool {
        if db != nil { return true }
        let fm = FileManager.default
        var sawBlocked = false
        for path in Self.candidatePaths {
            // Directory listing fails with EPERM when TCC blocks us; fileExists can't tell the difference.
            let dir = (path as NSString).deletingLastPathComponent
            if (try? fm.contentsOfDirectory(atPath: dir)) == nil {
                if fm.fileExists(atPath: (dir as NSString).deletingLastPathComponent) { sawBlocked = true }
                continue
            }
            guard fm.fileExists(atPath: path) else { continue }
            var handle: OpaquePointer?
            if sqlite3_open_v2(path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK {
                sqlite3_busy_timeout(handle, 500)
                db = handle
                status = .running(path: path)
                return true
            }
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(handle)
            if msg.contains("authorization") || msg.contains("permission") { sawBlocked = true; continue }
            status = .error(msg)
            return false
        }
        status = sawBlocked ? .noAccess : .notFound
        return false
    }

    private func closeDB() {
        if let db { sqlite3_close(db) }
        db = nil
    }

    private func poll() {
        guard openIfNeeded() else { return }
        if lastSeen < 0 {
            // First successful open: start from "now", don't replay history as banners.
            lastSeen = scalar("SELECT IFNULL(MAX(rec_id), 0) FROM record") ?? 0
            return
        }
        let rows = query("SELECT rec_id, data, delivered_date FROM record WHERE rec_id > \(lastSeen) ORDER BY rec_id ASC")
        if let maxID = rows.map(\.id).max() { lastSeen = maxID }
        let fresh = rows.filter { !($0.title.isEmpty && $0.body.isEmpty) }
        if !fresh.isEmpty {
            DispatchQueue.main.async { self.onNew?(fresh) }
        }
    }

    private func scalar(_ sql: String) -> Int64? {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { handleError(); return nil }
        return sqlite3_step(stmt) == SQLITE_ROW ? sqlite3_column_int64(stmt, 0) : nil
    }

    private func query(_ sql: String) -> [CapturedNotification] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { handleError(); return [] }
        var out: [CapturedNotification] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { handleError(); break }
            let id = sqlite3_column_int64(stmt, 0)
            guard let blob = sqlite3_column_blob(stmt, 1) else { continue }
            let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, 1)))
            let delivered = sqlite3_column_type(stmt, 2) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, 2)
            if let n = Self.decode(id: id, data: data, delivered: delivered) { out.append(n) }
        }
        return out
    }

    private func handleError() {
        // Schema changes, DB replaced by usernoted, etc. Reopen on next tick.
        let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
        NSLog("Notch: sqlite error: \(msg)")
        closeDB()
    }

    /// The `data` column is a binary plist: { app: bundleID, req: { titl, subt, body, date, ... }, date: ... }
    static func decode(id: Int64, data: Data, delivered: Double?) -> CapturedNotification? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        let req = plist["req"] as? [String: Any] ?? [:]
        func str(_ k: String) -> String { (req[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let ts = delivered ?? (req["date"] as? Double) ?? (plist["date"] as? Double)
        return CapturedNotification(
            id: id,
            bundleID: plist["app"] as? String ?? "",
            title: str("titl"),
            subtitle: str("subt"),
            body: str("body"),
            date: ts.map { Date(timeIntervalSinceReferenceDate: $0) } ?? Date()
        )
    }
}
