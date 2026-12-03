import Foundation

/// What reading the history gave.
public struct HistoryLoad: Sendable {
    /// The readable removals, newest first.
    public var records: [RemovalRecord]
    /// How many records in the file could not be read.
    public var damagedRecords: Int
    /// Where the damaged file was moved to, so nothing in it is lost. Nil when it was fine.
    public var movedAside: URL?
}

/// The history file is damaged and could not be moved aside either. It was left exactly as
/// it is; nothing may be saved over it.
public struct HistoryUnreadable: Error, Sendable {
    public var file: URL
    public var reason: String
}

/// The list of past removals, kept as one JSON file.
public struct HistoryStore: Sendable {
    public let file: URL

    public init(file: URL) {
        self.file = file
    }

    /// One record of the file, or nil in its place when that record cannot be read.
    private struct Tolerant: Decodable {
        var record: RemovalRecord?

        init(from decoder: any Decoder) {
            record = try? RemovalRecord(from: decoder)
        }
    }

    /// Reads the saved removals. An empty list when nothing was saved yet.
    ///
    /// The file is read record by record, so one damaged record does not take the others
    /// with it. When anything in it is damaged the whole file is first moved aside under a
    /// dated name and the readable records are saved again; the caller tells the user. When
    /// that move fails this throws, and the caller must not save: the damaged file is then
    /// the only copy.
    public func load(now: Date = .now) throws(HistoryUnreadable) -> HistoryLoad {
        guard Paths.status(file).exists else { return HistoryLoad(records: [], damagedRecords: 0, movedAside: nil) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var records: [RemovalRecord] = []
        var damaged = 0
        var wholeFileDamaged = false
        if let data = try? Data(contentsOf: file), let entries = try? decoder.decode([Tolerant].self, from: data) {
            records = entries.compactMap(\.record).sorted { $0.date > $1.date }
            damaged = entries.count - records.count
        } else {
            wholeFileDamaged = true
        }
        guard wholeFileDamaged || damaged > 0 else {
            return HistoryLoad(records: records, damagedRecords: 0, movedAside: nil)
        }
        do {
            let aside = try moveAside(now: now)
            if !records.isEmpty { try save(records) }
            return HistoryLoad(records: records, damagedRecords: damaged, movedAside: aside)
        } catch {
            throw HistoryUnreadable(file: file, reason: error.localizedDescription)
        }
    }

    /// Moves the file to `history-damaged-<date>.json` next to it, with a number when that
    /// name is taken.
    private func moveAside(now: Date) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let folder = file.deletingLastPathComponent()
        let base = "\(file.deletingPathExtension().lastPathComponent)-damaged-\(formatter.string(from: now))"
        var aside = folder.appending(path: base + ".json")
        var number = 2
        while Paths.status(aside).exists {
            aside = folder.appending(path: "\(base)-\(number).json")
            number += 1
        }
        try FileManager.default.moveItem(at: file, to: aside)
        return aside
    }

    public func save(_ records: [RemovalRecord]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(records).write(to: file, options: .atomic)
    }

    /// The apps the history shows were removed with Winnow: one per bundle identifier.
    ///
    /// A record counts when it is the removal of an app and the app's bundle itself is among
    /// the items that went to the Trash and is not back at its place. Removing only some
    /// parts of an app that stays does not make it a removed app, and neither does a record
    /// that merely says so without the bundle. A record that is cleared or expires takes its
    /// app out of this list, and with it that app's leftovers.
    public static func removedApps(in records: [RemovalRecord]) -> [RemovedApp] {
        var apps: [String: RemovedApp] = [:]
        for record in records.sorted(by: { $0.date > $1.date }) where record.source == .app {
            guard let id = record.bundleID, BundleID.isValid(id),
                  record.items.contains(where: { $0.kind == .app && !Paths.status($0.original).exists })
            else { continue }
            let key = id.lowercased()
            var app = apps[key] ?? RemovedApp(bundleID: id, name: record.name ?? id)
            app.attached.formUnion(record.attached)
            apps[key] = app
        }
        return apps.values.sorted { $0.bundleID.lowercased() < $1.bundleID.lowercased() }
    }

    /// The records that are not older than the retention. Nil keeps everything. Only the list
    /// shrinks: what is in the Trash stays there.
    public static func pruned(_ records: [RemovalRecord], retentionDays: Int?, now: Date = .now) -> [RemovalRecord] {
        guard let retentionDays else { return records }
        let limit = now.addingTimeInterval(-Double(retentionDays) * 86400)
        return records.filter { $0.date >= limit }
    }
}
