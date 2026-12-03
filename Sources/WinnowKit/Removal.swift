import Foundation

/// Moves one item to the Trash and says where it ended up.
public protocol Trashing: Sendable {
    func trash(_ url: URL) throws -> URL
}

/// The Trash of macOS. The only way this app takes anything away from where it is.
public struct SystemTrash: Trashing {
    private let move: @Sendable (URL) throws -> URL?

    /// `move` is `FileManager.trashItem` unless a test passes its own.
    public init(move: @escaping @Sendable (URL) throws -> URL? = SystemTrash.fileManagerTrash) {
        self.move = move
    }

    public static let fileManagerTrash: @Sendable (URL) throws -> URL? = { url in
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return resulting as URL?
    }

    public func trash(_ url: URL) throws -> URL {
        guard let resulting = try move(url) else {
            // Moved, but the system did not say where to: it cannot be put back by this app.
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path(percentEncoded: false)])
        }
        return resulting
    }
}

/// What tells one file from every other on this Mac, also after it was moved or renamed:
/// its volume and its number on that volume.
public struct FileIdentity: Codable, Hashable, Sendable {
    public var volume: UInt64
    public var file: UInt64

    public init(volume: UInt64, file: UInt64) {
        self.volume = volume
        self.file = file
    }

    /// Of the item at the path itself; a link at its end is not followed.
    public init?(of url: URL) {
        var info = stat()
        let found = url.withUnsafeFileSystemRepresentation { pointer -> Bool in
            guard let pointer else { return false }
            return lstat(pointer, &info) == 0
        }
        guard found else { return nil }
        volume = UInt64(truncatingIfNeeded: info.st_dev)
        file = UInt64(info.st_ino)
    }
}

/// One item that went to the Trash: where it was and where it is now.
public struct TrashedItem: Codable, Hashable, Sendable {
    public var original: URL
    public var trashed: URL
    public var kind: ItemKind
    public var size: Int64
    /// The file as it lay in the Trash right after the move. Put back only moves the item at
    /// `trashed` when it is still this one.
    public var identity: FileIdentity?

    public init(original: URL, trashed: URL, kind: ItemKind, size: Int64, identity: FileIdentity?) {
        self.original = original
        self.trashed = trashed
        self.kind = kind
        self.size = size
        self.identity = identity
    }
}

/// One removal, as kept in the history.
public struct RemovalRecord: Codable, Identifiable, Hashable, Sendable {
    /// What was removed: an app with its parts, or what an app removed earlier left behind.
    public enum Source: String, Codable, Sendable {
        case app
        case leftovers
    }

    public var id: UUID
    public var date: Date
    public var name: String?
    public var bundleID: String?
    public var items: [TrashedItem]
    public var source: Source
    /// For the removal of an app: every Library item the rules tied to the app at that
    /// moment, also the ones that stayed. Leftovers in places that stand for app groups are
    /// only listed when they are in here.
    public var attached: [AttachedName]

    public var size: Int64 { items.reduce(0) { $0 + $1.size } }

    public init(
        id: UUID = UUID(),
        date: Date,
        name: String?,
        bundleID: String?,
        items: [TrashedItem],
        source: Source = .app,
        attached: [AttachedName] = []
    ) {
        self.id = id
        self.date = date
        self.name = name
        self.bundleID = bundleID
        self.items = items
        self.source = source
        self.attached = attached
    }

    /// Records written before `source` and `attached` existed still load: such a record is
    /// the removal of an app when the app's bundle is among its items, and has nothing
    /// attached.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        date = try values.decode(Date.self, forKey: .date)
        name = try values.decodeIfPresent(String.self, forKey: .name)
        bundleID = try values.decodeIfPresent(String.self, forKey: .bundleID)
        items = try values.decode([TrashedItem].self, forKey: .items)
        source = try values.decodeIfPresent(Source.self, forKey: .source)
            ?? (items.contains { $0.kind == .app } ? .app : .leftovers)
        attached = try values.decodeIfPresent([AttachedName].self, forKey: .attached) ?? []
    }

    /// Items that are still where the Trash put them, so they can be put back.
    public var itemsInTrash: [TrashedItem] {
        items.filter { Paths.status($0.trashed).exists }
    }
}

/// An item that was not moved, with the reason.
public struct RemovalFailure: Sendable {
    public enum Reason: Sendable, Equatable {
        case refused(SafetyViolation)
        /// The Trash did not take it; the system's message.
        case trashFailed(String)
        /// Not tried, because the app's bundle could not be moved.
        case skipped
    }

    public var item: RelatedItem
    public var reason: Reason
}

public struct RemovalOutcome: Sendable {
    /// Nil when nothing was moved.
    public var record: RemovalRecord?
    public var failures: [RemovalFailure]
}

public struct PutBackFailure: Sendable {
    public enum Reason: Sendable, Equatable {
        case noLongerInTrash
        /// The recorded place is not inside a Trash folder; nothing is moved from elsewhere.
        case notInTrash
        /// Another file lies at the recorded place in the Trash now.
        case notTheSameItem
        /// The recorded original place is not a place this app removes from.
        case originalPlaceNotAllowed
        /// Something else is now at the original place; it is never overwritten.
        case originalPlaceTaken
        case moveFailed(String)
    }

    public var item: TrashedItem
    public var reason: Reason
}

public struct PutBackOutcome: Sendable {
    public var restored: [TrashedItem]
    public var failures: [PutBackFailure]
    /// The record with only the items that are still in the Trash, or nil when all are back.
    public var remaining: RemovalRecord?
}

