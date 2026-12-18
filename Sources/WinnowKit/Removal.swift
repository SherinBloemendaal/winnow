import Foundation

/// Moves one item to the Trash and says where it ended up.
public protocol Trashing: Sendable {
    func trash(_ url: URL) throws -> URL
    /// Whether this user can move the item at all. Asked before an app's background
    /// services are stopped, so a bundle that cannot move never loses them for nothing.
    func canMove(_ url: URL) -> Bool
}

public extension Trashing {
    /// Moving a folder to another folder needs write permission on the folder itself and on
    /// the one it is in.
    func canMove(_ url: URL) -> Bool {
        let item = url.path(percentEncoded: false)
        let parent = url.deletingLastPathComponent().path(percentEncoded: false)
        return access(item, W_OK) == 0 && access(parent, W_OK) == 0
    }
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
    /// The file as it lay in the Trash right after the move, or for an item an administrator
    /// moved, as it was read right before the move. Put back only moves the item at `trashed`
    /// when it is still this one.
    public var identity: FileIdentity?
    /// Whether macOS moved it with an administrator's password (`PrivilegedTrashing`), as an
    /// app that belongs to the system. Putting it back needs an administrator too.
    public var byAdministrator: Bool

    public init(original: URL, trashed: URL, kind: ItemKind, size: Int64, identity: FileIdentity?, byAdministrator: Bool = false) {
        self.original = original
        self.trashed = trashed
        self.kind = kind
        self.size = size
        self.identity = identity
        self.byAdministrator = byAdministrator
    }

    /// Items written before `byAdministrator` existed still load: this user moved them.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        original = try values.decode(URL.self, forKey: .original)
        trashed = try values.decode(URL.self, forKey: .trashed)
        kind = try values.decode(ItemKind.self, forKey: .kind)
        size = try values.decode(Int64.self, forKey: .size)
        identity = try values.decodeIfPresent(FileIdentity.self, forKey: .identity)
        byAdministrator = try values.decodeIfPresent(Bool.self, forKey: .byAdministrator) ?? false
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
    /// The labels of the launchd jobs the removal stopped before the app's bundle moved.
    /// Put back does not start them again: they start when the app is opened again.
    public var stoppedServices: [String]

    public var size: Int64 { items.reduce(0) { $0 + $1.size } }

    /// Whether an administrator's password moved any of its items, as an app that belongs to
    /// the system.
    public var movedWithAdministrator: Bool { items.contains(where: \.byAdministrator) }

    public init(
        id: UUID = UUID(),
        date: Date,
        name: String?,
        bundleID: String?,
        items: [TrashedItem],
        source: Source = .app,
        attached: [AttachedName] = [],
        stoppedServices: [String] = []
    ) {
        self.id = id
        self.date = date
        self.name = name
        self.bundleID = bundleID
        self.items = items
        self.source = source
        self.attached = attached
        self.stoppedServices = stoppedServices
    }

    /// Records written before `source`, `attached` and `stoppedServices` existed still load:
    /// such a record is the removal of an app when the app's bundle is among its items, and
    /// has nothing attached and nothing stopped.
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
        stoppedServices = try values.decodeIfPresent([String].self, forKey: .stoppedServices) ?? []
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
        /// The Trash did not take the app's bundle because macOS denied it, although this user
        /// may move the bundle (`Trashing.canMove`). macOS does that to an app without App
        /// Management in Privacy & Security. Whether Winnow has that permission cannot be read,
        /// so the denial is all there is to go by.
        case permissionDenied
        /// The app's bundle needed an administrator, and macOS did not move it as asked.
        case administratorMove(PrivilegedMoveError)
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
    /// The labels of the launchd jobs that were stopped, also when nothing moved after all.
    public var stoppedServices: [String] = []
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
        /// An item an administrator moved has another name in the Trash than at its original
        /// place. Finder moves it back under the name it has, so it is left alone.
        case renamedInTrash
        /// An item an administrator moved, and macOS did not move it back as asked.
        case administratorMove(PrivilegedMoveError)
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
    /// Moves the app's bundle when this user may not (`Trashing.canMove`), and puts it back.
    /// Never used for anything else.
    public let privileged: any PrivilegedTrashing
    /// Stops the app's background services right before its bundle moves.
    public let services: any ServiceStopping
    /// Reads what runs right now. The context of a removal holds what ran when it was asked
    /// for; this is read again right before the bundle moves, and after stopping services.
    public let running: @Sendable () -> RunningSnapshot
    /// How long, in seconds, the removal waits at most for the programs of stopped services
    /// to end.
    public let stopWait: TimeInterval
    /// How long, in seconds, nothing may run from inside the bundle before it moves: two
    /// quiet reads this far apart. A job that launchd starts again shows up in between.
    public let quietWindow: TimeInterval
    /// The path of the program a process runs, by its id. Tells which program a running
    /// launchd job really runs.
    public let programOfPID: @Sendable (Int32) -> String?

