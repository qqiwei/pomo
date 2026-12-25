import Foundation
#if canImport(Darwin)
import Darwin
#endif
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Hybrid Logical Clock

/// Hybrid logical clock: wall-clock milliseconds plus a logical counter keeps
/// ordering monotonic even when device clocks drift or move backwards.
public struct PomoHLC: Equatable, Comparable, Sendable {
    public var millis: Int64
    public var counter: Int

    public init(millis: Int64, counter: Int) {
        self.millis = max(0, millis)
        self.counter = max(0, counter)
    }

    public var string: String {
        String(format: "%013lld-%04d", millis, counter)
    }

    public init?(string: String) {
        let parts = string.split(separator: "-", maxSplits: 1).map(String.init)
        guard parts.count == 2,
              let millis = Int64(parts[0]),
              let counter = Int(parts[1]),
              millis >= 0, counter >= 0 else { return nil }
        self.millis = millis
        self.counter = counter
    }

    public static func < (lhs: PomoHLC, rhs: PomoHLC) -> Bool {
        if lhs.millis != rhs.millis { return lhs.millis < rhs.millis }
        return lhs.counter < rhs.counter
    }

    /// Next local event timestamp.
    public static func tick(last: PomoHLC?, wallMillis: Int64) -> PomoHLC {
        let wall = max(0, wallMillis)
        guard let last else { return PomoHLC(millis: wall, counter: 0) }
        if wall > last.millis {
            return PomoHLC(millis: wall, counter: 0)
        }
        return PomoHLC(millis: last.millis, counter: last.counter + 1)
    }

    /// Merge a received remote timestamp into the local clock.
    public static func receive(
        local: PomoHLC?, remote: PomoHLC, wallMillis: Int64
    ) -> PomoHLC {
        let wall = max(0, wallMillis)
        let local = local ?? PomoHLC(millis: 0, counter: 0)
        let millis = max(wall, max(local.millis, remote.millis))
        if millis == local.millis && millis == remote.millis {
            return PomoHLC(millis: millis, counter: max(local.counter, remote.counter) + 1)
        }
        if millis == local.millis {
            return PomoHLC(millis: millis, counter: local.counter + 1)
        }
        if millis == remote.millis {
            return PomoHLC(millis: millis, counter: remote.counter + 1)
        }
        return PomoHLC(millis: millis, counter: 0)
    }
}

// MARK: - Event timestamps

/// Absolute event timestamps use UTC ISO-8601 with milliseconds, independent
/// of the local timezone of the device that wrote the event.
public enum PomoEventTime {
    private static let lock = NSLock()
    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()
    private static let plainFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    public static func string(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return formatter.string(from: date)
    }

    public static func date(_ text: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return formatter.date(from: text) ?? plainFormatter.date(from: text)
    }

    public static func millis(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    public static func date(millis: Int64) -> Date {
        Date(timeIntervalSince1970: Double(millis) / 1000.0)
    }
}

// MARK: - Events

public enum PomoEventType {
    public static let sessionRecorded = "session_recorded"
    public static let sessionDeleted = "session_deleted"
    public static let catalogAdded = "catalog_added"
    public static let catalogDeleted = "catalog_deleted"
    public static let stateChanged = "state_changed"
    public static let initialStateSet = "initial_state_set"
}

public struct PomoEvent: Codable, Equatable, Sendable {
    public var eventID: String
    public var hlc: String
    public var deviceID: String
    public var type: String
    public var sessionID: String?
    public var startedAt: String?
    public var endedAt: String?
    public var minutes: Double?
    public var tag: String?
    public var mark: String?
    public var flow: Bool?
    public var targetMinutes: Double?
    public var since: String?
    public var state: String?
    public var kind: String?
    public var name: String?

    public init(
        eventID: String,
        hlc: String,
        deviceID: String,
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
    ) {
        self.eventID = eventID
        self.hlc = hlc
        self.deviceID = deviceID
        self.type = type
        self.sessionID = sessionID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.minutes = minutes
        self.tag = tag
        self.mark = mark
        self.flow = flow
        self.targetMinutes = targetMinutes
        self.since = since
        self.state = state
        self.kind = kind
        self.name = name
    }

    public var hlcValue: PomoHLC? {
        PomoHLC(string: hlc)
    }

    public var sortKey: PomoEventKey {
        let parsed = hlcValue ?? PomoHLC(millis: 0, counter: 0)
        return PomoEventKey(
            millis: parsed.millis, counter: parsed.counter,
            deviceID: deviceID, eventID: eventID
        )
    }