/// Moves items to the Trash and back.
public struct RemovalEngine: Sendable {
    public let roots: ScanRoots
    public let trash: any Trashing

    public init(roots: ScanRoots, trash: any Trashing = SystemTrash()) {
        self.roots = roots
        self.trash = trash
    }

    /// Moves the items to the Trash. `app` is the app they belong to, nil for leftovers.
    ///
    /// The app is read from disk again first, so a bundle that changed since it was listed is
    /// judged by what it is now, and checked for protection. Then each item is checked against
    /// the safety rules right before it moves.
    ///
    /// The app's bundle goes first. When it cannot be moved nothing else is touched, so an
    /// app that stays never loses its files.
    ///
    /// `attached` are the names of all Library items the rules tied to the app, kept in the
    /// record so that what stays behind can be recognised later.
    ///
    /// `progress` gets the record as it stands after every item that moved. Writing it down
    /// each time leaves a usable record when the app quits or crashes halfway.
    public func remove(
        _ items: [RelatedItem],
        of app: InstalledApp?,
        name: String?,
        bundleID: String?,
        context: SafetyContext,
        attached: [AttachedName] = [],
        now: Date = .now,
        progress: ((RemovalRecord) -> Void)? = nil
    ) -> RemovalOutcome {
        // For leftovers the services and bundles on disk are read here, unless the caller
        // already did that once for several groups (`SafetyContext.withLivingOwners`).
        let context = app == nil ? context.withLivingOwners(roots: roots) : context
        let policy = SafetyPolicy(roots: roots, context: context)
        let ordered = items.filter { $0.kind == .app } + items.filter { $0.kind != .app }

        func refuseAll(_ protection: Protection) -> RemovalOutcome {
            let refused = ordered.map { RemovalFailure(item: $0, reason: .refused(.appIsProtected(protection))) }
            return RemovalOutcome(record: nil, failures: refused)
        }
        // A protected app (running, part of macOS, marked by the user) loses nothing.
        var current = app
        if let app {
            guard let fresh = AppScanner(roots: roots, lastUsed: { _ in nil }).app(at: app.url) else {
                return refuseAll(.notAnApp)
            }
            if let protection = policy.protection(of: fresh) { return refuseAll(protection) }
            current = fresh
        }
        // Whether the app's Library files may go is decided now, with the bundle still in its
        // place. Asked again later, the bundle in the Trash would pass for another copy.
        let offersLibraryItems = current.map(policy.offersLibraryItems) ?? false

        var record = RemovalRecord(
            date: now,
            name: name,
            bundleID: bundleID,
            items: [],
            source: app == nil ? .leftovers : .app,
            attached: app == nil ? [] : attached
        )
        var failures: [RemovalFailure] = []
        var bundleFailed = false

        for item in ordered {
            if bundleFailed {
                failures.append(RemovalFailure(item: item, reason: .skipped))
                continue
            }
            do {
                try policy.checkItem(item, of: current, offersLibraryItems: offersLibraryItems)
                let destination = try trash.trash(item.url)
                record.items.append(TrashedItem(
                    original: item.url,
                    trashed: destination,
                    kind: item.kind,
                    size: item.size,
                    identity: FileIdentity(of: destination)
                ))
                progress?(record)
            } catch let violation as SafetyViolation {
                failures.append(RemovalFailure(item: item, reason: .refused(violation)))
                bundleFailed = item.kind == .app
            } catch {
                failures.append(RemovalFailure(item: item, reason: .trashFailed(error.localizedDescription)))
                bundleFailed = item.kind == .app
            }
        }
        return RemovalOutcome(record: record.items.isEmpty ? nil : record, failures: failures)
    }

    /// Moves the items of a removal from the Trash back to where they were.
    ///
    /// An item only moves when the recorded place is inside a Trash folder of this user, the
    /// file there is still the one that was put there (same volume and file number), and the
    /// place it goes back to is one this app removes from. Nothing that is at an original
    /// place now is overwritten. An item that could not go back stays in the
    /// record, unless it is gone from the Trash.
    public func putBack(_ record: RemovalRecord) -> PutBackOutcome {
        var restored: [TrashedItem] = []
        var failures: [PutBackFailure] = []
        var remaining: [TrashedItem] = []
        let files = FileManager.default
        let policy = SafetyPolicy(roots: roots, context: SafetyContext())

        func keep(_ item: TrashedItem, _ reason: PutBackFailure.Reason) {
            failures.append(PutBackFailure(item: item, reason: reason))
            remaining.append(item)
        }

        for item in record.items {
            guard Paths.status(item.trashed).exists else {
                failures.append(PutBackFailure(item: item, reason: .noLongerInTrash))
                continue
            }
            guard policy.isInUserTrash(item.trashed) else {
                keep(item, .notInTrash)
                continue
            }
            guard policy.isRemovalPlace(item.original, kind: item.kind) else {
                keep(item, .originalPlaceNotAllowed)
                continue
            }
            guard let identity = item.identity, FileIdentity(of: item.trashed) == identity else {
                keep(item, .notTheSameItem)
                continue
            }
            guard !Paths.status(item.original).exists else {
                keep(item, .originalPlaceTaken)
                continue
            }
            do {
                try files.createDirectory(at: item.original.deletingLastPathComponent(), withIntermediateDirectories: true)
                try files.moveItem(at: item.trashed, to: item.original)
                restored.append(item)
            } catch {
                keep(item, .moveFailed(error.localizedDescription))
            }
        }
        var rest: RemovalRecord?
        if !remaining.isEmpty {
            rest = record
            rest?.items = remaining
        }
        return PutBackOutcome(restored: restored, failures: failures, remaining: rest)
    }
}
