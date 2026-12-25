import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public struct PomoDatabaseVersion: Equatable, Sendable {
    public let dataVersion: Int64
    public let totalChanges: Int64

    public init(dataVersion: Int64, totalChanges: Int64) {
        self.dataVersion = dataVersion
        self.totalChanges = totalChanges
    }
}

public enum PomoDatabaseError: Error, LocalizedError {
    case open(String)
    case statement(String)

    public var errorDescription: String? {
        switch self {
        case .open(let message): return "Cannot open database: \(message)"
        case .statement(let message): return "Database error: \(message)"
        }
    }
}

public enum PomoStorage {
    public static let iCloudContainerID = "iCloud.com.qqiwei.pomo"
    private static let folderBookmarkKey = "pomo.sharedFolder.bookmark"
    private static var activeScopedURL: URL?

    private static var bookmarkCreationOptions: URL.BookmarkCreationOptions {
        #if os(macOS)
        return [.withSecurityScope]
        #else
        return [.minimalBookmark]
        #endif
    }

    private static var bookmarkResolutionOptions: URL.BookmarkResolutionOptions {
        #if os(macOS)
        return [.withSecurityScope]
        #else
        return []
        #endif
    }

    public static func savedSharedFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: folderBookmarkKey) else {
            return nil
        }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: bookmarkResolutionOptions,
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return nil }
        if activeScopedURL != url {
            activeScopedURL?.stopAccessingSecurityScopedResource()
            _ = url.startAccessingSecurityScopedResource()
            activeScopedURL = url
        }
        return url
    }

    @discardableResult
    public static func setSharedFolder(_ url: URL) throws -> StorageInfo {
        _ = url.startAccessingSecurityScopedResource()
        let data = try url.bookmarkData(
            options: bookmarkCreationOptions,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        UserDefaults.standard.set(data, forKey: folderBookmarkKey)
        if activeScopedURL != url {
            activeScopedURL?.stopAccessingSecurityScopedResource()
        }
        activeScopedURL = url
        return StorageInfo(
            url: localDatabaseURL(), kind: .sharedFolder, syncFolder: url
        )
    }

    public static func clearSharedFolder() {
        UserDefaults.standard.removeObject(forKey: folderBookmarkKey)
        activeScopedURL?.stopAccessingSecurityScopedResource()
        activeScopedURL = nil
    }

    public static func defaultLocalURL() -> URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("pomo", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("pomo.db")
    }

    /// The local SQLite database always lives on this device; a shared folder
    /// only carries append-only per-device sync logs.
    public static func localDatabaseURL() -> URL {
        if let override = ProcessInfo.processInfo.environment["POMO_DB"], !override.isEmpty {
            let expanded = (override as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded)
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            return url
        }
        return defaultLocalURL()
    }

    private static func migrateLegacyDatabaseIfNeeded(
        syncFolder: URL, localURL: URL
    ) {
        let fm = FileManager.default
        let legacy = syncFolder.appendingPathComponent("pomo.db")
        guard !fm.fileExists(atPath: localURL.path),
              fm.fileExists(atPath: legacy.path) else { return }
        try? fm.createDirectory(
            at: localURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? fm.copyItem(at: legacy, to: localURL)
    }

    /// Resolve this device's local database plus the optional shared sync
    /// folder. Priority for sync folder: manually chosen shared folder, then
    /// automatic iCloud ubiquity container.
    public static func resolve() -> StorageInfo {
        let localURL = localDatabaseURL()
        if let folder = savedSharedFolder() {
            migrateLegacyDatabaseIfNeeded(syncFolder: folder, localURL: localURL)
            return StorageInfo(
                url: localURL, kind: .sharedFolder, syncFolder: folder
            )
        }
        if let container = FileManager.default.url(forUbiquityContainerIdentifier: nil)
            ?? FileManager.default.url(forUbiquityContainerIdentifier: iCloudContainerID)
        {
            let docs = container.appendingPathComponent("Documents", isDirectory: true)
            try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
            migrateLegacyDatabaseIfNeeded(syncFolder: docs, localURL: localURL)
            return StorageInfo(url: localURL, kind: .iCloud, syncFolder: docs)
        }
        let isOverride = !(ProcessInfo.processInfo.environment["POMO_DB"] ?? "").isEmpty
        return StorageInfo(url: localURL, kind: isOverride ? .customPath : .local)
    }
}

public final class PomoDatabase {
    public static let validStates = ["workday", "holiday", "vacation"]
    public static let maxCategoryLength = 24

    private let url: URL
    private let syncDeviceID: String?
    private var db: OpaquePointer?
    private let calendar = Calendar.current
    private var transactionDepth = 0

    public init(url: URL, syncDeviceID: String? = nil) throws {
        self.url = url
        self.syncDeviceID = syncDeviceID
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(url.path, &db, flags, nil) != SQLITE_OK {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            sqlite3_close(db)
            db = nil
            throw PomoDatabaseError.open(message)
        }
        try execute("PRAGMA busy_timeout = 5000")
        try execute("PRAGMA journal_mode = DELETE")
        try migrate()
        try ensureSchema()
        try seedSettings()
        try syncCatalog()
        if let syncDeviceID {
            try initializeSync(deviceID: syncDeviceID)
        }
    }

    deinit {
        sqlite3_close(db)
    }

    // MARK: - Low level helpers

    private func errorMessage() -> String {
        db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
    }

    private func execute(_ sql: String, _ args: [Any?] = []) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw PomoDatabaseError.statement(errorMessage())
        }
        defer { sqlite3_finalize(statement) }
        try bind(statement, args)
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else {
            throw PomoDatabaseError.statement(errorMessage())
        }
    }

    private func query<T>(
        _ sql: String,
        _ args: [Any?] = [],
        map: (OpaquePointer) -> T
    ) throws -> [T] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw PomoDatabaseError.statement(errorMessage())
        }
        defer { sqlite3_finalize(statement) }
        try bind(statement, args)
        var rows: [T] = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_ROW {
                rows.append(map(statement!))
            } else if result == SQLITE_DONE {
                break
            } else {
                throw PomoDatabaseError.statement(errorMessage())
            }
        }
        return rows
    }

    /// Changes from other connections (`PRAGMA data_version`) plus this
    /// connection's own modifications (`sqlite3_total_changes64`).
    public func changeVersion() -> PomoDatabaseVersion {
        let external = (try? query("PRAGMA data_version") { statement in
            sqlite3_column_int64(statement, 0)
        }.first) ?? 0
        return PomoDatabaseVersion(
            dataVersion: external,
            totalChanges: sqlite3_total_changes64(db)
        )
    }

    private func bind(_ statement: OpaquePointer?, _ args: [Any?]) throws {
        for (offset, value) in args.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case nil:
                sqlite3_bind_null(statement, index)
            case let text as String:
                sqlite3_bind_text(statement, index, text, -1, SQLITE_TRANSIENT)
            case let double as Double:
                sqlite3_bind_double(statement, index, double)
            case let int as Int:
                sqlite3_bind_int64(statement, index, Int64(int))
            case let bool as Bool:
                sqlite3_bind_int64(statement, index, bool ? 1 : 0)
            default:
                sqlite3_bind_text(statement, index, "\(value!)", -1, SQLITE_TRANSIENT)
            }
        }
    }

    private func columnText(_ statement: OpaquePointer?, _ index: Int32) -> String? {
        guard let pointer = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: pointer)
    }

    @discardableResult
    private func transaction<T>(_ body: () throws -> T) throws -> T {
        if transactionDepth > 0 {
            return try body()
        }
        try execute("BEGIN IMMEDIATE")
        transactionDepth = 1
        do {
            let result = try body()
            transactionDepth = 0
            try execute("COMMIT")
            return result
        } catch {
            transactionDepth = 0
            try? execute("ROLLBACK")
            throw error
        }
    }

    // MARK: - Schema / migration

    private func tableColumns(_ table: String) throws -> Set<String> {
        let rows = try query("PRAGMA table_info(\(table))") { statement in
            self.columnText(statement, 1) ?? ""
        }
        return Set(rows)
    }

    private func migrate() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS pomos (
            id        TEXT PRIMARY KEY,
            at        TEXT NOT NULL,
            minutes   REAL NOT NULL,
            tag       TEXT,
            mark      TEXT,
            days_done INTEGER NOT NULL DEFAULT 0
        )
        """)
        try execute("CREATE TABLE IF NOT EXISTS runtime (key TEXT PRIMARY KEY, value TEXT)")
        let oldMeta = try query(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name='meta'"
        ) { _ in true }.first ?? false
        if oldMeta {
            try execute(
                "INSERT OR IGNORE INTO runtime(key, value) "
                    + "SELECT key, value FROM meta WHERE key NOT IN "
                    + "('running_id', 'running_pid', 'ui_running_id', 'days_cursor_at', 'days_cursor_id')"
            )
            try execute("DROP TABLE meta")
        }
        var columns = try tableColumns("pomos")
        if !columns.contains("minutes"), columns.contains("mins") {
            try execute("ALTER TABLE pomos RENAME COLUMN mins TO minutes")
            columns.remove("mins")
            columns.insert("minutes")
        }
        if !columns.contains("days_done") {
            try execute("ALTER TABLE pomos ADD COLUMN days_done INTEGER NOT NULL DEFAULT 0")
            columns.insert("days_done")
        }
        if columns.contains("done") {
            try execute("DELETE FROM pomos WHERE done = 0")
            try execute("DROP INDEX IF EXISTS idx_pomos_done_at")
            try execute("DROP INDEX IF EXISTS idx_pomos_days_done")
            try execute("ALTER TABLE pomos DROP COLUMN done")
        }
        try execute("UPDATE pomos SET tag = NULL WHERE tag IS NOT NULL AND LOWER(tag) = 'null'")
        try execute("UPDATE pomos SET mark = NULL WHERE mark IS NOT NULL AND LOWER(mark) = 'null'")
        try execute("CREATE TABLE IF NOT EXISTS states (since TEXT PRIMARY KEY, state TEXT NOT NULL)")
        let stateColumns = try tableColumns("states")
        if !stateColumns.contains("since"), stateColumns.contains("at") {
            try execute("ALTER TABLE states RENAME COLUMN at TO since")
        }
        // workday now covers Mon-Fri and Sat/Sun; weekends are derived from
        // the calendar in state breakdowns (settings.split_weekends).
        try execute("UPDATE states SET state = 'workday' WHERE state = 'weekend'")
    }

    private func ensureSchema() throws {
        try execute("""
        CREATE TABLE IF NOT EXISTS days (
            day TEXT NOT NULL,
            hour INTEGER NOT NULL,
            minutes REAL NOT NULL DEFAULT 0,
            PRIMARY KEY (day, hour)
        )
        """)
        try execute("""
        CREATE TABLE IF NOT EXISTS tags (
            tag TEXT NOT NULL PRIMARY KEY,
            aggregated INTEGER NOT NULL DEFAULT 0
        )
        """)
        try execute("""
        CREATE TABLE IF NOT EXISTS marks (
            mark TEXT NOT NULL PRIMARY KEY,
            aggregated INTEGER NOT NULL DEFAULT 0
        )
        """)
        try execute("CREATE TABLE IF NOT EXISTS runtime (key TEXT PRIMARY KEY, value TEXT)")
        try execute("""
        CREATE TABLE IF NOT EXISTS settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        )
        """)
        try execute("CREATE INDEX IF NOT EXISTS idx_pomos_at ON pomos(at)")
        try execute("CREATE INDEX IF NOT EXISTS idx_pomos_days_done ON pomos(days_done)")
        try execute("UPDATE settings SET value = 'workday' WHERE key = 'initial_state' AND value = 'weekend'")
        try execute("""
        CREATE TABLE IF NOT EXISTS applied_events (
            event_id TEXT PRIMARY KEY,
            hlc TEXT NOT NULL,
            device_id TEXT NOT NULL,
            type TEXT NOT NULL,
            event_json TEXT NOT NULL,
            local INTEGER NOT NULL DEFAULT 0,
            exported INTEGER NOT NULL DEFAULT 0,
            received_at TEXT NOT NULL
        )
        """)
        try execute("""
        CREATE TABLE IF NOT EXISTS sync_state (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        )
        """)
        try execute(
            "CREATE INDEX IF NOT EXISTS idx_applied_events_export "
                + "ON applied_events(local, exported)"
        )
    }

    private func seedSettings() throws {
        let defaults: [(String, String)] = [
            ("initial_state", "vacation"),
            ("split_weekends", "1"),
            ("appearance", "light"),
            ("ui_scale", "small"),
            ("language", "zh"),
            ("lookup_days", "7"),
            ("histogram_min_days", "14"),
            ("max_duration_minutes", "1440"),
            ("poll_seconds", "5"),
            ("kill_grace_seconds", "3"),
            ("label_width", "10"),
            ("progress_bar_width", "24"),
            ("share_bar_width", "18"),
        ]
        for (key, value) in defaults {
            try execute(
                "INSERT INTO settings(key, value) VALUES(?, ?) ON CONFLICT(key) DO NOTHING",
                [key, value]
            )
        }
    }

    // MARK: - Meta / settings

    private func meta(_ key: String) throws -> String? {
        try query("SELECT value FROM runtime WHERE key = ?", [key]) {
            self.columnText($0, 0)
        }.first ?? nil
    }

    private func setMeta(_ key: String, _ value: String) throws {
        try execute(
            "INSERT INTO runtime(key, value) VALUES(?, ?) "
                + "ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            [key, value]
        )
    }

    private func deleteMeta(_ keys: [String]) throws {
        for key in keys {
            try execute("DELETE FROM runtime WHERE key = ?", [key])
        }
    }

    public func settingBool(_ key: String, default defaultValue: Bool) throws -> Bool {
        guard let raw = try setting(key)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else { return defaultValue }
        switch raw {
        case "1", "true", "yes", "on": return true
        case "0", "false", "no", "off": return false
        default: return defaultValue
        }
    }

    public func setting(_ key: String) throws -> String? {
        try query("SELECT value FROM settings WHERE key = ?", [key]) {
            self.columnText($0, 0)
        }.first ?? nil
    }

    public func lookupDays() throws -> Double {
        guard let raw = try setting("lookup_days"), let value = Double(raw) else { return 7.0 }
        return max(0.1, min(3650, value))
    }

    public func settingDouble(_ key: String, default def: Double) throws -> Double {
        guard let raw = try setting(key), let value = Double(raw) else { return def }
        return value
    }

    public func setSetting(_ key: String, value: String) throws {
        try execute(
            "INSERT INTO settings(key, value) VALUES(?, ?) "
                + "ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            [key, value]
        )
    }

    // MARK: - Catalogue

    public func tags() throws -> [CatalogItem] {
        try query("SELECT tag, aggregated FROM tags ORDER BY tag") { statement in
            CatalogItem(
                name: self.columnText(statement, 0) ?? "",
                aggregated: sqlite3_column_int(statement, 1) != 0
            )
        }
    }

    public func marks() throws -> [CatalogItem] {
        try query("SELECT mark, aggregated FROM marks ORDER BY mark") { statement in
            CatalogItem(
                name: self.columnText(statement, 0) ?? "",
                aggregated: sqlite3_column_int(statement, 1) != 0
            )
        }
    }

    public func ensureTag(_ name: String?) throws {
        guard let value = normalizedCategory(name) else { return }
        let exists = try query(
            "SELECT 1 FROM tags WHERE tag = ? LIMIT 1", [value], map: { _ in true }
        ).first != nil
        if exists { return }
        try transaction {
            try execute(
                "INSERT INTO tags(tag, aggregated) VALUES(?, 0) ON CONFLICT(tag) DO NOTHING",
                [value]
            )
            _ = try appendLocalEvent(
                type: PomoEventType.catalogAdded, kind: "tag", name: value
            )
        }
    }

    public func pendingTag() throws -> String? {
        let value = try meta("pending_tag")
        guard let value, !value.isEmpty, value.lowercased() != "null" else { return nil }
        return String(value.prefix(Self.maxCategoryLength))
    }

    public func pendingMark() throws -> String? {
        let value = try meta("pending_mark")
        guard let value, !value.isEmpty, value.lowercased() != "null" else { return nil }
        return String(value.prefix(Self.maxCategoryLength))
    }

    public func setPendingTag(_ name: String?) throws {
        if let value = normalizedCategory(name) {
            try setMeta("pending_tag", value)
        } else {
            try deleteMeta(["pending_tag"])
        }
    }

    public func setPendingMark(_ name: String?) throws {
        if let value = normalizedCategory(name) {
            try setMeta("pending_mark", value)
        } else {
            try deleteMeta(["pending_mark"])
        }
    }

    public func clearPending() throws {
        try deleteMeta(["pending_tag", "pending_mark"])
    }

    public func deleteTag(_ name: String) throws {
        try transaction {
            try execute("UPDATE pomos SET tag = NULL WHERE tag = ?", [name])
            try execute("DELETE FROM tags WHERE tag = ?", [name])
            _ = try appendLocalEvent(
                type: PomoEventType.catalogDeleted, kind: "tag", name: name
            )
        }
        try rebuildDays()
    }

    public func deleteMark(_ name: String) throws {
        try transaction {
            try execute("UPDATE pomos SET mark = NULL WHERE mark = ?", [name])
            try execute("DELETE FROM marks WHERE mark = ?", [name])
            _ = try appendLocalEvent(
                type: PomoEventType.catalogDeleted, kind: "mark", name: name
            )
        }
        try rebuildDays()
    }

    public func ensureMark(_ name: String?) throws {
        guard let value = normalizedCategory(name) else { return }
        let exists = try query(
            "SELECT 1 FROM marks WHERE mark = ? LIMIT 1", [value], map: { _ in true }
        ).first != nil
        if exists { return }
        try transaction {
            try execute(
                "INSERT INTO marks(mark, aggregated) VALUES(?, 0) ON CONFLICT(mark) DO NOTHING",
                [value]
            )
            _ = try appendLocalEvent(
                type: PomoEventType.catalogAdded, kind: "mark", name: value
            )
        }
    }

    private func normalizedCategory(_ name: String?) -> String? {
        guard let value = name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty, value.lowercased() != "null" else { return nil }
        let limited = String(value.prefix(Self.maxCategoryLength))
        return limited.isEmpty ? nil : limited
    }

    private func syncCatalog() throws {
        try execute(
            "INSERT INTO tags(tag, aggregated) "
                + "SELECT DISTINCT tag, 0 FROM pomos "
                + "WHERE tag IS NOT NULL AND tag <> '' AND LOWER(tag) <> 'null' "
                + "ON CONFLICT(tag) DO NOTHING"
        )
        try execute(
            "INSERT INTO marks(mark, aggregated) "
                + "SELECT DISTINCT mark, 0 FROM pomos "
                + "WHERE mark IS NOT NULL AND mark <> '' AND LOWER(mark) <> 'null' "
                + "ON CONFLICT(mark) DO NOTHING"
        )
        try execute(
            "UPDATE tags SET aggregated = 1 WHERE aggregated <> 1 AND tag IN ("
                + "SELECT DISTINCT tag FROM pomos "
                + "WHERE days_done = 1 AND tag IS NOT NULL AND tag <> '' "
                + "AND LOWER(tag) <> 'null')"
        )
        try execute(
            "UPDATE marks SET aggregated = 1 WHERE aggregated <> 1 AND mark IN ("
                + "SELECT DISTINCT mark FROM pomos "
                + "WHERE days_done = 1 AND mark IS NOT NULL AND mark <> '' "
                + "AND LOWER(mark) <> 'null')"
        )
    }

    // MARK: - States

    public func stateHistory() throws -> [StateSwitch] {
        try query("SELECT since, state FROM states ORDER BY since") { statement in
            let raw = (self.columnText(statement, 1) ?? "vacation").lowercased()
            return StateSwitch(
                since: PomoDate.parse(self.columnText(statement, 0) ?? "") ?? Date(),
                state: raw == "weekend" ? "workday" : raw
            )
        }
    }

    public func initialState() throws -> String {
        let raw = (try setting("initial_state") ?? "vacation").lowercased()
        let normalized = raw == "weekend" ? "workday" : raw
        return Self.validStates.contains(normalized) ? normalized : "vacation"
    }

    private func normalizeState(_ state: String) -> String {
        let value = state.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return value == "weekend" ? "workday" : value
    }

    public func currentState() throws -> String {
        try stateHistory().last?.state ?? initialState()
    }

    @discardableResult
    public func setState(_ state: String) throws -> Bool {
        let state = normalizeState(state)
        guard Self.validStates.contains(state) else {
            throw PomoDatabaseError.statement("unknown state: \(state)")
        }
        let history = try stateHistory()
        let current: String
        if let lastState = history.last?.state {
            current = lastState
        } else {
            current = try initialState()
        }
        if current == state { return false }
        if let last = history.last {
            let hasRunning = try activeSession() != nil
            let hasNewPomo = try query(
                "SELECT 1 FROM pomos WHERE at >= ? LIMIT 1",
                [PomoDate.iso(last.since)], map: { _ in true }
            ).first != nil
            if !hasRunning && !hasNewPomo {
                try transaction {
                    try execute(
                        "UPDATE states SET state = ? WHERE since = ?",
                        [state, PomoDate.iso(last.since)]
                    )
                    _ = try appendLocalEvent(
                        type: PomoEventType.stateChanged,
                        since: PomoEventTime.string(last.since), state: state
                    )
                }
                return true
            }
        }
        var stamp = Date()
        while try query(
            "SELECT 1 FROM states WHERE since = ? LIMIT 1", [PomoDate.iso(stamp)],
            map: { _ in true }
        ).first != nil {
            stamp = stamp.addingTimeInterval(1)
        }
        try transaction {
            try execute(
                "INSERT INTO states(since, state) VALUES(?, ?)", [PomoDate.iso(stamp), state]
            )
            _ = try appendLocalEvent(
                type: PomoEventType.stateChanged,
                since: PomoEventTime.string(stamp), state: state
            )
        }
        return true
    }

    /// Write the very first states row when the table is still empty.
    public func initializeState(_ state: String, since: Date = Date()) throws {
        let state = normalizeState(state)
        guard Self.validStates.contains(state) else {
            throw PomoDatabaseError.statement("unknown state: \(state)")
        }
        guard try stateHistory().isEmpty else { return }
        var stamp = since
        while try query(
            "SELECT 1 FROM states WHERE since = ? LIMIT 1", [PomoDate.iso(stamp)],
            map: { _ in true }
        ).first != nil {
            stamp = stamp.addingTimeInterval(1)
        }
        try transaction {
            try execute(
                "INSERT INTO states(since, state) VALUES(?, ?)", [PomoDate.iso(stamp), state]
            )
            _ = try appendLocalEvent(
                type: PomoEventType.stateChanged,
                since: PomoEventTime.string(stamp), state: state
            )
        }
    }

    private func stateAt(
        _ history: [StateSwitch], _ moment: Date, initial: String
    ) -> String {
        var result = initial
        for item in history {
            if item.since <= moment {
                result = item.state
            } else {
                break
            }
        }
        return result.lowercased() == "weekend" ? "workday" : result
    }

    // MARK: - Sessions

    private func runningDict() throws -> [String: Any]? {
        guard let raw = try meta("running"), let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any],
              let id = dict["id"] as? String,
              let atText = dict["at"] as? String,
              let at = PomoDate.parse(atText)
        else { return nil }
        var normalized = dict
        normalized["id"] = id
        normalized["at"] = PomoDate.iso(at)
        return normalized
    }

    private func saveRunning(_ dict: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: dict, options: [])
        guard let raw = String(data: data, encoding: .utf8) else { return }
        try setMeta("running", raw)
    }

    public func activeSession() throws -> ActiveSession? {
        guard let dict = try runningDict(),
              let id = dict["id"] as? String,
              let atText = dict["at"] as? String,
              let startedAt = PomoDate.parse(atText)
        else { return nil }
        let target = (dict["minutes"] as? Double) ?? ((dict["minutes"] as? NSNumber)?.doubleValue ?? 0)
        return ActiveSession(
            id: id,
            startedAt: startedAt,
            targetMinutes: target,
            tag: dict["tag"] as? String,
            mark: dict["mark"] as? String,
            flow: target <= 0
        )
    }

    /// A fresh app launch invalidates an unfinished session (equivalent to discard).
    public func discardStaleRunning() throws {
        try deleteMeta(["running"])
    }

    public func startSession(
        targetMinutes: Double?, tag: String?, mark: String?
    ) throws -> ActiveSession {
        let id = UUID().uuidString
        let now = Date()
        let cleanTag = normalizedCategory(tag)
        let cleanMark = normalizedCategory(mark)
        let minutes = targetMinutes ?? 0
        try transaction {
            try ensureTag(cleanTag)
            try ensureMark(cleanMark)
            var dict: [String: Any] = [
                "id": id,
                "at": PomoDate.iso(now),
                "minutes": minutes,
            ]
            dict["tag"] = cleanTag ?? NSNull()
            dict["mark"] = cleanMark ?? NSNull()
            try saveRunning(dict)
        }
        return ActiveSession(
            id: id, startedAt: now, targetMinutes: minutes,
            tag: cleanTag, mark: cleanMark, flow: minutes <= 0
        )
    }

    public func setActiveTag(_ tag: String?) throws {
        guard let active = try activeSession(), var dict = try runningDict() else { return }
        let value = normalizedCategory(tag)
        try ensureTag(value)
        dict["tag"] = value ?? NSNull()
        try saveRunning(dict)
        _ = active
    }

    public func setActiveMark(_ mark: String?) throws {
        guard let active = try activeSession(), var dict = try runningDict() else { return }
        let value = normalizedCategory(mark)
        try ensureMark(value)
        dict["mark"] = value ?? NSNull()
        try saveRunning(dict)
        _ = active
    }

    @discardableResult
    public func stopActive(discard: Bool = false, at now: Date = Date()) throws -> Double? {
        guard let active = try activeSession() else { return nil }
        let elapsed = max(0, (now.timeIntervalSince(active.startedAt) / 60.0))
        let rounded = (elapsed * 100).rounded() / 100
        try transaction {
            if !discard {
                try ensureTag(active.tag)
                try ensureMark(active.mark)
                try execute(
                    "INSERT INTO pomos(id, at, minutes, tag, mark, days_done) "
                        + "VALUES(?, ?, ?, ?, ?, 0)",
                    [active.id, PomoDate.iso(active.startedAt), rounded, active.tag, active.mark]
                )
                _ = try appendLocalEvent(
                    type: PomoEventType.sessionRecorded,
                    sessionID: active.id,
                    startedAt: PomoEventTime.string(active.startedAt),
                    endedAt: PomoEventTime.string(now),
                    minutes: rounded,
                    tag: active.tag,
                    mark: active.mark,
                    flow: active.flow,
                    targetMinutes: active.targetMinutes
                )
            }
            try deleteMeta(["running"])
        }
        return rounded
    }

    // MARK: - Days rollup

    public static func splitMinutes(start: Date, minutes: Double) -> [String: Double] {
        var buckets: [String: Double] = [:]
        var remaining = minutes
        var cursor = start
        var guardCount = 0
        let calendar = Calendar.current
        while remaining > 1e-9 && guardCount < 10000 {
            guardCount += 1
            let comps = calendar.dateComponents(
                [.year, .month, .day, .hour], from: cursor
            )
            guard let hourStart = calendar.date(from: comps),
                  let hourEnd = calendar.date(byAdding: .hour, value: 1, to: hourStart)
            else { break }
            let available = hourEnd.timeIntervalSince(cursor) / 60.0
            if available <= 0 {
                cursor = hourEnd
                continue
            }
            let take = min(remaining, available)
            let day = PomoDate.dayString(hourStart)
            let hour = comps.hour ?? 0
            buckets["\(day)#\(hour)", default: 0] += take
            remaining -= take
            cursor = cursor.addingTimeInterval(take * 60)
        }
        return buckets
    }

    public func hasUnfoldedPomos() throws -> Bool {
        try query("SELECT 1 FROM pomos WHERE days_done = 0 LIMIT 1") { _ in true }.first != nil
    }

    public func foldDays() throws {
        let pending = try query(
            "SELECT id, at, minutes FROM pomos "
                + "WHERE days_done = 0 ORDER BY at, id"
        ) { statement in
            (
                self.columnText(statement, 0) ?? "",
                PomoDate.parse(self.columnText(statement, 1) ?? "") ?? Date(),
                sqlite3_column_double(statement, 2)
            )
        }
        try transaction {
            if !pending.isEmpty {
                var totals: [String: (String, Int, Double)] = [:]
                for row in pending {
                    for (key, value) in Self.splitMinutes(start: row.1, minutes: row.2) {
                        let parts = key.split(separator: "#", maxSplits: 1)
                        let day = String(parts[0])
                        let hour = Int(parts[1]) ?? 0
                        var existing = totals[key] ?? (day, hour, 0)
                        existing.2 += value
                        totals[key] = existing
                    }
                }
                for (_, bucket) in totals {
                    try execute(
                        "INSERT INTO days(day, hour, minutes) VALUES(?, ?, ?) "
                            + "ON CONFLICT(day, hour) DO UPDATE SET "
                            + "minutes = minutes + excluded.minutes",
                        [bucket.0, bucket.1, bucket.2]
                    )
                }
                for row in pending {
                    try execute("UPDATE pomos SET days_done = 1 WHERE id = ?", [row.0])
                }
            }
            try syncCatalog()
        }
    }

    // MARK: - Backend queries

    private func filterClause(_ filter: PomoFilter) -> (String, [Any?]) {
        var clauses: [String] = []
        var args: [Any?] = []
        if let tag = filter.tag {
            if tag.isEmpty {
                clauses.append("tag IS NULL")
            } else {
                clauses.append("tag = ?")
                args.append(tag)
            }
        }
        if let mark = filter.mark {
            if mark.isEmpty {
                clauses.append("mark IS NULL")
            } else {
                clauses.append("mark = ?")
                args.append(mark)
            }
        }
        if let start = filter.atStart {
            clauses.append("at >= ?")
            args.append(PomoDate.iso(start))
        }
        if let end = filter.atEnd {
            clauses.append("at <= ?")
            args.append(PomoDate.iso(end))
        }
        if filter.atStart == nil, filter.atEnd == nil, let days = filter.lastDays {
            let start = Date().addingTimeInterval(-days * 86400)
            clauses.append("at >= ?")
            args.append(PomoDate.iso(start))
        }
        if clauses.isEmpty { return ("", []) }
        return (" WHERE " + clauses.joined(separator: " AND "), args)
    }

    public func fetchRows(filter: PomoFilter) throws -> [PomoRow] {
        let (whereSQL, args) = filterClause(filter)
        return try query(
            "SELECT id, at, minutes, tag, mark, days_done FROM pomos"
                + whereSQL + " ORDER BY at DESC, rowid DESC",
            args
        ) { statement in
            PomoRow(
                id: self.columnText(statement, 0) ?? "",
                at: PomoDate.parse(self.columnText(statement, 1) ?? "") ?? Date(),
                minutes: sqlite3_column_double(statement, 2),
                tag: self.columnText(statement, 3),
                mark: self.columnText(statement, 4),
                daysDone: sqlite3_column_int(statement, 5) != 0
            )
        }
    }

    public func daysSummary(
        filter: PomoFilter, groupBy: String, splitWeekends: Bool = true
    ) throws -> [DaySummaryRow] {
        let rows = try fetchRows(filter: filter)
        let history = try stateHistory()
        let initial = try initialState()
        var grouped: [String: (Int, Double)] = [:]
        for row in rows {
            let key: String
            if groupBy == "state" {
                var state = stateAt(history, row.at, initial: initial)
                if state == "weekend" { state = "workday" }
                if state == "workday", splitWeekends, calendar.isDateInWeekend(row.at) {
                    state = "weekend"
                }
                key = state
            } else if groupBy == "mark" {
                key = (row.mark?.isEmpty ?? true) ? "(no mark)" : (row.mark ?? "(no mark)")
            } else {
                key = (row.tag?.isEmpty ?? true) ? "(no tag)" : (row.tag ?? "(no tag)")
            }
            var current = grouped[key] ?? (0, 0)
            current.0 += 1
            current.1 += row.minutes
            grouped[key] = current
        }
        let total = rows.reduce(0) { $0 + $1.minutes }
        return grouped.map { key, value in
            DaySummaryRow(
                key: key,
                count: value.0,
                totalMinutes: value.1,
                share: total > 0 ? value.1 / total : 0
            )
        }.sorted { lhs, rhs in
            if lhs.totalMinutes == rhs.totalMinutes { return lhs.key < rhs.key }
            return lhs.totalMinutes > rhs.totalMinutes
        }
    }

    @discardableResult
    public func deleteRows(ids: [String]) throws -> Int {
        guard !ids.isEmpty else { return 0 }
        let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
        let rows = try query(
            "SELECT id, at, minutes, tag, mark, days_done FROM pomos "
                + "WHERE id IN (\(placeholders))",
            ids
        ) { statement in
            PomoRow(
                id: self.columnText(statement, 0) ?? "",
                at: PomoDate.parse(self.columnText(statement, 1) ?? "") ?? Date(),
                minutes: sqlite3_column_double(statement, 2),
                tag: self.columnText(statement, 3),
                mark: self.columnText(statement, 4),
                daysDone: sqlite3_column_int(statement, 5) != 0
            )
        }
        guard !rows.isEmpty else { return 0 }
        var subtract: [String: (String, Int, Double)] = [:]
        for row in rows where row.daysDone {
            for (key, value) in Self.splitMinutes(start: row.at, minutes: row.minutes) {
                let parts = key.split(separator: "#", maxSplits: 1)
                let day = String(parts[0])
                let hour = Int(parts[1]) ?? 0
                var existing = subtract[key] ?? (day, hour, 0)
                existing.2 += value
                subtract[key] = existing
            }
        }
        try transaction {
            for (_, bucket) in subtract {
                try execute(
                    "UPDATE days SET minutes = MAX(0.0, minutes - ?) "
                        + "WHERE day = ? AND hour = ?",
                    [bucket.2, bucket.0, bucket.1]
                )
            }
            try execute("DELETE FROM days WHERE minutes <= 0.000001")
            for row in rows {
                try execute("DELETE FROM pomos WHERE id = ?", [row.id])
                _ = try appendLocalEvent(
                    type: PomoEventType.sessionDeleted, sessionID: row.id
                )
            }
            let tags = Set(rows.compactMap { $0.tag?.isEmpty == false ? $0.tag : nil })
            for tag in tags {
                if try query(
                    "SELECT 1 FROM pomos WHERE tag = ? LIMIT 1", [tag], map: { _ in true }
                ).first == nil {
                    let existed = try query(
                        "SELECT 1 FROM tags WHERE tag = ? LIMIT 1", [tag], map: { _ in true }
                    ).first != nil
                    try execute("DELETE FROM tags WHERE tag = ?", [tag])
                    if existed {
                        _ = try appendLocalEvent(
                            type: PomoEventType.catalogDeleted, kind: "tag", name: tag
                        )
                    }
                }
            }
            let marks = Set(rows.compactMap { $0.mark?.isEmpty == false ? $0.mark : nil })
            for mark in marks {
                if try query(
                    "SELECT 1 FROM pomos WHERE mark = ? LIMIT 1", [mark], map: { _ in true }
                ).first == nil {
                    let existed = try query(
                        "SELECT 1 FROM marks WHERE mark = ? LIMIT 1", [mark], map: { _ in true }
                    ).first != nil
                    try execute("DELETE FROM marks WHERE mark = ?", [mark])
                    if existed {
                        _ = try appendLocalEvent(
                            type: PomoEventType.catalogDeleted, kind: "mark", name: mark
                        )
                    }
                }
            }
        }
        return rows.count
    }

    public func importPomoRow(_ row: PomoRow) throws {
        try ensureTag(row.tag)
        try ensureMark(row.mark)
        try execute(
            "INSERT OR IGNORE INTO pomos(id, at, minutes, tag, mark, days_done) "
                + "VALUES(?, ?, ?, ?, ?, 0)",
            [row.id, PomoDate.iso(row.at), row.minutes, row.tag, row.mark]
        )
    }

    public func importState(_ item: StateSwitch) throws {
        try execute(
            "INSERT OR IGNORE INTO states(since, state) VALUES(?, ?)",
            [PomoDate.iso(item.since), item.state]
        )
    }

    public func rebuildDays() throws {
        try execute("DELETE FROM days")
        try execute("UPDATE pomos SET days_done = 0")
        try foldDays()
    }

    @discardableResult
    public func deleteRows(filter: PomoFilter) throws -> Int {
        let rows = try fetchRows(filter: filter)
        guard !rows.isEmpty else { return 0 }
        var subtract: [String: (String, Int, Double)] = [:]
        for row in rows where row.daysDone {
            for (key, value) in Self.splitMinutes(start: row.at, minutes: row.minutes) {
                let parts = key.split(separator: "#", maxSplits: 1)
                let day = String(parts[0])
                let hour = Int(parts[1]) ?? 0
                var existing = subtract[key] ?? (day, hour, 0)
                existing.2 += value
                subtract[key] = existing
            }
        }
        try transaction {
            for (_, bucket) in subtract {
                try execute(
                    "UPDATE days SET minutes = MAX(0.0, minutes - ?) "
                        + "WHERE day = ? AND hour = ?",
                    [bucket.2, bucket.0, bucket.1]
                )
            }
            try execute("DELETE FROM days WHERE minutes <= 0.000001")
            for row in rows {
                try execute("DELETE FROM pomos WHERE id = ?", [row.id])
                _ = try appendLocalEvent(
                    type: PomoEventType.sessionDeleted, sessionID: row.id
                )
            }
            if let tag = filter.tag, !tag.isEmpty {
                let existed = try query(
                    "SELECT 1 FROM tags WHERE tag = ? LIMIT 1", [tag], map: { _ in true }
                ).first != nil
                try execute("DELETE FROM tags WHERE tag = ?", [tag])
                if existed {
                    _ = try appendLocalEvent(
                        type: PomoEventType.catalogDeleted, kind: "tag", name: tag
                    )
                }
            }
            if let mark = filter.mark, !mark.isEmpty {
                let existed = try query(
                    "SELECT 1 FROM marks WHERE mark = ? LIMIT 1", [mark], map: { _ in true }
                ).first != nil
                try execute("DELETE FROM marks WHERE mark = ?", [mark])
                if existed {
                    _ = try appendLocalEvent(
                        type: PomoEventType.catalogDeleted, kind: "mark", name: mark
                    )
                }
            }
        }
        return rows.count
    }

    // MARK: - Append-only event sync

    private func syncValue(_ key: String) throws -> String? {
        try query("SELECT value FROM sync_state WHERE key = ?", [key]) {
            self.columnText($0, 0)
        }.first ?? nil
    }

    private func setSyncValue(_ key: String, _ value: String) throws {
        try execute(
            "INSERT INTO sync_state(key, value) VALUES(?, ?) "
                + "ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            [key, value]
        )
    }

    private func loadLocalHLC() throws -> PomoHLC? {
        guard let raw = try syncValue("hlc") else { return nil }
        return PomoHLC(string: raw)
    }

    private func insertEvent(_ event: PomoEvent, local: Bool, exported: Bool) throws {
        let json = try PomoSyncCodec.encodeEvent(event)
        try execute(
            "INSERT OR IGNORE INTO applied_events("
                + "event_id, hlc, device_id, type, event_json, local, exported, received_at"
                + ") VALUES(?, ?, ?, ?, ?, ?, ?, ?)",
            [
                event.eventID, event.hlc, event.deviceID, event.type, json,
                local, exported, PomoEventTime.string(Date()),
            ]
        )
    }

    @discardableResult
    private func appendLocalEvent(
        type: String,
        sessionID: String? = nil,
        startedAt: String? = nil,
        endedAt: String? = nil,
        minutes: Double? = nil,
        tag: String? = nil,
        mark: String? = nil,
        flow: Bool? = nil,
        targetMinutes: Double? = nil,
        since: String? = nil,
        state: String? = nil,
        kind: String? = nil,
        name: String? = nil
    ) throws -> PomoEvent? {
        guard let deviceID = syncDeviceID else { return nil }
        return try transaction {
            let now = Date()
            let hlc = PomoHLC.tick(
                last: try loadLocalHLC(), wallMillis: PomoEventTime.millis(now)
            )
            let event = PomoEvent(
                eventID: UUID().uuidString.lowercased(),
                hlc: hlc.string,
                deviceID: deviceID,
                type: type,
                sessionID: sessionID,
                startedAt: startedAt,
                endedAt: endedAt,
                minutes: minutes,
                tag: tag,
                mark: mark,
                flow: flow,
                targetMinutes: targetMinutes,
                since: since,
                state: state,
                kind: kind,
                name: name
            )
            try insertEvent(event, local: true, exported: false)
            try setSyncValue("hlc", hlc.string)
            return event
        }
    }

    private func initializeSync(deviceID: String) throws {
        if try syncValue("legacy_baseline") != "1" {
            let legacyEvents = try legacyBaselineEvents()
            let now = PomoEventTime.millis(Date())
            let maxLegacy = legacyEvents.compactMap { $0.hlcValue?.millis }.max() ?? 0
            try transaction {
                for event in legacyEvents {
                    try insertEvent(event, local: true, exported: false)
                }
                try setSyncValue("legacy_baseline", "1")
                let current = try loadLocalHLC()
                if current == nil || maxLegacy >= (current?.millis ?? 0) {
                    let millis = max(now, maxLegacy + 1)
                    try setSyncValue(
                        "hlc", PomoHLC(millis: millis, counter: 0).string
                    )
                }
            }
        } else if try loadLocalHLC() == nil {
            try setSyncValue(
                "hlc",
                PomoHLC(millis: PomoEventTime.millis(Date()), counter: 0).string
            )
        }
    }

    /// Deterministic baseline events for data created before event sourcing
    /// existed (or imported from an old shared pomo.db). Multiple devices
    /// migrating the same legacy database produce identical event IDs.
    private func legacyBaselineEvents() throws -> [PomoEvent] {
        var events: [PomoEvent] = []
        let legacyDevice = "legacy"
        func legacyHLC(_ date: Date?) -> String {
            let millis = date.map(PomoEventTime.millis) ?? 1
            return PomoHLC(millis: max(1, millis), counter: 0).string
        }
        for item in try tags() {
            events.append(PomoEvent(
                eventID: "legacy:tag:\(item.name)", hlc: legacyHLC(nil),
                deviceID: legacyDevice, type: PomoEventType.catalogAdded,
                kind: "tag", name: item.name
            ))
        }
        for item in try marks() {
            events.append(PomoEvent(
                eventID: "legacy:mark:\(item.name)", hlc: legacyHLC(nil),
                deviceID: legacyDevice, type: PomoEventType.catalogAdded,
                kind: "mark", name: item.name
            ))
        }
        if let raw = try setting("initial_state"),
           let normalized = PomoSyncState.normalizedState(raw),
           normalized != "vacation" {
            events.append(PomoEvent(
                eventID: "legacy:initial_state", hlc: legacyHLC(nil),
                deviceID: legacyDevice, type: PomoEventType.initialStateSet,
                state: normalized
            ))
        }
        for item in try stateHistory() {
            events.append(PomoEvent(
                eventID: "legacy:state:\(PomoDate.iso(item.since))",
                hlc: legacyHLC(item.since), deviceID: legacyDevice,
                type: PomoEventType.stateChanged,
                since: PomoEventTime.string(item.since), state: item.state
            ))
        }
        for row in try fetchRows(filter: PomoFilter()) {
            let endedAt = row.at.addingTimeInterval(row.minutes * 60)
            events.append(PomoEvent(
                eventID: "legacy:session:\(row.id)", hlc: legacyHLC(row.at),
                deviceID: legacyDevice, type: PomoEventType.sessionRecorded,
                sessionID: row.id,
                startedAt: PomoEventTime.string(row.at),
                endedAt: PomoEventTime.string(endedAt),
                minutes: row.minutes, tag: row.tag, mark: row.mark, flow: false
            ))
        }
        return events
    }

    /// Merge data from an old pomo.db into this local database as deterministic
    /// baseline events; the source file is opened read/write by the caller only
    /// on a temporary copy.
    @discardableResult
    public func importLegacyData(from legacy: PomoDatabase) throws -> Int {
        let events = try legacy.legacyBaselineEvents()
        guard !events.isEmpty else { return 0 }
        let existing = try appliedEventIDs()
        var inserted = 0
        try transaction {
            for event in events.sorted(by: { $0.sortKey < $1.sortKey })
            where !existing.contains(event.eventID) {
                try insertEvent(event, local: true, exported: false)
                inserted += 1
            }
        }
        if inserted > 0 {
            try materializeFromEvents()
        }
        return inserted
    }

    private func appliedEventIDs() throws -> Set<String> {
        Set(try query("SELECT event_id FROM applied_events") {
            self.columnText($0, 0) ?? ""
        })
    }

    public func appliedEventCount() throws -> Int {
        try query("SELECT COUNT(*) FROM applied_events") { statement in
            Int(sqlite3_column_int64(statement, 0))
        }.first ?? 0
    }

    public func pendingSyncExportCount() throws -> Int {
        try query(
            "SELECT COUNT(*) FROM applied_events WHERE local = 1 AND exported = 0"
        ) { statement in
            Int(sqlite3_column_int64(statement, 0))
        }.first ?? 0
    }

    public func allSyncEvents() throws -> [PomoEvent] {
        let rows = try query("SELECT event_json FROM applied_events") {
            self.columnText($0, 0) ?? ""
        }
        return PomoEvent.sortedUnique(rows.compactMap {
            try? PomoSyncCodec.decodeEvent($0)
        })
    }

    public func currentSyncState() throws -> PomoSyncState {
        PomoEventReducer.reduce(try allSyncEvents())
    }

    /// Rebuild the materialized tables (pomos, states, tags, marks, days) from
    /// the complete event log. Pure fold; no dependency on arrival order.
    public func materializeFromEvents() throws {
        let events = try allSyncEvents()
        let state = PomoEventReducer.reduce(events)
        try transaction {
            try execute("DELETE FROM pomos")
            try execute("DELETE FROM states")
            try execute("DELETE FROM tags")
            try execute("DELETE FROM marks")
            let sessions = state.sessions.values.sorted { lhs, rhs in
                if lhs.startedAt != rhs.startedAt { return lhs.startedAt < rhs.startedAt }
                return lhs.id < rhs.id
            }
            for session in sessions {
                try execute(
                    "INSERT INTO pomos(id, at, minutes, tag, mark, days_done) "
                        + "VALUES(?, ?, ?, ?, ?, 0)",
                    [
                        session.id, PomoDate.iso(session.startedAt), session.minutes,
                        session.tag, session.mark,
                    ]
                )
            }
            let stateRows = state.states.keys.sorted().map { ($0, state.states[$0] ?? "vacation") }
            for (date, value) in stateRows {
                try execute(
                    "INSERT OR REPLACE INTO states(since, state) VALUES(?, ?)",
                    [PomoDate.iso(date), value]
                )
            }
            for tag in state.tags.sorted() {
                try execute(
                    "INSERT OR IGNORE INTO tags(tag, aggregated) VALUES(?, 0)", [tag]
                )
            }
            for mark in state.marks.sorted() {
                try execute(
                    "INSERT OR IGNORE INTO marks(mark, aggregated) VALUES(?, 0)", [mark]
                )
            }
            if let initial = state.initialState {
                try execute(
                    "INSERT INTO settings(key, value) VALUES('initial_state', ?) "
                        + "ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                    [initial]
                )
            }
        }
        try rebuildDays()
    }

    /// Reset local export markers after choosing a new sync folder so this
    /// device's full known history is exported into its own device folder.
    public func resetExportStateForNewRoot() throws {
        try transaction {
            try execute("UPDATE applied_events SET local = 1, exported = 0")
            try setSyncValue("snapshot_count", "0")
            try setSyncValue("snapshot_seq", "0")
            try setSyncValue("segment_seq", "0")
        }
    }

    /// Write/update this device's own `device.json` metadata file. Other
    /// devices' files are never touched.
    @discardableResult
    public func writeDeviceInfo(to folder: URL, deviceID: String? = nil) throws -> Bool {
        guard let deviceID = deviceID ?? syncDeviceID else { return false }
        let destination = PomoSyncLayout.deviceInfoFile(in: folder, deviceID: deviceID)
        let info = PomoDeviceIdentity.current(deviceID: deviceID)
        if let existingData = try? Data(contentsOf: destination),
           let existing = try? PomoSyncCodec.decodeDeviceInfo(existingData),
           existing.sameDescription(as: info) {
            return false
        }
        let data = try PomoSyncCodec.encodeDeviceInfo(info)
        try PomoSyncLayout.writeAtomicReplacing(data, to: destination) { readBack in
            guard let decoded = try? PomoSyncCodec.decodeDeviceInfo(readBack) else {
                return false
            }
            return decoded.deviceID == info.deviceID && decoded.platform == info.platform
        }
        return true
    }

    /// Pull all device logs/snapshots from the shared folder, apply unseen
    /// events idempotently, export pending local events atomically, and
    /// periodically write a versioned snapshot. Only this device's folder is
    /// ever written.
    public func sync(withSyncFolder folder: URL?) throws -> PomoSyncReport {
        var report = PomoSyncReport()
        guard let deviceID = syncDeviceID else {
            report.totalEvents = (try? appliedEventCount()) ?? 0
            report.pendingExports = (try? pendingSyncExportCount()) ?? 0
            return report
        }
        if let folder {
            let fm = FileManager.default
            let hiddenRoot = PomoSyncLayout.syncRoot(in: folder)
            let legacyRoot = PomoSyncLayout.legacySyncRoot(in: folder)
            if !fm.fileExists(atPath: hiddenRoot.path),
               fm.fileExists(atPath: legacyRoot.path) {
                // One-time migration from the old visible pomo-sync folder:
                // re-export all known events into this device's own folder
                // under .pomo-sync; old files stay untouched and are still read.
                try resetExportStateForNewRoot()
            }
            try ingestRemoteEvents(in: folder, into: &report)
            if report.importedEvents > 0 {
                try materializeFromEvents()
            }
            do {
                _ = try writeDeviceInfo(to: folder, deviceID: deviceID)
            } catch {
                report.errors.append(error.localizedDescription)
            }
            do {
                try exportPendingEvents(to: folder, deviceID: deviceID, into: &report)
            } catch {
                report.errors.append(error.localizedDescription)
            }
            do {
                try writeSnapshotIfNeeded(to: folder, deviceID: deviceID, into: &report)
            } catch {
                report.errors.append(error.localizedDescription)
            }
        }
        report.totalEvents = (try? appliedEventCount()) ?? 0
        report.pendingExports = (try? pendingSyncExportCount()) ?? 0
        return report
    }

    private func ingestRemoteEvents(
        in folder: URL, into report: inout PomoSyncReport
    ) throws {
        let fm = FileManager.default
        let deviceDirs = PomoSyncLayout.devicesDirectories(in: folder)
            .filter { fm.fileExists(atPath: $0.path) }
        guard !deviceDirs.isEmpty else { return }
        var files: [URL] = []
        for devicesDir in deviceDirs {
            guard let enumerator = fm.enumerator(
                at: devicesDir,
                includingPropertiesForKeys: [
                    .isRegularFileKey, .isUbiquitousItemKey,
                    .ubiquitousItemDownloadingStatusKey,
                ],
                options: []
            ) else { continue }
            for case let url as URL in enumerator {
                guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
                      values.isRegularFile == true else { continue }
                let lower = url.lastPathComponent.lowercased()
                let path = url.path
                if lower.hasSuffix(".ndjson"), path.contains("/events/") {
                    files.append(url)
                } else if lower.hasSuffix(".json"), lower.hasPrefix("snapshot_v1"),
                          path.contains("/snapshots/") {
                    files.append(url)
                }
            }
        }
        files.sort { $0.path < $1.path }
        var remote: [String: PomoEvent] = [:]
        for file in files {
            if let values = try? file.resourceValues(forKeys: [
                .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
            ]), values.isUbiquitousItem == true,
               let status = values.ubiquitousItemDownloadingStatus,
               status != .current {
                try? fm.startDownloadingUbiquitousItem(at: file)
                continue
            }
            guard let data = try? Data(contentsOf: file) else { continue }
            if file.pathExtension.lowercased() == "json" {
                do {
                    let snapshot = try PomoSyncCodec.decodeSnapshot(data)
                    guard snapshot.format == "pomo-snapshot-v1",
                          snapshot.version == 1 else { continue }
                    for event in snapshot.events where remote[event.eventID] == nil {
                        remote[event.eventID] = event
                    }
                } catch {
                    report.errors.append(
                        "snapshot \(file.lastPathComponent): \(error.localizedDescription)"
                    )
                }
            } else {
                let text = String(decoding: data, as: UTF8.self)
                for rawLine in text.split(whereSeparator: \.isNewline) {
                    let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !line.isEmpty else { continue }
                    do {
                        let event = try PomoSyncCodec.decodeEvent(line)
                        if remote[event.eventID] == nil {
                            remote[event.eventID] = event
                        }
                    } catch {
                        if report.errors.count < 5 {
                            report.errors.append(
                                "\(file.lastPathComponent): \(error.localizedDescription)"
                            )
                        }
                    }
                }
            }
        }
        guard !remote.isEmpty else { return }
        let remoteEvents = remote.values.sorted { $0.sortKey < $1.sortKey }
        let existing = try appliedEventIDs()
        var newEvents: [PomoEvent] = []
        for event in remoteEvents
        where !existing.contains(event.eventID) && event.hlcValue != nil {
            newEvents.append(event)
        }
        var clock = try loadLocalHLC()
        let wall = PomoEventTime.millis(Date())
        for event in remoteEvents {
            guard let remoteHLC = event.hlcValue else { continue }
            clock = PomoHLC.receive(local: clock, remote: remoteHLC, wallMillis: wall)
        }
        if let clock {
            try setSyncValue("hlc", clock.string)
        }
        if !newEvents.isEmpty {
            try transaction {
                for event in newEvents {
                    try insertEvent(event, local: false, exported: true)
                }
            }
            report.importedEvents = newEvents.count
        }
    }

    private func exportPendingEvents(
        to folder: URL, deviceID: String, into report: inout PomoSyncReport
    ) throws {
        let jsonRows = try query(
            "SELECT event_json FROM applied_events WHERE local = 1 AND exported = 0"
        ) {
            self.columnText($0, 0) ?? ""
        }
        var events: [PomoEvent] = []
        for json in jsonRows {
            if let event = try? PomoSyncCodec.decodeEvent(json) {
                events.append(event)
            }
        }
        events.sort { $0.sortKey < $1.sortKey }
        guard !events.isEmpty else { return }
        var byDay: [String: [PomoEvent]] = [:]
        for event in events {
            let date = event.hlcValue.map {
                PomoEventTime.date(millis: $0.millis)
            } ?? Date()
            byDay[PomoDate.dayString(date), default: []].append(event)
        }
        let fm = FileManager.default
        let eventsRoot = PomoSyncLayout.eventsDirectory(in: folder, deviceID: deviceID)
        var seq = Int(try syncValue("segment_seq") ?? "0") ?? 0
        let maxChunk = 500
        for day in byDay.keys.sorted() {
            let dayEvents = byDay[day] ?? []
            var offset = 0
            while offset < dayEvents.count {
                let chunk = Array(dayEvents[offset..<min(offset + maxChunk, dayEvents.count)])
                let dayDir = eventsRoot.appendingPathComponent(day, isDirectory: true)
                try fm.createDirectory(at: dayDir, withIntermediateDirectories: true)
                seq += 1
                var destination = dayDir.appendingPathComponent(
                    String(format: "seg-%06d.ndjson", seq)
                )
                while fm.fileExists(atPath: destination.path) {
                    seq += 1
                    destination = dayDir.appendingPathComponent(
                        String(format: "seg-%06d.ndjson", seq)
                    )
                }
                var lines: [String] = []
                lines.reserveCapacity(chunk.count)
                for event in chunk {
                    lines.append(try PomoSyncCodec.encodeEvent(event))
                }
                let data = Data((lines.joined(separator: "\n") + "\n").utf8)
                try PomoSyncLayout.writeImmutable(data, to: destination) { readBack in
                    let parsed = String(decoding: readBack, as: UTF8.self)
                        .split(whereSeparator: \.isNewline)
                    guard parsed.count == chunk.count else { return false }
                    for (index, line) in parsed.enumerated() {
                        guard let event = try? PomoSyncCodec.decodeEvent(String(line)),
                              event.eventID == chunk[index].eventID else { return false }
                    }
                    return true
                }
                try transaction {
                    for event in chunk {
                        try execute(
                            "UPDATE applied_events SET exported = 1 WHERE event_id = ?",
                            [event.eventID]
                        )
                    }
                    try setSyncValue("segment_seq", String(seq))
                }
                report.exportedEvents += chunk.count
                offset += chunk.count
            }
        }
    }

    private func writeSnapshotIfNeeded(
        to folder: URL, deviceID: String, into report: inout PomoSyncReport
    ) throws {
        let total = try appliedEventCount()
        let lastCount = Int(try syncValue("snapshot_count") ?? "0") ?? 0
        guard total >= 500, total - lastCount >= 500 else { return }
        _ = try writeSnapshot(to: folder, deviceID: deviceID)
        report.snapshotWritten = true
    }

    /// Write a versioned immutable snapshot into this device's own folder.
    /// Existing snapshots are never overwritten.
    @discardableResult
    public func writeSnapshot(to folder: URL, deviceID: String? = nil) throws -> URL {
        guard let deviceID = deviceID ?? syncDeviceID else {
            throw PomoDatabaseError.statement("sync device ID is not configured")
        }
        let events = try allSyncEvents()
        let fm = FileManager.default
        let snapshotsDir = PomoSyncLayout.snapshotsDirectory(
            in: folder, deviceID: deviceID
        )
        try fm.createDirectory(at: snapshotsDir, withIntermediateDirectories: true)
        var seq = Int(try syncValue("snapshot_seq") ?? "0") ?? 0
        var destination: URL
        repeat {
            seq += 1
            destination = snapshotsDir.appendingPathComponent(
                String(format: "snapshot_v1_%06d.json", seq)
            )
        } while fm.fileExists(atPath: destination.path)
        let snapshot = PomoSnapshotFile(
            createdAt: PomoEventTime.string(Date()),
            deviceID: deviceID,
            events: events
        )
        let data = try PomoSyncCodec.encodeSnapshot(snapshot)
        try PomoSyncLayout.writeImmutable(data, to: destination) { readBack in
            guard let decoded = try? PomoSyncCodec.decodeSnapshot(readBack) else {
                return false
            }
            return decoded.format == "pomo-snapshot-v1"
                && decoded.version == 1
                && decoded.events.count == events.count
        }
        try transaction {
            try setSyncValue("snapshot_seq", String(seq))
            try setSyncValue("snapshot_count", String(events.count))
        }
        return destination
    }
}

// MARK: - iCloud conflict resolution

public struct ConflictOption: Identifiable {
    public let id: String
    public let title: String
    public let detail: String
    public let modified: Date?
    public let isCurrent: Bool
    fileprivate let version: NSFileVersion?
    fileprivate let sourceURL: URL?

    fileprivate init(
        id: String, title: String, detail: String, modified: Date?,
        isCurrent: Bool, version: NSFileVersion?, sourceURL: URL?
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.modified = modified
        self.isCurrent = isCurrent
        self.version = version
        self.sourceURL = sourceURL
    }
}

public enum PomoConflictManager {
    /// Unresolved iCloud versions for the database file (empty when synced).
    public static func unresolvedVersions(for url: URL) -> [NSFileVersion] {
        let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []
        return versions.sorted {
            ($0.modificationDate ?? .distantPast) > ($1.modificationDate ?? .distantPast)
        }
    }

    /// iCloud Drive can also leave sibling files such as "pomo (conflicted copy).db".
    public static func conflictFiles(for url: URL) -> [URL] {
        let folder = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
        )) ?? []
        return files.filter { candidate in
            guard candidate.pathExtension.lowercased() == ext else { return false }
            let name = candidate.lastPathComponent.lowercased()
            guard name != url.lastPathComponent.lowercased() else { return false }
            guard name.contains(base) else { return false }
            return name.contains("conflict") || name.contains("conflicted")
                || name.contains("copy")
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    public static func hasConflicts(for url: URL) -> Bool {
        !unresolvedVersions(for: url).isEmpty || !conflictFiles(for: url).isEmpty
    }

    /// Build the list shown in the manual resolution screen: current file + conflicts.
    public static func choices(for url: URL) -> [ConflictOption] {
        let versions = unresolvedVersions(for: url)
        let files = conflictFiles(for: url)
        guard !versions.isEmpty || !files.isEmpty else { return [] }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let currentModified = attrs?[.modificationDate] as? Date
        let currentSize = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        var options: [ConflictOption] = [
            ConflictOption(
                id: "current",
                title: "This device (current file)",
                detail: "Modified \(currentModified.map(PomoDate.display) ?? "unknown") - \(currentSize) bytes",
                modified: currentModified,
                isCurrent: true,
                version: nil,
                sourceURL: url
            )
        ]
        for (index, version) in versions.enumerated() {
            let size = (try? version.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let device = version.localizedNameOfSavingComputer ?? "Other device"
            let date = version.modificationDate
            options.append(
                ConflictOption(
                    id: "conflict-\(index)",
                    title: "\(device) version",
                    detail: "Modified \(date.map(PomoDate.display) ?? "unknown") - \(size) bytes",
                    modified: date,
                    isCurrent: false,
                    version: version,
                    sourceURL: version.url
                )
            )
        }
        for (index, file) in files.enumerated() {
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let date = values?.contentModificationDate
            let size = values?.fileSize ?? 0
            options.append(
                ConflictOption(
                    id: "file-\(index)",
                    title: file.lastPathComponent,
                    detail: "Modified \(date.map(PomoDate.display) ?? "unknown") - \(size) bytes",
                    modified: date,
                    isCurrent: false,
                    version: nil,
                    sourceURL: file
                )
            )
        }
        return options
    }

    /// Keep exactly one version and discard every other conflicting copy.
    /// The caller must close any SQLite handle on `url` first.
    public static func resolve(url: URL, keep option: ConflictOption) throws {
        let versions = unresolvedVersions(for: url)
        let files = conflictFiles(for: url)
        if !option.isCurrent, let source = option.sourceURL {
            let data = try Data(contentsOf: source)
            let coordinator = NSFileCoordinator()
            var coordinationError: NSError?
            var writeError: Error?
            coordinator.coordinate(
                writingItemAt: url, options: .forReplacing, error: &coordinationError
            ) { target in
                do {
                    try data.write(to: target, options: .atomic)
                } catch {
                    writeError = error
                }
            }
            if let coordinationError { throw coordinationError }
            if let writeError { throw writeError }
        }
        for version in versions {
            try? version.remove()
        }
        for file in files where file != option.sourceURL {
            try? FileManager.default.removeItem(at: file)
        }
        try? NSFileVersion.removeOtherVersionsOfItem(at: url)
    }
}

// MARK: - Folder transfer / merge

public enum FolderTransferAction: String, CaseIterable, Identifiable {
    case merge = "Merge into target"
    case overwrite = "Overwrite target"
    case keepTarget = "Keep target unchanged"
    public var id: String { rawValue }
}

public struct FolderTransferPlan: Identifiable {
    public let id = UUID()
    public let sourceURL: URL
    public let targetFolder: URL
    public let targetURL: URL
    public let targetExists: Bool
    public let conflicts: [String]
    public var canMerge: Bool { conflicts.isEmpty }

    public init(
        sourceURL: URL, targetFolder: URL, targetURL: URL,
        targetExists: Bool, conflicts: [String]
    ) {
        self.sourceURL = sourceURL
        self.targetFolder = targetFolder
        self.targetURL = targetURL
        self.targetExists = targetExists
        self.conflicts = conflicts
    }
}

public enum PomoTransfer {
    private static func removeDatabaseFiles(_ url: URL) {
        let fm = FileManager.default
        for suffix in ["", "-journal", "-wal", "-shm"] {
            let candidate = URL(fileURLWithPath: url.path + suffix)
            try? fm.removeItem(at: candidate)
        }
    }

    private static func deleteConflictCopies(in folder: URL) {
        let dbURL = folder.appendingPathComponent("pomo.db")
        for url in PomoConflictManager.conflictFiles(for: dbURL) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public static func inspect(sourceURL: URL, targetFolder: URL) throws -> FolderTransferPlan {
        let targetURL = targetFolder.appendingPathComponent("pomo.db")
        let fm = FileManager.default
        let targetExists = fm.fileExists(atPath: targetURL.path)
        if !targetExists {
            return FolderTransferPlan(
                sourceURL: sourceURL, targetFolder: targetFolder, targetURL: targetURL,
                targetExists: false, conflicts: []
            )
        }
        if sourceURL.standardizedFileURL == targetURL.standardizedFileURL {
            return FolderTransferPlan(
                sourceURL: sourceURL, targetFolder: targetFolder, targetURL: targetURL,
                targetExists: true, conflicts: []
            )
        }
        let source = try PomoDatabase(url: sourceURL)
        let target = try PomoDatabase(url: targetURL)
        var conflicts: [String] = []

        let targetRows = Dictionary(
            uniqueKeysWithValues: try target.fetchRows(filter: PomoFilter()).map { ($0.id, $0) }
        )
        for row in try source.fetchRows(filter: PomoFilter()) {
            if let other = targetRows[row.id],
               other.at != row.at || other.minutes != row.minutes
                || other.tag != row.tag || other.mark != row.mark {
                conflicts.append("Session \(row.id.prefix(8)) differs between databases")
            }
        }

        let targetStates = Dictionary(
            uniqueKeysWithValues: try target.stateHistory().map { (PomoDate.iso($0.since), $0.state) }
        )
        for item in try source.stateHistory() {
            let key = PomoDate.iso(item.since)
            if let other = targetStates[key], other != item.state {
                conflicts.append("State switch at \(key) differs (\(other) vs \(item.state))")
            }
        }

        if let sp = try source.pendingTag(), let tp = try target.pendingTag(), sp != tp {
            conflicts.append("Pending tag differs (\(sp) vs \(tp))")
        }
        if let sp = try source.pendingMark(), let tp = try target.pendingMark(), sp != tp {
            conflicts.append("Pending mark differs (\(sp) vs \(tp))")
        }
        if try source.activeSession() != nil && target.activeSession() != nil {
            conflicts.append("Both databases contain an unfinished running session")
        }
        return FolderTransferPlan(
            sourceURL: sourceURL, targetFolder: targetFolder, targetURL: targetURL,
            targetExists: true, conflicts: conflicts
        )
    }

    public static func apply(plan: FolderTransferPlan, action: FolderTransferAction) throws {
        let fm = FileManager.default
        let source = plan.sourceURL
        let target = plan.targetURL
        if source.standardizedFileURL == target.standardizedFileURL { return }

        switch action {
        case .keepTarget:
            return
        case .overwrite:
            deleteConflictCopies(in: plan.targetFolder)
            removeDatabaseFiles(target)
            try fm.copyItem(at: source, to: target)
            removeDatabaseFiles(source)
        case .merge:
            if !plan.targetExists {
                try fm.copyItem(at: source, to: target)
                removeDatabaseFiles(source)
                return
            }
            guard plan.canMerge else {
                throw PomoDatabaseError.statement("Merge blocked by conflicts")
            }
            do {
                let srcDB = try PomoDatabase(url: source)
                let dstDB = try PomoDatabase(url: target)
                let existingIDs = Set(try dstDB.fetchRows(filter: PomoFilter()).map(\.id))
                for row in try srcDB.fetchRows(filter: PomoFilter()) where !existingIDs.contains(row.id) {
                    try dstDB.importPomoRow(row)
                }
                let existingStates = Set(try dstDB.stateHistory().map { PomoDate.iso($0.since) })
                for item in try srcDB.stateHistory() {
                    if !existingStates.contains(PomoDate.iso(item.since)) {
                        try dstDB.importState(item)
                    }
                }
                if try dstDB.pendingTag() == nil, let tag = try srcDB.pendingTag() {
                    try dstDB.setPendingTag(tag)
                }
                if try dstDB.pendingMark() == nil, let mark = try srcDB.pendingMark() {
                    try dstDB.setPendingMark(mark)
                }
                for tag in try srcDB.tags() {
                    try dstDB.ensureTag(tag.name)
                }
                for mark in try srcDB.marks() {
                    try dstDB.ensureMark(mark.name)
                }
                try dstDB.rebuildDays()
            }
            deleteConflictCopies(in: plan.targetFolder)
            removeDatabaseFiles(source)
        }
    }
}