    /// Deterministic total order across devices: HLC, device ID, event ID.
    public static func sortedUnique(_ events: [PomoEvent]) -> [PomoEvent] {
        var seen = Set<String>()
        var unique: [PomoEvent] = []
        for event in events.sorted(by: { $0.sortKey < $1.sortKey }) {
            guard !event.eventID.isEmpty, !event.type.isEmpty,
                  event.hlcValue != nil else { continue }
            guard seen.insert(event.eventID).inserted else { continue }
            unique.append(event)
        }
        return unique
    }
}

public enum PomoSyncCodec {
    public static func encodeEvent(_ event: PomoEvent) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(event)
        guard let text = String(data: data, encoding: .utf8) else {
            throw NSError(
                domain: "PomoSync", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Cannot encode sync event"]
            )
        }
        return text
    }

    public static func decodeEvent(_ text: String) throws -> PomoEvent {
        let decoder = JSONDecoder()
        return try decoder.decode(PomoEvent.self, from: Data(text.utf8))
    }

    public static func encodeSnapshot(_ snapshot: PomoSnapshotFile) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(snapshot)
    }

    public static func decodeSnapshot(_ data: Data) throws -> PomoSnapshotFile {
        try JSONDecoder().decode(PomoSnapshotFile.self, from: data)
    }

    public static func encodeDeviceInfo(_ info: PomoDeviceInfo) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(info)
    }

    public static func decodeDeviceInfo(_ data: Data) throws -> PomoDeviceInfo {
        try JSONDecoder().decode(PomoDeviceInfo.self, from: data)
    }
}

// MARK: - Device identity file

/// Human-readable metadata stored in each device's own folder as `device.json`.
/// Only the owner device ever writes this file; it is not used for merging.
public struct PomoDeviceInfo: Codable, Equatable, Sendable {
    public var deviceID: String
    public var platform: String
    public var kind: String
    public var name: String
    public var model: String
    public var systemVersion: String
    public var appVersion: String
    public var updatedAt: String

    public init(
        deviceID: String, platform: String, kind: String, name: String,
        model: String, systemVersion: String, appVersion: String, updatedAt: String
    ) {
        self.deviceID = deviceID
        self.platform = platform
        self.kind = kind
        self.name = name
        self.model = model
        self.systemVersion = systemVersion
        self.appVersion = appVersion
        self.updatedAt = updatedAt
    }

    public func sameDescription(as other: PomoDeviceInfo) -> Bool {
        deviceID == other.deviceID && platform == other.platform
            && kind == other.kind && name == other.name && model == other.model
            && systemVersion == other.systemVersion && appVersion == other.appVersion
    }
}

public enum PomoDeviceIdentity {
    private static func sysctlString(_ key: String) -> String? {
        #if canImport(Darwin)
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
        #else
        return nil
        #endif
    }

    public static func current(deviceID: String) -> PomoDeviceInfo {
        let now = PomoEventTime.string(Date())
        #if os(iOS)
        let device = UIDevice.current
        let kind = device.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let model = sysctlString("hw.machine") ?? device.model
        return PomoDeviceInfo(
            deviceID: deviceID, platform: "iOS", kind: kind,
            name: device.name, model: model,
            systemVersion: "\(device.systemName) \(device.systemVersion)",
            appVersion: PomoVersion.string, updatedAt: now
        )
        #elseif os(macOS)
        let name = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let model = sysctlString("hw.model") ?? "Mac"
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let system = "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        return PomoDeviceInfo(
            deviceID: deviceID, platform: "macOS", kind: "Mac",
            name: name, model: model, systemVersion: system,
            appVersion: PomoVersion.string, updatedAt: now
        )
        #else
        return PomoDeviceInfo(
            deviceID: deviceID, platform: "unknown", kind: "Device",
            name: "Device", model: "unknown", systemVersion: "unknown",
            appVersion: PomoVersion.string, updatedAt: now
        )
        #endif
    }
}

public struct PomoEventKey: Comparable, Hashable, Sendable {
    public let millis: Int64
    public let counter: Int
    public let deviceID: String
    public let eventID: String

    public static func < (lhs: PomoEventKey, rhs: PomoEventKey) -> Bool {
        if lhs.millis != rhs.millis { return lhs.millis < rhs.millis }
        if lhs.counter != rhs.counter { return lhs.counter < rhs.counter }
        if lhs.deviceID != rhs.deviceID { return lhs.deviceID < rhs.deviceID }
        return lhs.eventID < rhs.eventID
    }
}

// MARK: - Pure reducer

public struct PomoSyncSession: Equatable, Sendable {
    public let id: String
    public let startedAt: Date
    public let endedAt: Date
    public let minutes: Double
    public let tag: String?
    public let mark: String?
    public let flow: Bool
    public let targetMinutes: Double?
}

