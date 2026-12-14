import Foundation
import WinnowKit

/// What happened, in order, across fakes: stops and moves to the trash.
public final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []

    public init() {}

    public func add(_ entry: String) { lock.withLock { entries.append(entry) } }
    public var events: [String] { lock.withLock { entries } }
}

/// launchd and the process list of a fake Mac. A loaded job has a record as launchd reports
/// it; a running one has a process whose program shows in the process list, and stopping it
/// unloads it. Other programs and apps can be put in the process list for a number of reads.
/// The real launchd is never asked anything.
public final class FakeLaunchd: ServiceStopping, @unchecked Sendable {
    private struct Timed {
        var path: String
        /// Reads it is not seen in yet.
        var after: Int
        /// Reads it is seen in from then on; nil for ever.
        var reads: Int?

        func isSeen(at read: Int) -> Bool {
            read > after && reads.map { read <= after + $0 } ?? true
        }
    }

    private struct Job {
        var record: LoadedJob
        /// The program of its process, while it runs.
        var runs: String?
    }

    private let lock = NSLock()
    private var loaded: [String: Job] = [:]
    /// The program each process runs, by its id.
    private var processes: [Int32: String] = [:]
    private var nextPID: Int32 = 1000
    private var programs: [Timed] = []
    private var openApps: [URL] = []
    /// Apps that open after a number of reads: (bundle, reads before).
    private var opening: [(URL, Int)] = []
    private var reads = 0
    private var stops: [String] = []
    private var failing: Set<String> = []
    private let log: EventLog?

    public init(log: EventLog? = nil) {
        self.log = log
    }

    /// A loaded job that names its program by its path. Unless `running` is false the
    /// program runs.
    public func load(_ label: String, program: URL, running: Bool = true) {
        let path = program.path(percentEncoded: false)
        lock.withLock {
            let pid = running ? start(path) : nil
            loaded[label] = Job(record: LoadedJob(pid: pid, program: path), runs: running ? path : nil)
        }
    }

    /// A job an app registered through ServiceManagement, as launchd reports it: no program
    /// path, only its path inside the registering bundle and that bundle's identifier. With
    /// `running` its process runs that program.
    public func loadSubmitted(_ label: String, identifier: String, parent: String, running: URL? = nil) {
        let path = running?.path(percentEncoded: false)
        lock.withLock {
            let pid = path.map(start)
            loaded[label] = Job(record: LoadedJob(pid: pid, programIdentifier: identifier, parentBundleID: parent), runs: path)
        }
    }

    /// A new process running this program. Called with the lock held.
    private func start(_ path: String) -> Int32 {
        nextPID += 1
        processes[nextPID] = path
        return nextPID
    }

    /// A program that runs and that no stop ends, for ever or for this many reads. With
    /// `afterReads` it starts only after the process list was read that many times, as a
    /// job that launchd starts again.
    public func keepRunning(_ program: URL, reads: Int? = nil, afterReads: Int = 0) {
        lock.withLock { programs.append(Timed(path: program.path(percentEncoded: false), after: afterReads, reads: reads)) }
    }

    /// An app that is open, by its bundle.
    public func open(_ bundle: URL) {
        lock.withLock { openApps.append(bundle) }
    }

    /// An app that opens once the process list was read this many times.
    public func open(_ bundle: URL, afterReads count: Int) {
        lock.withLock { opening.append((bundle, count)) }
    }

    /// The app with this bundle quits.
    public func close(_ bundle: URL) {
        lock.withLock { openApps.removeAll { $0 == bundle } }
    }

    /// Stopping this label fails with an error after it took effect.
    public func failStopping(_ label: String) {
        lock.withLock { _ = failing.insert(label) }
    }

    /// The labels that were asked to stop, in order.
    public var stopped: [String] { lock.withLock { stops } }

    public func job(label: String) throws -> LoadedJob? {
        log?.add("plan \(label)")
        return lock.withLock { loaded[label]?.record }
    }

    public func stop(label: String) throws -> ServiceStop {
        log?.add("stop \(label)")
        let (result, fails) = lock.withLock { () -> (ServiceStop, Bool) in
            stops.append(label)
            guard let job = loaded.removeValue(forKey: label) else { return (.notLoaded, failing.contains(label)) }
            if let pid = job.record.pid { processes[pid] = nil }
            return (.stopped, failing.contains(label))
        }
        if fails { throw CocoaError(.featureUnsupported) }
        return result
    }

    public func snapshot() -> RunningSnapshot {
        lock.withLock {
            reads += 1
            let jobs = loaded.values.compactMap(\.runs)
            let live = programs.filter { $0.isSeen(at: reads) }.map(\.path)
            let apps = openApps + opening.filter { reads > $0.1 }.map(\.0)
            return RunningSnapshot(bundleURLs: apps, executablePaths: jobs + live)
        }
    }

