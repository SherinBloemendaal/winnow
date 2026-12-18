import Foundation
import WinnowKit

/// A fake Mac in a temporary folder: a home with a Library, an Applications folder, a system
/// folder, folders for services and other bundles, and a trash. Nothing in the tests touches
/// a real app or the real Library. The folders are left behind for the system to clean up;
/// the tests delete nothing themselves.
public struct Sandbox: Sendable {
    public let root: URL
    public let home: URL
    public let applications: URL
    public let userApplications: URL
    public let system: URL
    /// Named `.Trash`, as the real one: put back only takes items from a Trash folder.
    public let trashFolder: URL
    public let daemons: URL
    public let preferencePanes: URL
    public let helperTools: URL
    /// Stands for /Volumes: folders in it are mounted volumes.
    public let volumes: URL
    public let roots: ScanRoots

    public init() throws {
        let files = FileManager.default
        let made = files.temporaryDirectory.appending(path: "WinnowTests-\(UUID().uuidString)")
        try files.createDirectory(at: made, withIntermediateDirectories: true)
        // The temporary folder sits behind a link (/var to /private/var); work on the real path.
        guard let real = made.withUnsafeFileSystemRepresentation({ $0.flatMap { realpath($0, nil) } }) else {
            throw SandboxError(message: "no real path for \(made.path)")
        }
        defer { free(real) }
        root = URL(filePath: String(cString: real))
        home = root.appending(path: "home")
        applications = root.appending(path: "Applications")
        userApplications = home.appending(path: "Applications")
        system = root.appending(path: "System")
        trashFolder = home.appending(path: ".Trash")
        daemons = root.appending(path: "Library/LaunchDaemons")
        preferencePanes = root.appending(path: "Library/PreferencePanes")
        helperTools = root.appending(path: "Library/PrivilegedHelperTools")
        volumes = root.appending(path: "Volumes")
        for folder in [home.appending(path: "Library"), applications, userApplications, system, trashFolder, daemons, preferencePanes, helperTools, volumes] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        roots = ScanRoots(
            home: home,
            applicationFolders: [applications, userApplications],
            systemFolders: [system],
            serviceFolders: [home.appending(path: "Library/LaunchAgents"), daemons],
            bundleFolders: [preferencePanes, helperTools],
            volumesFolder: volumes,
            bootVolume: root,
            macLibrary: root.appending(path: "Library")
        )
    }

    public var library: URL { home.appending(path: "Library") }
    public var trash: FolderTrash { FolderTrash(folder: trashFolder) }
    /// A removal on a Mac where nothing runs.
    public var engine: RemovalEngine { engine() }

    /// Finder of this fake Mac, moving into its trash with an administrator's password.
    public var privilegedTrash: FakePrivilegedTrash { FakePrivilegedTrash(folder: trashFolder) }

    /// A removal with its own launchd and process list. It waits up to `stopWait` seconds
    /// for stopped programs to end, and wants `quietWindow` seconds without any.
    public func engine(
        launchd: FakeLaunchd = FakeLaunchd(),
        trash: (any Trashing)? = nil,
        privileged: (any PrivilegedTrashing)? = nil,
        stopWait: TimeInterval = 0,
        quietWindow: TimeInterval = 0
    ) -> RemovalEngine {
        RemovalEngine(
            roots: roots, trash: trash ?? self.trash, privileged: privileged ?? privilegedTrash,
            services: launchd, running: launchd.running,
            stopWait: stopWait, quietWindow: quietWindow, programOfPID: launchd.programOfPID
        )
    }

    /// The Mac's own Library (stands for /Library).
    public var macLibrary: URL { root.appending(path: "Library") }
    public var scanner: AppScanner { AppScanner(roots: roots, lastUsed: { _ in nil }) }

    /// Makes an app bundle with an Info.plist and a small executable file.
    @discardableResult
    public func makeApp(_ name: String, id: String?, version: String = "1.0", in folder: URL? = nil) throws -> InstalledApp {
        let bundle = (folder ?? applications).appending(path: "\(name).app")
        let contents = bundle.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
        try writeInfo(of: bundle, name: name, id: id, version: version)
        try Data(repeating: 7, count: 4096).write(to: contents.appending(path: "MacOS/\(name)"))
        guard let app = scanner.app(at: bundle) else { throw SandboxError(message: "the fake app could not be read") }
        return app
    }

    /// Writes (or rewrites) the Info.plist of a bundle.
    public func writeInfo(of bundle: URL, name: String, id: String?, version: String = "1.0") throws {
        var info: [String: Any] = ["CFBundleName": name, "CFBundleShortVersionString": version]
        if let id { info["CFBundleIdentifier"] = id }
        let contents = bundle.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
    }

    /// Makes a folder with one file in it, at a path below the Library.
    @discardableResult
    public func makeFolder(_ path: String) throws -> URL {
        let url = library.appending(path: path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data("data".utf8).write(to: url.appending(path: "file.bin"))
        return url
    }

    /// Makes a file at a path below the Library.
    @discardableResult
    public func makeFile(_ path: String, contents: Data = Data("data".utf8)) throws -> URL {
        let url = library.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url)
        return url
    }

    /// The property list of a launch agent or daemon that starts `program`.
    public func service(program: String, key: String = "ProgramArguments", label: String = "service") throws -> Data {
        let value: Any = key == "Program" ? program : [program, "--run"]
        return try PropertyListSerialization.data(fromPropertyList: ["Label": label, key: value], format: .xml, options: 0)
    }