public struct PomoSyncState: Equatable, Sendable {
    public var sessions: [String: PomoSyncSession] = [:]
    public var tombstones: [String: PomoEvent] = [:]
    public var tags: Set<String> = []
    public var marks: Set<String> = []
    public var states: [Date: String] = [:]
    public var initialState: String?

    public init() {}

    public static func normalizedCategory(_ value: String?) -> String? {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, raw.lowercased() != "null" else { return nil }
        return String(raw.prefix(PomoDatabase.maxCategoryLength))
    }

    public static func normalizedState(_ value: String?) -> String? {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        else { return nil }
        let state = raw == "weekend" ? "workday" : raw
        return ["workday", "holiday", "vacation"].contains(state) ? state : nil
    }
}

/// Pure event fold: the result depends only on the set of events, never on the
/// order in which they arrived from iCloud.
public enum PomoEventReducer {
    public static func reduce(_ input: [PomoEvent]) -> PomoSyncState {
        let events = PomoEvent.sortedUnique(input)
        var state = PomoSyncState()

        // Tombstones are permanent; a later-arriving delete still kills a
        // session that was materialized earlier on another device.
        for event in events where event.type == PomoEventType.sessionDeleted {
            guard let sessionID = event.sessionID, !sessionID.isEmpty else { continue }
            if let existing = state.tombstones[sessionID] {
                if event.sortKey > existing.sortKey {
                    state.tombstones[sessionID] = event
                }
            } else {
                state.tombstones[sessionID] = event
            }
        }

        for event in events {
            guard event.hlcValue != nil else { continue }
            switch event.type {
            case PomoEventType.sessionRecorded:
                guard let sessionID = event.sessionID, !sessionID.isEmpty,
                      state.tombstones[sessionID] == nil else { continue }
                guard let startedText = event.startedAt,
                      let startedAt = PomoEventTime.date(startedText) else { continue }
                let endedAt = event.endedAt.flatMap(PomoEventTime.date)
                let minutes: Double
                if let value = event.minutes {
                    minutes = max(0, value)
                } else if let endedAt {
                    minutes = max(0, endedAt.timeIntervalSince(startedAt) / 60.0)
                } else {
                    continue
                }
                let tag = PomoSyncState.normalizedCategory(event.tag)
                let mark = PomoSyncState.normalizedCategory(event.mark)
                let resolvedEnd = endedAt ?? startedAt.addingTimeInterval(minutes * 60.0)
                state.sessions[sessionID] = PomoSyncSession(
                    id: sessionID,
                    startedAt: startedAt,
                    endedAt: resolvedEnd,
                    minutes: minutes,
                    tag: tag,
                    mark: mark,
                    flow: event.flow ?? false,
                    targetMinutes: event.targetMinutes
                )
                if let tag { state.tags.insert(tag) }
                if let mark { state.marks.insert(mark) }

            case PomoEventType.sessionDeleted:
                if let sessionID = event.sessionID {
                    state.sessions.removeValue(forKey: sessionID)
                }

            case PomoEventType.catalogAdded:
                guard let name = PomoSyncState.normalizedCategory(event.name) else { continue }
                if event.kind == "mark" {
                    state.marks.insert(name)
                } else {
                    state.tags.insert(name)
                }

            case PomoEventType.catalogDeleted:
                guard let name = PomoSyncState.normalizedCategory(event.name) else { continue }
                if event.kind == "mark" {
                    state.marks.remove(name)
                    let affected = state.sessions.filter { $0.value.mark == name }.map(\.key)
                    for id in affected {
                        guard let session = state.sessions[id] else { continue }
                        state.sessions[id] = PomoSyncSession(
                            id: session.id, startedAt: session.startedAt,
                            endedAt: session.endedAt, minutes: session.minutes,
                            tag: session.tag, mark: nil, flow: session.flow,
                            targetMinutes: session.targetMinutes
                        )
                    }
                } else {
                    state.tags.remove(name)
                    let affected = state.sessions.filter { $0.value.tag == name }.map(\.key)
                    for id in affected {
                        guard let session = state.sessions[id] else { continue }
                        state.sessions[id] = PomoSyncSession(
                            id: session.id, startedAt: session.startedAt,
                            endedAt: session.endedAt, minutes: session.minutes,
                            tag: nil, mark: session.mark, flow: session.flow,
                            targetMinutes: session.targetMinutes
                        )
                    }
                }

            case PomoEventType.stateChanged:
                guard let sinceText = event.since,
                      let since = PomoEventTime.date(sinceText),
                      let value = PomoSyncState.normalizedState(event.state) else { continue }
                state.states[since] = value

            case PomoEventType.initialStateSet:
                if let value = PomoSyncState.normalizedState(event.state) {
                    state.initialState = value
                }

            default:
                // Unknown event types are ignored for forward compatibility.
                break
            }
        }
        return state
    }
}