    public init(
        roots: ScanRoots,
        trash: any Trashing = SystemTrash(),
        privileged: any PrivilegedTrashing,
        services: any ServiceStopping,
        running: @escaping @Sendable () -> RunningSnapshot,
        stopWait: TimeInterval = 3,
        quietWindow: TimeInterval = 0.5,
        programOfPID: @escaping @Sendable (Int32) -> String?
    ) {
        self.roots = roots
        self.trash = trash
        self.privileged = privileged
        self.services = services
        self.running = running
        self.stopWait = stopWait
        self.quietWindow = quietWindow
        self.programOfPID = programOfPID
    }

    /// Moves the items to the Trash. `app` is the app they belong to, nil for leftovers.
    ///
    /// The app is read from disk again first, so a bundle that changed since it was listed is
    /// judged by what it is now, and checked for protection. Then each item is checked against
    /// the safety rules right before it moves.
    ///
    /// The app's bundle goes first. When it cannot be moved nothing else is touched, so an
    /// app that stays never loses its files. A bundle this user may not move (one that belongs
    /// to the system) goes through `privileged`, so macOS asks for an administrator password;
    /// it then has to land in a Trash folder of this user, or it counts as not moved. The
    /// Library items always go through `trash`.
    ///
    /// `attached` are the names of all Library items the rules tied to the app, kept in the
    /// record so that what stays behind can be recognised later.
    ///
    /// Right before the bundle moves, after every other check has passed, the app's launchd
    /// jobs are stopped (`stopBackgroundServices`). Whatever runs from inside the bundle that
    /// those jobs do not account for, or something that still runs afterwards, refuses the
    /// whole removal. While the app's services run, a removal
    /// without the bundle is refused: they still use its files.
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