    /// The reader the removal engine takes.
    public var running: @Sendable () -> RunningSnapshot {
        { [self] in snapshot() }
    }

    /// The program a process runs, by its id; nil for one that does not run.
    public var programOfPID: @Sendable (Int32) -> String? {
        { [self] pid in lock.withLock { processes[pid] } }
    }
}

/// A trash that writes each move into a log, then moves like `FolderTrash`.
public struct LoggingTrash: Trashing {
    public let inner: FolderTrash
    public let log: EventLog

    public init(inner: FolderTrash, log: EventLog) {
        self.inner = inner
        self.log = log
    }

    public func trash(_ url: URL) throws -> URL {
        log.add("trash \(url.lastPathComponent)")
        return try inner.trash(url)
    }
}

/// A trash for a bundle this user may not move, as one owned by the system: it says so up
/// front, and refuses the move. With `inner` it hands every move to that trash, as the Library
/// items of such an app, which this user may move.
public struct ImmovableTrash: Trashing {
    public let inner: (any Trashing)?

    public init(inner: (any Trashing)? = nil) {
        self.inner = inner
    }

    public func canMove(_ url: URL) -> Bool { false }

    public func trash(_ url: URL) throws -> URL {
        guard let inner else { throw CocoaError(.fileWriteNoPermission) }
        return try inner.trash(url)
    }
}

/// Finder on a fake Mac, moving with an administrator's password. Each call is written into
/// the log; what it does is set per direction. As Finder does, it moves an item to the top level
/// of the trash folder. No real Apple Event is ever sent.
public final class FakePrivilegedTrash: PrivilegedTrashing, @unchecked Sendable {
    public enum Answer: Sendable {
        /// To the trash folder, or back into the folder asked for under the item's name, and
        /// reports that place.
        case moves
        case refuses(PrivilegedMoveError)
        /// Moves the item to this place and reports it.
        case movesTo(URL)
        /// Moves as `moves`, but reports this place instead.
        case movesReporting(URL)
        /// Moves the item (to this place, or as `moves` when nil), then throws this error, as a
        /// reply that came too late or a question for the new place that failed.
        case movesThenFails(URL?, PrivilegedMoveError)
    }

    private let lock = NSLock()
    private let folder: URL
    private let log: EventLog?
    private let trashAnswer: Answer
    private let putBackAnswer: Answer
    private var trashCalls: [URL] = []
    private var putBackCalls: [URL] = []

    /// `folder` is the trash folder of the fake Mac.
    public init(folder: URL, log: EventLog? = nil, trash: Answer = .moves, putBack: Answer = .moves) {
        self.folder = folder
        self.log = log
        trashAnswer = trash
        putBackAnswer = putBack
    }

    /// The items it was asked to move to the trash, in order, by the path it was given.
    public var trashed: [URL] { lock.withLock { trashCalls } }
    /// The items it was asked to put back, in order, by the path it was given.
    public var putBack: [URL] { lock.withLock { putBackCalls } }

    public func trash(_ url: URL) throws(PrivilegedMoveError) -> URL {
        log?.add("administrator trash \(url.lastPathComponent)")
        lock.withLock { trashCalls.append(url) }
        return try answer(trashAnswer, moving: url, normally: Self.free(folder.appending(path: url.lastPathComponent)))
    }

    public func putBack(_ trashed: URL, into folder: URL) throws(PrivilegedMoveError) -> URL {
        log?.add("administrator put back \(trashed.lastPathComponent)")
        lock.withLock { putBackCalls.append(trashed) }
        return try answer(putBackAnswer, moving: trashed, normally: folder.appending(path: trashed.lastPathComponent))
    }

    private func answer(_ answer: Answer, moving url: URL, normally place: URL) throws(PrivilegedMoveError) -> URL {
        switch answer {
        case .moves:
            return try Self.move(url, to: place)
        case .refuses(let error):
            throw error
        case .movesTo(let other):
            return try Self.move(url, to: other)
        case .movesReporting(let reported):
            _ = try Self.move(url, to: place)
            return reported
        case .movesThenFails(let other, let error):
            _ = try Self.move(url, to: other ?? place)
            throw error
        }
    }

    /// The place, or one with " 2" added to its name when that is taken, as the Trash does.
    private static func free(_ place: URL) -> URL {
        guard FileManager.default.fileExists(atPath: place.path(percentEncoded: false)) else { return place }
        let stem = place.deletingPathExtension().lastPathComponent + " 2"
        let name = place.pathExtension.isEmpty ? stem : stem + "." + place.pathExtension
        return place.deletingLastPathComponent().appending(path: name)
    }

    private static func move(_ url: URL, to place: URL) throws(PrivilegedMoveError) -> URL {
        do {
            try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: url, to: place)
            return place
        } catch {
            throw .failed(error.localizedDescription)
        }
    }
}
