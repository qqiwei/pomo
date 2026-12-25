import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#endif
#if os(iOS)
import ActivityKit
import UIKit
import UserNotifications

private final class PomoNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }
}
#endif

@MainActor
public final class PomoClock: ObservableObject {
    @Published public var now = Date()

    public init() {}
}

@MainActor
public final class PomoViewModel: ObservableObject {
    @Published public var storageInfo: StorageInfo
    @Published public var dbReady = false
    @Published public var errorMessage: String?
    @Published public var banner: String?
    @Published public var showCompletionAlert = false

    @Published public var conflictOptions: [ConflictOption] = []
    @Published public var folderPlan: FolderTransferPlan? = nil
    @Published public var syncStatus: String = ""
    @Published public var lastSyncAt: Date?
    @Published public var pendingSyncCount: Int = 0

    @Published public var state: String = "vacation"
    @Published public var active: ActiveSession?
    public let clock = PomoClock()
    @Published public var tags: [CatalogItem] = []
    @Published public var marks: [CatalogItem] = []

    @Published public var selectedDuration: Double = 25
    @Published public var timerContentHeight: CGFloat = 0
    @Published public var pendingTag: String?
    @Published public var pendingMark: String?

    @Published public var tab: RootTab = .timer
    @Published public var showConfig = false
    @Published public var backendTab: BackendTab = .statistics

    @Published public var cluster: ClusterDimension = .tag
    @Published public var showCluster = false
    @Published public var showStateBreakdown = false
    @Published public var splitWeekends = true
    @Published public var daysFilter = PomoFilter(lastDays: 7)
    @Published public var clusterRows: [DaySummaryRow] = []
    @Published public var stateRows: [DaySummaryRow] = []
    @Published public private(set) var lastQueriedDaysFilter = PomoFilter(lastDays: 7)
    @Published public private(set) var lastQueriedCluster: ClusterDimension = .tag
    @Published public private(set) var lastQueriedShowCluster = false
    @Published public private(set) var lastQueriedShowState = false
    @Published public private(set) var lastQueriedSplitWeekends = true
    @Published public private(set) var hasUnfoldedPomos = false
    @Published public private(set) var statsEntered = false
    @Published public private(set) var hasStatsQuery = false
    @Published public private(set) var lastQueriedStatsVersion: PomoDatabaseVersion?

    @Published public var lookupFilter = PomoFilter(lastDays: 7)
    @Published public var lookupRows: [PomoRow] = []
    @Published public var selectedRowIDs: Set<String> = []
    @Published public private(set) var lastQueriedLookupFilter = PomoFilter(lastDays: 7)
    @Published public private(set) var lookupEntered = false
    @Published public private(set) var hasLookupQuery = false
    @Published public private(set) var lastQueriedLookupVersion: PomoDatabaseVersion?

    @Published public var queryOnEnterStats = false
    @Published public var queryOnEnterLookup = false
    @Published public private(set) var databaseVersion = PomoDatabaseVersion(
        dataVersion: 0, totalChanges: 0
    )

    @Published public var lookupDaysSetting: Double = 7
    @Published public var histogramMinDaysSetting: Double = 14
    @Published public var maxDurationMinutesSetting: Double = 1440
    @Published public var interfaceSize: InterfaceSize = .small
    @Published public var appearanceMode: AppearanceMode = .light
    @Published public var language: AppLanguage = .chinese
    public var uiScale: CGFloat { interfaceSize.scale }
    @Published public var firstRunStatePrompt = false
    @Published public var firstRunSelectedState = "vacation"
    private var pendingFirstStart = false
    private var pendingFirstDuration: Double?

    private var db: PomoDatabase?
    private let deviceID: String
    private var syncScheduled = false
    private var pendingFullScreenExit: (() -> Void)?
    private var fullScreenExitObserver: NSObjectProtocol?
    #if os(macOS)
    private weak var pendingFullScreenWindow: NSWindow?
    #endif
    #if os(iOS)
    private let notificationDelegate = PomoNotificationDelegate()
    #endif
    private var tickTask: Task<Void, Never>?
    private var tickCount = 0
    private var lastTickSecond = -1
    private var initializedFilters = false