    /// A file that stands for a program that is still installed.
    public func makeProgram(_ name: String = "tool") throws -> URL {
        let url = root.appending(path: name)
        try Data("#!/bin/sh".utf8).write(to: url)
        return url
    }

    public func context(
        apps: [InstalledApp],
        running: RunningSnapshot = RunningSnapshot(),
        protectedURLs: [URL] = [],
        protectedBundleIDs: [String] = [],
        selfBundleID: String? = "io.github.sherinbloemendaal.winnow",
        selfURL: URL? = nil,
        unreadableApps: [UnreadableApp] = [],
        removed: [RemovedApp] = [],
        installedCopies: @escaping @Sendable (String) -> [URL]? = { _ in [] }
    ) -> SafetyContext {
        SafetyContext(
            apps: apps,
            unreadableApps: unreadableApps,
            running: running,
            protectedURLs: protectedURLs,
            protectedBundleIDs: protectedBundleIDs,
            selfBundleID: selfBundleID,
            selfURL: selfURL,
            removedApps: removed,
            installedCopies: installedCopies
        )
    }

    /// The history record of an app that was removed with Winnow: its bundle went to the
    /// trash and is not back at its place.
    public func appRecord(_ name: String, id: String?, date: Date = .now, attached: [AttachedName] = []) -> RemovalRecord {
        let bundle = TrashedItem(
            original: applications.appending(path: "\(name).app"),
            trashed: trashFolder.appending(path: "\(name).app"),
            kind: .app,
            size: 10,
            identity: FileIdentity(volume: 1, file: 2)
        )
        return RemovalRecord(date: date, name: name, bundleID: id, items: [bundle], attached: attached)
    }

    /// Whether something is at the path itself; a link at its end is not followed.
    public func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))) != nil
    }

    /// The paths of items, relative to the Library, for short comparisons.
    public func names(_ items: [RelatedItem]) -> Set<String> {
        Set(items.filter { $0.kind != .app }.map { String($0.url.path.dropFirst(library.path.count + 1)) })
    }
}

extension SafetyPolicy {
    /// Why the removal refuses this item, or nil when it would let it go. Asked of the real
    /// removal, with a trash that takes nothing, so nothing moves.
    public func violation(_ item: RelatedItem, of app: InstalledApp?) -> SafetyViolation? {
        let launchd = FakeLaunchd()
        let engine = RemovalEngine(
            roots: roots, trash: RefusingTrash(), privileged: FakePrivilegedTrash(folder: roots.home, trash: .refuses(.failed("refused"))),
            services: launchd, running: launchd.running, programOfPID: launchd.programOfPID
        )
        let outcome = engine.remove([item], of: app, name: app?.name, bundleID: app?.bundleID, context: context)
        guard case .refused(let violation) = outcome.failures.first?.reason else { return nil }
        return violation
    }
}

public struct SandboxError: Error {
    public var message: String

    public init(message: String) {
        self.message = message
    }
}

/// A trash for tests: moves an item into a folder of the sandbox, as the real Trash moves it
/// into the user's. The real Trash is never used by the tests.
public struct FolderTrash: Trashing {
    public let folder: URL
    /// Gives the item another name in the trash, as macOS does when the name is taken there.
    public var renames = false

    public init(folder: URL, renames: Bool = false) {
        self.folder = folder
        self.renames = renames
    }

    public func trash(_ url: URL) throws -> URL {
        let slot = folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: slot, withIntermediateDirectories: true)
        var name = url.lastPathComponent
        if renames {
            let stem = url.deletingPathExtension().lastPathComponent + " 14.02.11"
            name = url.pathExtension.isEmpty ? stem : stem + "." + url.pathExtension
        }
        let destination = slot.appending(path: name)
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }
}

/// A trash that refuses everything, as the real one does without permission.
public struct RefusingTrash: Trashing {
    public init() {}

    public func trash(_ url: URL) throws -> URL {
        throw CocoaError(.fileWriteNoPermission)
    }
}

/// A trash that takes a number of items and then refuses the rest.
public final class LimitedTrash: Trashing, @unchecked Sendable {
    private let inner: FolderTrash
    private let lock = NSLock()
    private var left: Int

    public init(folder: URL, limit: Int) {
        inner = FolderTrash(folder: folder)
        left = limit
    }

    public func trash(_ url: URL) throws -> URL {
        let allowed = lock.withLock { () -> Bool in
            guard left > 0 else { return false }
            left -= 1
            return true
        }
        guard allowed else { throw CocoaError(.fileWriteNoPermission) }
        return try inner.trash(url)
    }
}

/// A trash that refuses an app's bundle with the given error, as macOS does to an app without
/// App Management, and moves everything else into a folder of the sandbox. This user may move
/// every item (`Trashing.canMove`), so the bundle never goes to an administrator.
public struct BundleRefusingTrash: Trashing {
    public let inner: FolderTrash
    public let error: NSError

    public init(folder: URL, error: NSError) {
        inner = FolderTrash(folder: folder)
        self.error = error
    }

    public func canMove(_ url: URL) -> Bool { true }

    public func trash(_ url: URL) throws -> URL {
        if url.pathExtension == "app" { throw error }
        return try inner.trash(url)
    }
}
