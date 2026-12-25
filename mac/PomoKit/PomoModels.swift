import Foundation
import SwiftUI
#if os(iOS)
import ActivityKit

public struct PomoTimerAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public init() {}
    }

    public let startDate: Date
    public let endDate: Date?
    public let flow: Bool
    public let tag: String?
    public let mark: String?

    public init(
        startDate: Date, endDate: Date?, flow: Bool, tag: String?, mark: String?
    ) {
        self.startDate = startDate
        self.endDate = endDate
        self.flow = flow
        self.tag = tag
        self.mark = mark
    }
}
#endif

public enum PomoVersion {
    public static let string = "0.3.0"
}

public struct CatalogItem: Identifiable, Equatable, Sendable {
    public let name: String
    public let aggregated: Bool
    public var id: String { name }

    public init(name: String, aggregated: Bool) {
        self.name = name
        self.aggregated = aggregated
    }
}

public struct PomoRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let at: Date
    public let minutes: Double
    public let tag: String?
    public let mark: String?
    public let daysDone: Bool

    public init(
        id: String, at: Date, minutes: Double, tag: String?, mark: String?,
        daysDone: Bool
    ) {
        self.id = id
        self.at = at
        self.minutes = minutes
        self.tag = tag
        self.mark = mark
        self.daysDone = daysDone
    }
}

public struct ActiveSession: Equatable, Sendable {
    public let id: String
    public let startedAt: Date
    public let targetMinutes: Double
    public let tag: String?
    public let mark: String?
    public let flow: Bool

    public init(
        id: String, startedAt: Date, targetMinutes: Double,
        tag: String?, mark: String?, flow: Bool
    ) {
        self.id = id
        self.startedAt = startedAt
        self.targetMinutes = targetMinutes
        self.tag = tag
        self.mark = mark
        self.flow = flow
    }
}

public struct StateSwitch: Identifiable, Equatable, Sendable {
    public let since: Date
    public let state: String
    public var id: String { "\(since.timeIntervalSince1970)-\(state)" }

    public init(since: Date, state: String) {
        self.since = since
        self.state = state
    }
}

public struct DaySummaryRow: Identifiable, Equatable, Sendable {
    public let key: String
    public let count: Int
    public let totalMinutes: Double
    public let share: Double
    public var id: String { key }
    public var averageMinutes: Double { count > 0 ? totalMinutes / Double(count) : 0 }

    public init(key: String, count: Int, totalMinutes: Double, share: Double) {
        self.key = key
        self.count = count
        self.totalMinutes = totalMinutes
        self.share = share
    }
}

/// Empty string means "untagged/unmarked" (SQL NULL); nil means no filter.
public struct PomoFilter: Equatable, Sendable {
    public var tag: String?
    public var mark: String?
    public var lastDays: Double?
    public var atStart: Date?
    public var atEnd: Date?

    public init(
        tag: String? = nil, mark: String? = nil, lastDays: Double? = nil,
        atStart: Date? = nil, atEnd: Date? = nil
    ) {
        self.tag = tag
        self.mark = mark
        self.lastDays = lastDays
        self.atStart = atStart
        self.atEnd = atEnd
    }
}

public enum RootTab: String, CaseIterable, Identifiable {
    case timer = "Timer"
    case backend = "Insights"
    public var id: String { rawValue }
}

public enum BackendTab: String, CaseIterable, Identifiable {
    case statistics = "Statistics"
    case lookup = "Lookup"
    public var id: String { rawValue }
}

public enum InterfaceSize: String, CaseIterable, Identifiable {
    case small = "Small"
    case medium = "Medium"
    case large = "Large"
    public var id: String { rawValue }
    public var storageValue: String { rawValue.lowercased() }
    public var scale: CGFloat {
        switch self {
        case .small: return 0.90
        case .medium: return 1.0
        case .large: return 1.12
        }
    }

    public static func from(storage value: String?) -> InterfaceSize {
        switch value?.lowercased() {
        case "small": return .small
        case "medium": return .medium
        case "large": return .large
        default: return .small
        }
    }
}

public enum AppearanceMode: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"
    public var id: String { rawValue }
    public var storageValue: String { rawValue.lowercased() }
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public static func from(storage value: String?) -> AppearanceMode {
        switch value?.lowercased() {
        case "light": return .light
        case "dark": return .dark
        case "system": return .system
        default: return .light
        }
    }
}

public enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "English"
    case chinese = "中文"
    public var id: String { rawValue }
    public var storageValue: String { self == .english ? "en" : "zh" }

    public static func from(storage value: String?) -> AppLanguage {
        switch value?.lowercased() {
        case "zh", "zh-cn", "chinese", "中文": return .chinese
        case "en", "en-us", "english": return .english
        default: return .chinese
        }
    }

    public var isChinese: Bool { self == .chinese }

    public func text(_ english: String, _ chinese: String) -> String {
        isChinese ? chinese : english
    }

    /// Chinese labels are usually wider than their English counterparts at the
    /// same point size, so fixed-width controls need a slightly wider frame.
    public func width(_ english: CGFloat, _ chinese: CGFloat) -> CGFloat {
        isChinese ? chinese : english
    }
}

public enum ClusterDimension: String, CaseIterable, Identifiable {
    case tag = "Group by tag"
    case mark = "Group by mark"
    public var id: String { rawValue }
}

public enum StorageKind: Equatable, Sendable {
    case iCloud
    case sharedFolder
    case customPath
    case local
}

public struct StorageInfo: Equatable, Sendable {
    /// This device's local SQLite database (materialized from events).
    public let url: URL
    public let kind: StorageKind
    /// Shared iCloud Drive / Files folder used only for append-only sync logs.
    public let syncFolder: URL?

    public init(url: URL, kind: StorageKind, syncFolder: URL? = nil) {
        self.url = url
        self.kind = kind
        self.syncFolder = syncFolder
    }

    public var title: String {
        switch kind {
        case .iCloud: return "iCloud container (append-only sync)"
        case .sharedFolder: return "Append-only sync folder (iCloud Drive / Files)"
        case .customPath: return "POMO_DB database"
        case .local: return "Local database (not synced)"
        }
    }

    public var detail: String {
        if let syncFolder {
            return syncFolder.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        }
        #if os(iOS)
        if kind == .local {
            return "App sandbox/Library/Application Support/pomo/pomo.db"
        }
        #endif
        return url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

public enum PomoDate {
    private static let lock = NSLock()
    private static let isoFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let displayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    public static func iso(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return isoFormatter.string(from: date)
    }

    public static func parse(_ text: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        let clipped = String(text.prefix(19))
        return isoFormatter.date(from: clipped)
    }

    public static func dayString(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return dayFormatter.string(from: date)
    }

    public static func display(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return displayFormatter.string(from: date)
    }
}