        func refuseAll(_ protection: Protection, stopped: [String] = []) -> RemovalOutcome {
            let refused = ordered.map { RemovalFailure(item: $0, reason: .refused(.appIsProtected(protection))) }
            return RemovalOutcome(record: nil, failures: refused, stoppedServices: stopped)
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

        func passes(_ item: RelatedItem) -> Bool {
            do {
                try policy.checkItem(item, of: current, offersLibraryItems: offersLibraryItems)
                return true
            } catch {
                return false
            }
        }
        // Background services are stopped only when the bundle is about to move: it is
        // among the items and passes its own checks. A bundle that is refused leaves them be.
        var stopped: [String] = []
        if let current, let path = Paths.real(current.url) {
            if let bundle = ordered.first(where: { $0.kind == .app }) {
                if passes(bundle) {
                    // Only launch agents in the user's Library that may go with the app are read.
                    let agents = ordered.filter { $0.kind == .launchAgents && passes($0) }.map(\.url)
                    let result = stopBackgroundServices(of: current, bundle: path, agents: agents, policy: policy)
                    stopped = result.stopped
                    if let refusal = result.refusal { return refuseAll(refusal, stopped: stopped) }
                }
            } else {
                switch running().state(ofBundleAt: path, bundleID: current.bundleID?.lowercased()) {
                case .open: return refuseAll(.running)
                case .backgroundOnly: return refuseAll(.servicesRunning)
                case .notRunning: break
                }
            }
        }

        var record = RemovalRecord(
            date: now,
            name: name,
            bundleID: bundleID,
            items: [],
            source: app == nil ? .leftovers : .app,
            attached: app == nil ? [] : attached,
            stoppedServices: stopped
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
                if item.kind == .app, !trash.canMove(item.url) {
                    let moved = try trashAsAdministrator(item, policy: policy)
                    record.items.append(moved)
                } else {
                    let destination = try trash.trash(item.url)
                    record.items.append(TrashedItem(
                        original: item.url,
                        trashed: destination,
                        kind: item.kind,
                        size: item.size,
                        identity: FileIdentity(of: destination)
                    ))
                }
                progress?(record)
            } catch let violation as SafetyViolation {
                failures.append(RemovalFailure(item: item, reason: .refused(violation)))
                bundleFailed = item.kind == .app
            } catch let refusal as PrivilegedMoveError {
                failures.append(RemovalFailure(item: item, reason: .administratorMove(refusal)))
                bundleFailed = true
            } catch {
                // A bundle only reaches the Trash here after `canMove` said this user may move
                // it, so a denial is macOS refusing Winnow. A Library item keeps the system's
                // own message.
                let reason: RemovalFailure.Reason = item.kind == .app && Self.isPermissionDenied(error)
                    ? .permissionDenied
                    : .trashFailed(error.localizedDescription)
                failures.append(RemovalFailure(item: item, reason: reason))
                bundleFailed = item.kind == .app
            }
        }
        return RemovalOutcome(record: record.items.isEmpty ? nil : record, failures: failures, stoppedServices: stopped)
    }

    /// Whether the Trash refused for lack of permission: `EPERM` or `EACCES`, or Cocoa's
    /// `NSFileWriteNoPermissionError`, on the error itself or on an error it wraps.
    public static func isPermissionDenied(_ error: any Error) -> Bool {
        let failure = error as NSError
        switch (failure.domain, failure.code) {
        case (NSPOSIXErrorDomain, Int(EPERM)), (NSPOSIXErrorDomain, Int(EACCES)), (NSCocoaErrorDomain, NSFileWriteNoPermissionError):
            return true
        default:
            guard let underlying = failure.userInfo[NSUnderlyingErrorKey] as? NSError else { return false }
            return isPermissionDenied(underlying)
        }
    }

    /// Moves an app's bundle that this user may not move through `privileged`.
    ///
    /// Finder gets the bundle by its real path, so a folder above it that was swapped for a
    /// link after the checks cannot send the move elsewhere. The bundle's identity is read
    /// right before the move. The place macOS reports counts when it lies in a Trash folder of
    /// this user and holds that same item.
    ///
    /// macOS may have moved the bundle although the answer says otherwise: the reply came too
    /// late, the question for its new place failed, or the place it named is wrong. So when the
    /// bundle is gone from where it was, this user's Trash folders are searched for it by its
    /// identity; found, it counts as moved. Gone and not found, nothing is recorded for it
    /// (`movedButNotFound`), or the place macOS named when the bundle is there. Either way
    /// nothing else moves after it.
    private func trashAsAdministrator(_ item: RelatedItem, policy: SafetyPolicy) throws -> TrashedItem {
        guard let real = Paths.real(item.url).map({ URL(filePath: $0) }), let identity = FileIdentity(of: real) else {
            throw SafetyViolation.missing
        }
        func moved(to place: URL) -> TrashedItem {
            TrashedItem(original: item.url, trashed: place, kind: item.kind, size: item.size, identity: identity, byAdministrator: true)
        }
        let failure: PrivilegedMoveError
        do throws(PrivilegedMoveError) {
            let destination = try privileged.trash(real)
            if destination.isFileURL, policy.isInUserTrash(destination), FileIdentity(of: destination) == identity {
                return moved(to: destination)
            }
            failure = .unexpectedLocation(destination)
        } catch {
            failure = error
        }
        guard !Paths.status(real).exists else { throw failure }
        if let found = policy.findInUserTrash(identity) { return moved(to: found) }
        if case .unexpectedLocation(let place) = failure, FileIdentity(of: place) == identity { throw failure }
        throw PrivilegedMoveError.movedButNotFound
    }

    /// Reads what runs now and refuses when the app itself is open. Otherwise it plans
    /// before it stops anything (`StopPlan`): the app's jobs that launchd has loaded with a
    /// program inside this bundle, whether they run right now or not. It refuses, still
    /// without stopping anything, when something runs from inside the bundle that those jobs
    /// do not start. A bundle this user may not move does not refuse: an administrator moves
    /// it after the stop, and when that does not happen the stopped labels are still reported.
    ///
    /// Then it stops the jobs and waits, up to `stopWait`, until two reads `quietWindow`
    /// apart find nothing running from inside the bundle. Whatever still runs refuses.
    ///
    /// Every label asked to stop is reported as stopped unless launchd said it was not
    /// loaded: a stop that failed may still have taken effect halfway.
    private func stopBackgroundServices(
        of app: InstalledApp,
        bundle: String,
        agents: [URL],
        policy: SafetyPolicy
    ) -> (stopped: [String], refusal: Protection?) {
        let id = app.bundleID?.lowercased()
        let now = running()
        let state = now.state(ofBundleAt: bundle, bundleID: id)
        if state == .open { return ([], .running) }
        let candidates = ServiceLabels.labels(of: app, agents: agents, policy: policy)
        let plan = StopPlan(
            candidates: candidates, app: app, bundle: bundle, running: now,
            services: services, policy: policy, programOfPID: programOfPID
        )
        if !plan.uncovered.isEmpty { return ([], .unstoppablePrograms(plan.uncovered)) }
        guard !plan.labels.isEmpty || state == .backgroundOnly else { return ([], nil) }

        var stopped: [String] = []
        for label in plan.labels {
            do {
                if try services.stop(label: label) == .stopped { stopped.append(label) }
            } catch {
                stopped.append(label)
            }
        }
        let poll = min(0.1, quietWindow)
        let deadline = Date.now.addingTimeInterval(max(stopWait, quietWindow + poll))
        var quietSince: Date?
        while true {
            switch running().state(ofBundleAt: bundle, bundleID: id) {
            case .open:
                return (stopped, .running)
            case .backgroundOnly:
                quietSince = nil
            case .notRunning:
                let since = quietSince ?? .now
                if Date.now.timeIntervalSince(since) >= quietWindow { return (stopped, nil) }
                quietSince = since
            }
            guard Date.now < deadline else { return (stopped, .servicesStillRunning) }
            Thread.sleep(forTimeInterval: poll)
        }
    }

    /// Moves the items of a removal from the Trash back to where they were.
    ///
    /// An item only moves when the recorded place is inside a Trash folder of this user, the
    /// file there is still the one that was put there (same volume and file number), and the
    /// place it goes back to is one this app removes from. Nothing that is at an original
    /// place now is overwritten. An item that could not go back stays in the
    /// record, unless it is gone from the Trash.
    ///
    /// An item an administrator moved to the Trash goes back through `privileged`, after the
    /// same checks, and only under its own name: it must have the same name in the Trash.
    /// Finder gets both paths as they really are. Whether it went back is told by what is at
    /// its original place afterwards (the same item by its identity), also when macOS answered
    /// with an error, since the move may have happened after all. When macOS moved it to
    /// another place, the record keeps that place.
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
            if item.byAdministrator, item.trashed.lastPathComponent != item.original.lastPathComponent {
                keep(item, .renamedInTrash)
                continue
            }
            let folder = item.original.deletingLastPathComponent()
            do {
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
            } catch {
                keep(item, .moveFailed(error.localizedDescription))
                continue
            }
            guard item.byAdministrator else {
                do {
                    try files.moveItem(at: item.trashed, to: item.original)
                    restored.append(item)
                } catch {
                    keep(item, .moveFailed(error.localizedDescription))
                }
                continue
            }
            let source = Paths.real(item.trashed).map { URL(filePath: $0) } ?? item.trashed
            let target = Paths.real(folder).map { URL(filePath: $0) } ?? folder
            // What macOS answered: the place it reports, or its error. It only counts when the
            // item is not at its original place afterwards.
            let answer: PrivilegedMoveError
            do throws(PrivilegedMoveError) {
                answer = .unexpectedLocation(try privileged.putBack(source, into: target))
            } catch {
                answer = error
            }
            if FileIdentity(of: item.original) == identity {
                restored.append(item)
            } else if FileIdentity(of: item.trashed) == identity {
                keep(item, .administratorMove(answer))
            } else if case .unexpectedLocation(let landed) = answer, FileIdentity(of: landed) == identity {
                var moved = item
                moved.trashed = landed
                keep(moved, .administratorMove(answer))
            } else {
                failures.append(PutBackFailure(item: item, reason: .administratorMove(.movedButNotFound)))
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