    public init() {
        #if os(iOS)
        let notificationCenter = UNUserNotificationCenter.current()
        notificationCenter.delegate = notificationDelegate
        notificationCenter.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        #endif
        let info = PomoStorage.resolve()
        self.storageInfo = info
        self.deviceID = Self.resolveDeviceID()
        openAndLoad(freshLaunch: true)
        if let folder = info.syncFolder, let database = db {
            let legacyURL = folder.appendingPathComponent("pomo.db")
            let syncRoot = PomoSyncLayout.syncRoot(in: folder)
            if !FileManager.default.fileExists(atPath: syncRoot.path),
               FileManager.default.fileExists(atPath: legacyURL.path),
               legacyURL.standardizedFileURL != info.url.standardizedFileURL {
                _ = try? importLegacyDatabaseFile(legacyURL, into: database)
            }
        }
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self else { return }
                self.tick()
            }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self else { return }
            self.syncNow(showBanner: false)
        }
    }

    private static func resolveDeviceID() -> String {
        if let env = ProcessInfo.processInfo.environment["POMO_DEVICE_ID"], !env.isEmpty {
            return env
        }
        let key = "pomo.deviceID"
        if let saved = UserDefaults.standard.string(forKey: key), !saved.isEmpty {
            return saved
        }
        let generated = UUID().uuidString.lowercased()
        UserDefaults.standard.set(generated, forKey: key)
        return generated
    }

    // MARK: - Derived state

    public var hasConflicts: Bool { !conflictOptions.isEmpty }
    public var isRunning: Bool { active != nil }
    public var isFlow: Bool { active?.flow ?? false }

    public var remainingSeconds: TimeInterval? {
        guard let active, !active.flow else { return nil }
        let elapsed = clock.now.timeIntervalSince(active.startedAt)
        return max(0, active.targetMinutes * 60 - elapsed)
    }

    public var elapsedSeconds: TimeInterval {
        guard let active else { return 0 }
        return max(0, clock.now.timeIntervalSince(active.startedAt))
    }

    public var progress: Double {
        guard let active, !active.flow, active.targetMinutes > 0 else { return 0 }
        let total = active.targetMinutes * 60
        return min(1, max(0, elapsedSeconds / total))
    }

    public var displayTag: String? { active?.tag ?? pendingTag }
    public var displayMark: String? { active?.mark ?? pendingMark }

    public var menuBarTitle: String {
        guard let active else { return "pomo" }
        if active.flow {
            return "\(language.text("Flow", "心流")) \(PomoFormat.clock(elapsedSeconds))"
        }
        return PomoFormat.clock(remainingSeconds ?? 0)
    }

    public var selectedRows: [PomoRow] {
        lookupRows.filter { selectedRowIDs.contains($0.id) }
    }

    public var allLookupSelected: Bool {
        !lookupRows.isEmpty && selectedRowIDs.count == lookupRows.count
    }

    // MARK: - Lifecycle / conflicts

    private func openAndLoad(freshLaunch: Bool = false) {
        do {
            let database = try PomoDatabase(
                url: storageInfo.url, syncDeviceID: deviceID
            )
            db = database
            resetBackendCache()
            if freshLaunch {
                // A previous process that died leaves an unfinished session in
                // runtime: it is invalidated, equivalent to discard.
                try database.discardStaleRunning()
                #if os(iOS)
                cancelFinishNotification()
                endLiveActivities()
                #endif
            }
            if !initializedFilters {
                let lookup = try database.lookupDays()
                daysFilter.lastDays = lookup
                lookupFilter.lastDays = lookup
                selectedDuration = min(
                    600, max(1, try database.settingDouble("default_duration_minutes", default: 25))
                )
                cluster = (try database.setting("cluster_dimension")) == "mark" ? .mark : .tag
                interfaceSize = InterfaceSize.from(storage: try? database.setting("ui_scale"))
                appearanceMode = AppearanceMode.from(storage: try? database.setting("appearance"))
                language = AppLanguage.from(storage: try? database.setting("language"))
                splitWeekends = (try? database.settingBool("split_weekends", default: true)) ?? true
                applyAppearance()
                initializedFilters = true
            }
            refreshAll()
            dbReady = true
            errorMessage = nil
        } catch {
            db = nil
            dbReady = false
            errorMessage = error.localizedDescription
        }
    }

    public func resolveConflict(_ option: ConflictOption) {
        do {
            db = nil
            try PomoConflictManager.resolve(url: storageInfo.url, keep: option)
            conflictOptions = []
            openAndLoad()
            banner = language.text(
                "Kept \(option.title); other versions were discarded.",
                "已保留 \(option.title)，其余版本已丢弃。"
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func checkForConflicts() {
        // Local databases are no longer shared files; iCloud only carries
        // immutable per-device logs, so file-level conflicts do not apply.
        conflictOptions = []
    }

    public func prepareSharedFolder(_ url: URL) {
        _ = url.startAccessingSecurityScopedResource()
        do {
            let legacyURL = url.appendingPathComponent("pomo.db")
            let info = try PomoStorage.setSharedFolder(url)
            storageInfo = info
            folderPlan = nil
            conflictOptions = []
            if db == nil {
                openAndLoad(freshLaunch: true)
            }
            var imported = 0
            if let database = db,
               legacyURL.standardizedFileURL != storageInfo.url.standardizedFileURL {
                imported = try importLegacyDatabaseFile(legacyURL, into: database)
                try database.resetExportStateForNewRoot()
            }
            syncNow(showBanner: false)
            banner = imported > 0
                ? language.text(
                    "Sync folder selected. Imported \(imported) legacy records.",
                    "已选择同步文件夹，并导入 \(imported) 条旧记录。"
                )
                : language.text(
                    "Sync folder selected. Append-only logs will sync with this folder.",
                    "已选择同步文件夹，将通过追加日志同步。"
                )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importLegacyDatabaseFile(
        _ url: URL, into database: PomoDatabase
    ) throws -> Int {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return 0 }
        let tempDir = fm.temporaryDirectory.appendingPathComponent(
            "pomo-legacy-\(UUID().uuidString)", isDirectory: true
        )
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }
        let copy = tempDir.appendingPathComponent("pomo.db")
        try fm.copyItem(at: url, to: copy)
        for suffix in ["-journal", "-wal", "-shm"] {
            let side = URL(fileURLWithPath: url.path + suffix)
            if fm.fileExists(atPath: side.path) {
                try? fm.copyItem(
                    at: side, to: URL(fileURLWithPath: copy.path + suffix)
                )
            }
        }
        let legacy = try PomoDatabase(url: copy)
        return try database.importLegacyData(from: legacy)
    }

    public func applyFolderTransfer(_ action: FolderTransferAction) {
        guard let plan = folderPlan else { return }
        do {
            db = nil
            dbReady = false
            try PomoTransfer.apply(plan: plan, action: action)
            let info = try PomoStorage.setSharedFolder(plan.targetFolder)
            storageInfo = info
            folderPlan = nil
            initializedFilters = false
            conflictOptions = PomoConflictManager.choices(for: info.url)
            if conflictOptions.isEmpty {
                openAndLoad(freshLaunch: true)
            }
            switch action {
            case .merge:
                banner = language.text(
                    "Merged into shared folder; previous database file removed.",
                    "已合并到共享文件夹，原数据库文件已删除。"
                )
            case .overwrite:
                banner = language.text(
                    "Overwrote shared folder with current data; previous database file removed.",
                    "已用当前数据覆盖共享文件夹，原数据库文件已删除。"
                )
            case .keepTarget:
                banner = language.text(
                    "Using target folder unchanged; previous database file kept.",
                    "保留目标文件夹不变，原数据库文件已保留。"
                )
            }
        } catch {
            errorMessage = error.localizedDescription
            folderPlan = nil
            openAndLoad()
        }
    }

    public func cancelFolderTransfer() {
        folderPlan = nil
    }

    public func resetToDefaultStorage() {
        let oldURL = storageInfo.url
        PomoStorage.clearSharedFolder()
        storageInfo = PomoStorage.resolve()
        conflictOptions = []
        syncStatus = language.text("Local only", "仅本地")
        pendingSyncCount = 0
        if storageInfo.url != oldURL {
            initializedFilters = false
            openAndLoad(freshLaunch: true)
        }
        banner = language.text("Switched storage: \(storageInfo.title)", "已切换存储：\(storageInfo.title)")
    }

    public func syncNow(showBanner: Bool = false) {
        guard let db else { return }
        guard let folder = storageInfo.syncFolder else {
            lastSyncAt = Date()
            pendingSyncCount = (try? db.pendingSyncExportCount()) ?? 0
            syncStatus = language.text("Local only", "仅本地")
            return
        }
        do {
            let report = try db.sync(withSyncFolder: folder)
            lastSyncAt = Date()
            pendingSyncCount = report.pendingExports
            if let error = report.errors.first {
                syncStatus = language.text(
                    "Sync warning: \(error)", "同步警告：\(error)"
                )
            } else {
                syncStatus = language.text(
                    "Synced · \(report.totalEvents) events",
                    "已同步 · \(report.totalEvents) 条事件"
                )
            }
            if report.importedEvents > 0 {
                refreshAll()
                banner = language.text(
                    "Merged \(report.importedEvents) synced events.",
                    "已合并 \(report.importedEvents) 条同步事件。"
                )
            } else if showBanner {
                banner = syncStatus
            }
        } catch {
            lastSyncAt = Date()
            syncStatus = language.text(
                "Sync failed: \(error.localizedDescription)",
                "同步失败：\(error.localizedDescription)"
            )
            if showBanner { errorMessage = error.localizedDescription }
        }
    }

    private func scheduleSync() {
        guard storageInfo.syncFolder != nil, !syncScheduled else { return }
        syncScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self else { return }
            self.syncScheduled = false
            self.syncNow(showBanner: false)
        }
    }

    private func tick() {
        tickCount += 1
        if tickCount % 20 == 0, storageInfo.syncFolder != nil {
            syncNow(showBanner: false)
        }
        if tickCount % 5 == 0 {
            refreshUnfoldedPomosFlag()
        }
        guard let active else { return }
        let current = Date()
        let second = Int(current.timeIntervalSince1970)
        if second != lastTickSecond {
            lastTickSecond = second
            clock.now = current
        }
        guard !active.flow else { return }
        let elapsed = current.timeIntervalSince(active.startedAt)
        if elapsed >= active.targetMinutes * 60 {
            let finishedAt = active.startedAt.addingTimeInterval(active.targetMinutes * 60)
            _ = try? db?.stopActive(discard: false, at: finishedAt)
            scheduleSync()
            banner = language.text("Session finished.", "本次计时已结束。")
            showCompletionAlert = true
            refreshAll()
            #if os(iOS)
            endLiveActivities()
            #endif
        }
    }

    public func refreshAll() {
        guard let db else { return }
        do {
            state = try db.currentState()
            active = try db.activeSession()
            tags = try db.tags()
            marks = try db.marks()
            pendingTag = try db.pendingTag()
            pendingMark = try db.pendingMark()
            lookupDaysSetting = try db.settingDouble("lookup_days", default: 7)
            histogramMinDaysSetting = try db.settingDouble("histogram_min_days", default: 14)
            maxDurationMinutesSetting = try db.settingDouble(
                "max_duration_minutes", default: 1440
            )
            let storedAppearance = AppearanceMode.from(storage: try db.setting("appearance"))
            if storedAppearance != appearanceMode {
                appearanceMode = storedAppearance
                applyAppearance()
            }
            let storedLanguage = AppLanguage.from(storage: try db.setting("language"))
            if storedLanguage != language {
                language = storedLanguage
            }
            splitWeekends = try db.settingBool("split_weekends", default: true)
            let legacyQueryOnEnter = try db.settingBool("query_on_enter", default: false)
            queryOnEnterStats = try db.settingBool(
                "query_on_enter_statistics", default: legacyQueryOnEnter
            )
            queryOnEnterLookup = try db.settingBool(
                "query_on_enter_lookup", default: legacyQueryOnEnter
            )
            updateDatabaseVersion(using: db)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public var statsCriteriaChanged: Bool {
        if daysFilter != lastQueriedDaysFilter { return true }
        if cluster != lastQueriedCluster { return true }
        if showCluster != lastQueriedShowCluster { return true }
        if showStateBreakdown != lastQueriedShowState { return true }
        if showStateBreakdown, splitWeekends != lastQueriedSplitWeekends { return true }
        return false
    }

    public var statsDataChanged: Bool {
        guard hasStatsQuery, let last = lastQueriedStatsVersion, db != nil else {
            return false
        }
        return databaseVersion != last
    }

    public var statsRefreshNeeded: Bool {
        statsEntered || statsCriteriaChanged || statsDataChanged || hasUnfoldedPomos
    }

    public var lookupFilterChanged: Bool {
        lookupFilter != lastQueriedLookupFilter
    }

    public var lookupDataChanged: Bool {
        guard hasLookupQuery, let last = lastQueriedLookupVersion, db != nil else {
            return false
        }
        return databaseVersion != last
    }

    public var lookupRefreshNeeded: Bool {
        lookupEntered || lookupFilterChanged || lookupDataChanged
    }

    public func enterBackend(_ tab: BackendTab) {
        guard db != nil else { return }
        switch tab {
        case .statistics:
            statsEntered = true
            if queryOnEnter(for: tab) {
                refreshStatistics()
            }
        case .lookup:
            lookupEntered = true
            if queryOnEnter(for: tab) {
                refreshLookup()
            }
        }
    }

    public func markLookupEntered() {
        enterBackend(.lookup)
    }

    public func queryOnEnter(for tab: BackendTab) -> Bool {
        tab == .statistics ? queryOnEnterStats : queryOnEnterLookup
    }

    public func setQueryOnEnter(_ value: Bool, for tab: BackendTab) {
        guard value != queryOnEnter(for: tab) else { return }
        if tab == .statistics {
            queryOnEnterStats = value
        } else {
            queryOnEnterLookup = value
        }
        guard let db else { return }
        do {
            let key = tab == .statistics
                ? "query_on_enter_statistics" : "query_on_enter_lookup"
            try db.setSetting(key, value: value ? "1" : "0")
            preserveQueryCacheAfterSettingWrite(using: db)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func updateDatabaseVersion(using database: PomoDatabase) {
        let version = database.changeVersion()
        if version != databaseVersion {
            databaseVersion = version
        }
    }

    private func preserveQueryCacheAfterSettingWrite(using database: PomoDatabase) {
        let statsWasCurrent = hasStatsQuery && databaseVersion == lastQueriedStatsVersion
        let lookupWasCurrent = hasLookupQuery && databaseVersion == lastQueriedLookupVersion
        let version = database.changeVersion()
        databaseVersion = version
        if statsWasCurrent {
            lastQueriedStatsVersion = version
        }
        if lookupWasCurrent {
            lastQueriedLookupVersion = version
        }
    }

    private func resetBackendCache() {
        clusterRows = []
        stateRows = []
        lookupRows = []
        selectedRowIDs = []
        hasStatsQuery = false
        hasLookupQuery = false
        lastQueriedStatsVersion = nil
        lastQueriedLookupVersion = nil
        statsEntered = false
        lookupEntered = false
        hasUnfoldedPomos = false
        lastQueriedDaysFilter = PomoFilter(lastDays: 7)
        lastQueriedCluster = .tag
        lastQueriedShowCluster = false
        lastQueriedShowState = false
        lastQueriedSplitWeekends = true
        lastQueriedLookupFilter = PomoFilter(lastDays: 7)
        databaseVersion = db?.changeVersion() ?? PomoDatabaseVersion(
            dataVersion: 0, totalChanges: 0
        )
    }

    private func refreshUnfoldedPomosFlag() {
        guard let db else { return }
        updateDatabaseVersion(using: db)
        if let unfolded = try? db.hasUnfoldedPomos(), unfolded != hasUnfoldedPomos {
            hasUnfoldedPomos = unfolded
        }
    }

    public func refreshBackend(_ tab: BackendTab? = nil) {
        switch tab ?? backendTab {
        case .statistics:
            refreshStatistics()
        case .lookup:
            refreshLookup()
        }
    }

    public func refreshStatistics() {
        guard let db else { return }
        let currentVersion = db.changeVersion()
        let canUseCache = hasStatsQuery
            && !statsCriteriaChanged
            && !hasUnfoldedPomos
            && currentVersion == lastQueriedStatsVersion
        if canUseCache {
            statsEntered = false
            databaseVersion = currentVersion
            errorMessage = nil
            return
        }
        do {
            try db.foldDays()
            let newClusterRows = try db.daysSummary(
                filter: daysFilter, groupBy: cluster == .tag ? "tag" : "mark"
            )
            let newStateRows = try db.daysSummary(
                filter: daysFilter, groupBy: "state", splitWeekends: splitWeekends
            )
            clusterRows = newClusterRows
            stateRows = newStateRows
            lastQueriedDaysFilter = daysFilter
            lastQueriedCluster = cluster
            lastQueriedShowCluster = showCluster
            lastQueriedShowState = showStateBreakdown
            lastQueriedSplitWeekends = splitWeekends
            let newVersion = db.changeVersion()
            lastQueriedStatsVersion = newVersion
            databaseVersion = newVersion
            hasStatsQuery = true
            statsEntered = false
            hasUnfoldedPomos = false
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func refreshLookup() {
        guard let db else { return }
        let currentVersion = db.changeVersion()
        let canUseCache = hasLookupQuery
            && !lookupFilterChanged
            && currentVersion == lastQueriedLookupVersion
        if canUseCache {
            lookupEntered = false
            databaseVersion = currentVersion
            errorMessage = nil
            return
        }
        do {
            let rows = try db.fetchRows(filter: lookupFilter)
            lookupRows = rows
            let valid = Set(rows.map(\.id))
            selectedRowIDs.formIntersection(valid)
            lastQueriedLookupFilter = lookupFilter
            let newVersion = db.changeVersion()
            lastQueriedLookupVersion = newVersion
            databaseVersion = newVersion
            hasLookupQuery = true
            lookupEntered = false
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Timer actions

    public func start() {
        start(duration: selectedDuration)
    }

    public func startFlow() {
        start(duration: nil)
    }

    private func start(duration: Double?) {
        guard let db, active == nil else { return }
        if let history = try? db.stateHistory(), history.isEmpty {
            pendingFirstStart = true
            pendingFirstDuration = duration
            firstRunSelectedState = "vacation"
            firstRunStatePrompt = true
            return
        }
        performStart(duration: duration)
    }

    private func performStart(duration: Double?) {
        guard let db, active == nil else { return }
        do {
            _ = try db.startSession(
                targetMinutes: duration, tag: pendingTag, mark: pendingMark
            )
            try db.clearPending()
            pendingTag = nil
            pendingMark = nil
            clock.now = Date()
            refreshAll()
            scheduleSync()
            #if os(iOS)
            if let active {
                scheduleFinishNotification(for: active)
                startLiveActivity(for: active)
            } else {
                cancelFinishNotification()
                endLiveActivities()
            }
            #endif
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func confirmFirstRunState() {
        guard let db, pendingFirstStart else { return }
        let duration = pendingFirstDuration
        do {
            try db.initializeState(firstRunSelectedState)
            pendingFirstStart = false
            pendingFirstDuration = nil
            firstRunStatePrompt = false
            refreshAll()
            performStart(duration: duration)
            scheduleSync()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func cancelFirstRunState() {
        pendingFirstStart = false
        pendingFirstDuration = nil
        firstRunStatePrompt = false
    }

    public func stop(discard: Bool = false) {
        guard let db else { return }
        do {
            let minutes = try db.stopActive(discard: discard)
            if let minutes {
                banner = discard
                    ? language.text(
                        String(format: "Discarded after %.2f min.", minutes),
                        String(format: "已放弃（%.2f 分钟）。", minutes)
                    )
                    : language.text(
                        String(format: "Ended after %.2f min, recorded.", minutes),
                        String(format: "已结束并记录（%.2f 分钟）。", minutes)
                    )
            }
            refreshAll()
            scheduleSync()
            #if os(iOS)
            cancelFinishNotification()
            endLiveActivities()
            #endif
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    #if os(iOS)
    private func scheduleFinishNotification(for active: ActiveSession) {
        guard !active.flow else {
            cancelFinishNotification()
            return
        }
        let finishDate = active.startedAt.addingTimeInterval(active.targetMinutes * 60)
        let interval = finishDate.timeIntervalSinceNow
        guard interval > 0 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Pomo"
        content.body = language.text("Session finished.", "本次计时已结束。")
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(
            identifier: "pomo.timer.finish",
            content: content,
            trigger: trigger
        )
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["pomo.timer.finish"])
        center.add(request)
    }

    private func cancelFinishNotification() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["pomo.timer.finish"])
    }

    private func startLiveActivity(for active: ActiveSession) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let existing = Activity<PomoTimerAttributes>.activities
        let attributes = PomoTimerAttributes(
            startDate: active.startedAt,
            endDate: active.flow
                ? nil
                : active.startedAt.addingTimeInterval(active.targetMinutes * 60),
            flow: active.flow,
            tag: active.tag,
            mark: active.mark
        )
        let content = ActivityContent(
            state: PomoTimerAttributes.ContentState(),
            staleDate: attributes.endDate
        )
        _ = try? Activity.request(
            attributes: attributes,
            content: content,
            pushType: nil
        )
        for activity in existing {
            Task {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    private func endLiveActivities() {
        let activities = Activity<PomoTimerAttributes>.activities
        for activity in activities {
            Task {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
    #endif

    public func closeConfig() {
        showConfig = false
        tab = .timer
    }

    public func goToTimer() {
        #if os(macOS)
        if pendingFullScreenExit != nil { return }
        if let window = activeWindow(), window.styleMask.contains(.fullScreen) {
            pendingFullScreenWindow = window
            pendingFullScreenExit = { [weak self, weak window] in
                guard let self else { return }
                if let window {
                    self.resizeWindowForTimer(window)
                }
                self.tab = .timer
            }
            if let observer = fullScreenExitObserver {
                NotificationCenter.default.removeObserver(observer)
            }
            fullScreenExitObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didExitFullScreenNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let observer = self.fullScreenExitObserver {
                        NotificationCenter.default.removeObserver(observer)
                        self.fullScreenExitObserver = nil
                    }
                    let action = self.pendingFullScreenExit
                    self.pendingFullScreenExit = nil
                    DispatchQueue.main.async {
                        action?()
                    }
                }
            }
            window.toggleFullScreen(nil)
            return
        }
        #endif
        tab = .timer
    }

    #if os(macOS)
    private func activeWindow() -> NSWindow? {
        if let key = NSApp.keyWindow, key.styleMask.contains(.titled) { return key }
        return NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) }
    }

    private func resizeWindowForTimer(_ window: NSWindow) {
        let logical = windowSize(for: "timer")
        let target = NSSize(width: logical.width * uiScale, height: logical.height * uiScale)
        let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        window.setContentSize(target)
        var frame = window.frame
        frame.origin.x = topLeft.x
        frame.origin.y = topLeft.y - frame.height
        window.setFrame(frame, display: true)
    }
    #endif



    public func setState(_ newState: String) {
        guard let db else { return }
        do {
            _ = try db.setState(newState)
            state = try db.currentState()
            scheduleSync()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Tag / mark actions

    public func setTag(_ value: String?) {
        guard let db else { return }
        let clean = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        let tag = (clean?.isEmpty ?? true) ? nil : clean
        do {
            if active != nil {
                try db.setActiveTag(tag)
            } else {
                try db.setPendingTag(tag)
            }
            refreshAll()
            scheduleSync()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func setMark(_ value: String?) {
        guard let db else { return }
        let clean = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        let mark = (clean?.isEmpty ?? true) ? nil : clean
        do {
            if active != nil {
                try db.setActiveMark(mark)
            } else {
                try db.setPendingMark(mark)
            }
            refreshAll()
            scheduleSync()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Lookup selection / delete

    public func toggleSelection(_ id: String) {
        if selectedRowIDs.contains(id) {
            selectedRowIDs.remove(id)
        } else {
            selectedRowIDs.insert(id)
        }
    }

    public func toggleSelectAll() {
        if allLookupSelected {
            selectedRowIDs.removeAll()
        } else {
            selectedRowIDs = Set(lookupRows.map(\.id))
        }
    }

    public func clearSelection() {
        selectedRowIDs.removeAll()
    }

    public func deleteCatalogItem(kind: String, value: String) {
        guard let db else { return }
        do {
            if kind == "tag" {
                try db.deleteTag(value)
                if active?.tag == value { try db.setActiveTag(nil) }
                if pendingTag == value { try db.setPendingTag(nil) }
            } else {
                try db.deleteMark(value)
                if active?.mark == value { try db.setActiveMark(nil) }
                if pendingMark == value { try db.setPendingMark(nil) }
            }
            banner = language.text(
                "Deleted \(kind) '\(value)'; cleared it from sessions and rebuilt days.",
                "已删除\(kind == "tag" ? "标签" : "备注")“\(value)”，记录中的对应内容已清除，并重建了日期汇总。"
            )
            refreshAll()
            scheduleSync()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func ensureCatalog(kind: String, value: String) {
        guard let db else { return }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.lowercased() != "null" else { return }
        do {
            if kind == "tag" { try db.ensureTag(clean) } else { try db.ensureMark(clean) }
            refreshAll()
            scheduleSync()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deleteSelectedRows() {
        guard let db, !selectedRowIDs.isEmpty else { return }
        let ids = selectedRowIDs
        do {
            let count = try db.deleteRows(ids: Array(ids))
            if hasLookupQuery {
                lookupRows.removeAll { ids.contains($0.id) }
            }
            selectedRowIDs.removeAll()
            let version = db.changeVersion()
            if hasLookupQuery {
                lastQueriedLookupVersion = version
            }
            databaseVersion = version
            banner = count == 1
                ? language.text("Deleted 1 session.", "已删除 1 条记录。")
                : language.text("Deleted \(count) sessions.", "已删除 \(count) 条记录。")
            refreshAll()
            scheduleSync()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Settings

    public func windowSize(for page: String) -> CGSize {
        switch page {
        case "timer":
            let height = timerContentHeight > 0 ? timerContentHeight : 480
            return CGSize(width: 370, height: max(280, height))
        case "insights": return CGSize(width: 940, height: 700)
        default: return CGSize(width: 620, height: 720)
        }
    }

    public func setTimerContentHeight(_ height: CGFloat) {
        let rounded = height.rounded()
        guard rounded > 200, rounded < 1200, abs(rounded - timerContentHeight) > 0.5 else { return }
        timerContentHeight = rounded
    }

    public func setSelectedDuration(_ value: Double) {
        let clamped = min(600, max(1, value.rounded()))
        guard clamped != selectedDuration else { return }
        selectedDuration = clamped
        try? db?.setSetting("default_duration_minutes", value: String(format: "%g", clamped))
        if let db { preserveQueryCacheAfterSettingWrite(using: db) }
    }

    public func setInterfaceSize(_ size: InterfaceSize) {
        guard size != interfaceSize else { return }
        interfaceSize = size
        try? db?.setSetting("ui_scale", value: size.storageValue)
        if let db { preserveQueryCacheAfterSettingWrite(using: db) }
    }

    public func setAppearance(_ mode: AppearanceMode) {
        guard mode != appearanceMode else { return }
        appearanceMode = mode
        try? db?.setSetting("appearance", value: mode.storageValue)
        if let db { preserveQueryCacheAfterSettingWrite(using: db) }
        applyAppearance()
    }

    public func setLanguage(_ newLanguage: AppLanguage) {
        guard newLanguage != language else { return }
        language = newLanguage
        try? db?.setSetting("language", value: newLanguage.storageValue)
        if let db { preserveQueryCacheAfterSettingWrite(using: db) }
    }

    func applyAppearance() {
        #if os(macOS)
        switch appearanceMode {
        case .system:
            NSApplication.shared.appearance = nil
        case .light:
            NSApplication.shared.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        }
        #elseif os(iOS)
        let style: UIUserInterfaceStyle
        switch appearanceMode {
        case .system: style = .unspecified
        case .light: style = .light
        case .dark: style = .dark
        }
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                if window.overrideUserInterfaceStyle != style {
                    window.overrideUserInterfaceStyle = style
                }
            }
        }
        #endif
    }

    public func setSplitWeekends(_ value: Bool) {
        guard value != splitWeekends else { return }
        splitWeekends = value
        try? db?.setSetting("split_weekends", value: value ? "1" : "0")
        if let db { preserveQueryCacheAfterSettingWrite(using: db) }
    }

    public func setCluster(_ dimension: ClusterDimension) {
        guard dimension != cluster else { return }
        cluster = dimension
        try? db?.setSetting("cluster_dimension", value: dimension == .tag ? "tag" : "mark")
        if let db { preserveQueryCacheAfterSettingWrite(using: db) }
    }

    public func persistLookupDays(from filter: PomoFilter) {
        guard let db else { return }
        let value: Double?
        if let start = filter.atStart, let end = filter.atEnd {
            let calendar = Calendar.current
            let from = calendar.startOfDay(for: start)
            let to = calendar.startOfDay(for: end)
            let span = (calendar.dateComponents([.day], from: from, to: to).day ?? 0) + 1
            value = Double(max(1, span))
        } else if let days = filter.lastDays {
            value = days
        } else {
            value = nil
        }
        guard let value else { return }
        lookupDaysSetting = value
        try? db.setSetting("lookup_days", value: String(format: "%g", value))
        preserveQueryCacheAfterSettingWrite(using: db)
    }

    public func updateSetting(_ key: String, value: Double) {
        guard let db else { return }
        let clamped: Double
        switch key {
        case "lookup_days": clamped = max(0.1, min(3650, value))
        case "histogram_min_days": clamped = max(0, min(3650, value))
        case "max_duration_minutes": clamped = max(1, min(10080, value))
        default: clamped = value
        }
        do {
            try db.setSetting(key, value: String(format: "%g", clamped))
            preserveQueryCacheAfterSettingWrite(using: db)
            lookupDaysSetting = try db.settingDouble("lookup_days", default: 7)
            histogramMinDaysSetting = try db.settingDouble("histogram_min_days", default: 14)
            maxDurationMinutesSetting = try db.settingDouble(
                "max_duration_minutes", default: 1440
            )
            refreshAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