// MARK: - Snapshots

public struct PomoSnapshotFile: Codable, Equatable, Sendable {
    public var format: String
    public var version: Int
    public var createdAt: String
    public var deviceID: String
    public var eventCount: Int
    public var events: [PomoEvent]

    public init(
        format: String = "pomo-snapshot-v1",
        version: Int = 1,
        createdAt: String,
        deviceID: String,
        events: [PomoEvent]
    ) {
        self.format = format
        self.version = version
        self.createdAt = createdAt
        self.deviceID = deviceID
        self.eventCount = events.count
        self.events = events
    }
}

public struct PomoSyncReport: Equatable, Sendable {
    public var importedEvents: Int = 0
    public var exportedEvents: Int = 0
    public var totalEvents: Int = 0
    public var pendingExports: Int = 0
    public var snapshotWritten: Bool = false
    public var errors: [String] = []

    public init() {}

    public var didChange: Bool { importedEvents > 0 }
}

// MARK: - Sync folder layout

public enum PomoSyncLayout {
    public static let rootFolderName = ".pomo-sync"
    public static let legacyRootFolderName = "pomo-sync"

    public static func syncRoot(in folder: URL) -> URL {
        folder.appendingPathComponent(rootFolderName, isDirectory: true)
    }

    public static func legacySyncRoot(in folder: URL) -> URL {
        folder.appendingPathComponent(legacyRootFolderName, isDirectory: true)
    }

    public static func devicesDirectory(in folder: URL) -> URL {
        syncRoot(in: folder).appendingPathComponent("devices", isDirectory: true)
    }

    public static func legacyDevicesDirectory(in folder: URL) -> URL {
        legacySyncRoot(in: folder).appendingPathComponent("devices", isDirectory: true)
    }

    /// Devices directories to read from: the hidden current root plus the old
    /// visible `pomo-sync` root, so upgrades never lose earlier events.
    public static func devicesDirectories(in folder: URL) -> [URL] {
        var result = [devicesDirectory(in: folder)]
        let legacy = legacyDevicesDirectory(in: folder)
        if FileManager.default.fileExists(atPath: legacy.path) {
            result.append(legacy)
        }
        return result
    }

    public static func deviceDirectory(in folder: URL, deviceID: String) -> URL {
        devicesDirectory(in: folder).appendingPathComponent(safeComponent(deviceID), isDirectory: true)
    }

    public static func eventsDirectory(in folder: URL, deviceID: String) -> URL {
        deviceDirectory(in: folder, deviceID: deviceID)
            .appendingPathComponent("events", isDirectory: true)
    }

    public static func snapshotsDirectory(in folder: URL, deviceID: String) -> URL {
        deviceDirectory(in: folder, deviceID: deviceID)
            .appendingPathComponent("snapshots", isDirectory: true)
    }

    public static func deviceInfoFile(in folder: URL, deviceID: String) -> URL {
        deviceDirectory(in: folder, deviceID: deviceID)
            .appendingPathComponent("device.json")
    }

    public static func safeComponent(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let filtered = value.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let result = String(filtered)
        return result.isEmpty ? "device" : result
    }

    public static func dayFolder(forMillis millis: Int64) -> String {
        PomoDate.dayString(PomoEventTime.date(millis: millis))
    }

    /// Write an immutable file: hidden temporary file in the same directory,
    /// read-back verification, then atomic rename. Never replaces an existing file.
    public static func writeImmutable(
        _ data: Data,
        to destination: URL,
        verify: (Data) -> Bool
    ) throws {
        let fm = FileManager.default
        let directory = destination.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let temp = directory.appendingPathComponent(
            ".\(UUID().uuidString).tmp"
        )
        do {
            try data.write(to: temp, options: .atomic)
            let readBack = try Data(contentsOf: temp)
            guard readBack == data, verify(readBack) else {
                throw NSError(
                    domain: "PomoSync", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Sync file verification failed"]
                )
            }
            try fm.moveItem(at: temp, to: destination)
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }

    /// Atomically create or replace a mutable metadata file (used for device.json).
    public static func writeAtomicReplacing(
        _ data: Data,
        to destination: URL,
        verify: (Data) -> Bool
    ) throws {
        let fm = FileManager.default
        let directory = destination.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let temp = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
        do {
            try data.write(to: temp, options: .atomic)
            let readBack = try Data(contentsOf: temp)
            guard readBack == data, verify(readBack) else {
                throw NSError(
                    domain: "PomoSync", code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "Device info verification failed"]
                )
            }
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: temp)
            } else {
                try fm.moveItem(at: temp, to: destination)
            }
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }
}
