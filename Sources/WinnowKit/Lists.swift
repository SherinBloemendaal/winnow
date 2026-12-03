import Foundation

/// How the list of apps is ordered.
public enum AppSort: String, CaseIterable, Sendable {
    case size
    case name
    case lastUsed

    /// Size: largest first, apps still being measured last. Name: A to Z. Last used: longest
    /// ago first, apps without a date last. Ties go by name.
    public func sorted(_ apps: [InstalledApp]) -> [InstalledApp] {
        apps.sorted { a, b in
            switch self {
            case .size:
                if (a.size ?? -1) != (b.size ?? -1) { return (a.size ?? -1) > (b.size ?? -1) }
            case .name:
                break
            case .lastUsed:
                if a.lastUsed != b.lastUsed {
                    return (a.lastUsed ?? .distantFuture) < (b.lastUsed ?? .distantFuture)
                }
            }
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.url.path < b.url.path : order == .orderedAscending
        }
    }
}

/// The filters behind the sidebar's lists.
public enum AppFilter {
    public static func isLarge(_ app: InstalledApp, thresholdBytes: Int64) -> Bool {
        (app.size ?? 0) >= thresholdBytes
    }

    /// Last opened at least this many months ago. An app without a known date does not count:
    /// not knowing is not the same as not using.
    public static func isLongUnused(_ app: InstalledApp, months: Int, now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard let lastUsed = app.lastUsed, let limit = calendar.date(byAdding: .month, value: -months, to: now) else {
            return false
        }
        return lastUsed <= limit
    }

    public static func matches(_ app: InstalledApp, search: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || app.name.localizedCaseInsensitiveContains(query)
    }
}

/// How full the disk is.
public struct DiskSpace: Sendable, Equatable {
    public var volumeName: String
    public var total: Int64
    public var available: Int64

    public var used: Int64 { max(total - available, 0) }

    public init(volumeName: String, total: Int64, available: Int64) {
        self.volumeName = volumeName
        self.total = total
        self.available = available
    }

    /// What a volume says about itself.
    public typealias VolumeFacts = (name: String?, total: Int?, available: Int64?)

    /// The volume that holds `url`. The reader is injected so tests do not read a real disk.
    public static func read(
        at url: URL,
        using reader: @Sendable (URL) throws -> VolumeFacts = DiskSpace.systemVolume
    ) throws -> DiskSpace {
        let facts = try reader(url)
        return DiskSpace(
            volumeName: facts.name ?? url.path(percentEncoded: false),
            total: Int64(facts.total ?? 0),
            available: facts.available ?? 0
        )
    }

    /// Asks macOS. The available space counts what the system can free for important use.
    public static let systemVolume: @Sendable (URL) throws -> VolumeFacts = { url in
        let values = try url.resourceValues(forKeys: [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
        ])
        return (values.volumeName, values.volumeTotalCapacity, values.volumeAvailableCapacityForImportantUsage)
    }
}
