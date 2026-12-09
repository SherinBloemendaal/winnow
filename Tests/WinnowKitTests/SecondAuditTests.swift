import Foundation
import Testing
@testable import WinnowKit
import WinnowTestSupport

@Suite("Other copies and running programs")
struct CopyAndProcessTests {
    @Test("whether the Library files may go is decided once, before the bundle moves")
    func decidedBeforeTheBundleMoves() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        try box.makeFolder("Caches/com.figma.Desktop")
        try box.makeFile("Preferences/com.figma.Desktop.plist")
        // Answers like Launch Services: it follows the bundle to wherever it is now.
        let whereabouts = Recorder()
        let context = box.context(apps: [app], installedCopies: { _ in
            [URL(filePath: whereabouts.values.last ?? app.url.path)]
        })
        let items = RelatedItemFinder(roots: box.roots).items(for: app, context: context)
        #expect(items.count == 3)
        // A trash that is no Trash folder: asked again after the move, the bundle there
        // would be another copy of the app and the Library files would be refused.
        let bin = FolderTrash(folder: box.root.appending(path: "Bin"))
        let engine = box.engine(trash: ReportingTrash(inner: bin, report: whereabouts))

        let outcome = engine.remove(items, of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(outcome.failures.isEmpty)
        #expect(outcome.record?.items.count == 3)
        #expect(!box.exists(box.library.appending(path: "Caches/com.figma.Desktop")))
        // Asked now, the moved bundle does count.
        let moved = try #require(outcome.record?.items.first { $0.kind == .app }?.trashed)
        #expect(SafetyPolicy(roots: box.roots, context: context).presentCopies(of: "com.figma.Desktop")?.map(\.path) == [moved.path])
    }

    @Test("a copy counts as present unless it is certainly gone or in this user's Trash")
    func presentCopies() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        func offer(_ copy: URL) -> SafetyPolicy.LibraryOffer {
            SafetyPolicy(roots: box.roots, context: box.context(apps: [app], installedCopies: { _ in [app.url, copy] })).libraryOffer(for: app)
        }

        // Gone, or thrown away by this user: no copy.
        #expect(offer(box.root.appending(path: "Nowhere/Figma.app")) == .offered)
        #expect(offer(box.root.appending(path: "Figma.app/Contents/Nested.app")) == .offered)
        let thrownAway = try box.makeApp("Figma", id: "com.figma.Desktop", in: box.trashFolder).url
        #expect(offer(thrownAway) == .offered)
        let onVolume = try box.makeApp("Figma", id: "com.figma.Desktop", in: box.volumes.appending(path: "Disk/.Trashes/\(getuid())")).url
        #expect(offer(onVolume) == .offered)
        #expect(offer(box.volumes.appending(path: "Disk/Figma.app")) == .offered)

        // A folder that is only named like a Trash.
        let lookalike = try box.makeApp("Figma", id: "com.figma.Desktop", in: box.home.appending(path: "Documents/.Trash")).url
        #expect(offer(lookalike) == .otherCopies([lookalike]))
        // Another user's Trash on a volume.
        let theirs = try box.makeApp("Figma", id: "com.figma.Desktop", in: box.volumes.appending(path: "Disk/.Trashes/\(getuid() + 1)")).url
        #expect(offer(theirs) == .otherCopies([theirs]))
        // On a volume that is not mounted right now.
        let away = box.volumes.appending(path: "Backup/Figma.app")
        #expect(offer(away) == .otherCopies([away]))
        // In a folder this user may not look into.
        let closed = box.root.appending(path: "Closed")
        let hidden = try box.makeApp("Figma", id: "com.figma.Desktop", in: closed).url
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path) }
        #expect(offer(hidden) == .otherCopies([hidden]))
    }

    @Test("a lookup that cannot answer keeps the app and its Library files")
    func unknownLookup() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        try box.makeFolder("Caches/com.figma.Desktop")
        let shipIt = try box.makeFolder("Caches/com.figma.Desktop.ShipIt")
        let silent = box.context(apps: [app], installedCopies: { _ in nil })

        #expect(SafetyPolicy(roots: box.roots, context: silent).libraryOffer(for: app) == .unknown)
        #expect(RelatedItemFinder(roots: box.roots).items(for: app, context: silent).map(\.kind) == [.app])
        // Whether macOS itself carries this app cannot be told either, so the app stays.
        #expect(SafetyPolicy(roots: box.roots, context: silent).protection(of: app) == .lookupFailed)
        let bundle = RelatedItem(url: app.url, kind: .app, size: 1)
        let outcome = box.engine.remove([bundle], of: app, name: app.name, bundleID: app.bundleID, context: silent)
        #expect(outcome.record == nil)
        #expect(outcome.failures.map(\.reason) == [.refused(.appIsProtected(.lookupFailed))])
        #expect(box.exists(app.url))

        // Answers for the app itself, but not for a longer identifier: the exact name is the
        // app's, the longer one stays.
        let partly = box.context(apps: [app], installedCopies: { $0 == "com.figma.Desktop" ? [] : nil })
        #expect(SafetyPolicy(roots: box.roots, context: partly).protection(of: app) == nil)
        let items = RelatedItemFinder(roots: box.roots).items(for: app, context: partly)
        #expect(box.names(items) == ["Caches/com.figma.Desktop"])
        #expect(SafetyPolicy(roots: box.roots, context: partly).violation(RelatedItem(url: shipIt, kind: .caches, size: 1), of: app) == .notOwnedByApp)
    }

    @Test("the process list is read through the injected readers")
    func processPaths() {
        let paths = ProcessPaths.all(
            pids: { [1, 2, 3, 4] },
            path: { ["/sbin/launchd", nil, "/Applications/Figma.app/Contents/Library/helper", "/sbin/launchd"][Int($0) - 1] }
        )
        #expect(paths == ["/sbin/launchd", "/Applications/Figma.app/Contents/Library/helper"])
        // The real readers see at least this test process. Reading the list changes nothing.
        #expect(ProcessPaths.systemPIDs().contains(getpid()))
        #expect(ProcessPaths.systemPath(getpid())?.isEmpty == false)
    }

    @Test("a program started from inside the bundle is a background service, whoever started it")
    func executableInsideBundle() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        let helper = app.url.appending(path: "Contents/Library/LaunchServices/com.figma.agent")
        try FileManager.default.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("tool".utf8).write(to: helper)
        let paths = ProcessPaths.all(pids: { [7] }, path: { _ in helper.path })
        let context = box.context(apps: [app], running: RunningSnapshot(executablePaths: paths))
        let policy = SafetyPolicy(roots: box.roots, context: context)

        #expect(policy.protection(of: app) == nil)
        #expect(policy.runState(of: app) == .backgroundOnly)
        // No job of the app starts it: refused before anything stops, and nothing moves.
        let launchd = FakeLaunchd()
        launchd.keepRunning(helper)
        let outcome = box.engine(launchd: launchd).remove([RelatedItem(url: app.url, kind: .app, size: 1)], of: app, name: app.name, bundleID: app.bundleID, context: context)
        #expect(outcome.record == nil)
        #expect(outcome.failures.map(\.reason) == [.refused(.appIsProtected(.unstoppablePrograms(["Contents/Library/LaunchServices/com.figma.agent"])))])
        #expect(launchd.stopped.isEmpty)
        #expect(box.exists(app.url))
        let elsewhere = box.context(apps: [app], running: RunningSnapshot(executablePaths: ["/usr/bin/true"]))
        #expect(SafetyPolicy(roots: box.roots, context: elsewhere).runState(of: app) == .notRunning)
    }
}

/// A trash that tells where each item went.
struct ReportingTrash: Trashing {
    let inner: FolderTrash
    let report: Recorder

    func trash(_ url: URL) throws -> URL {
        let destination = try inner.trash(url)
        if url.pathExtension == "app" { report.add(destination.path) }
        return destination
    }
}

@Suite("Put back only from a Trash and only to a place Winnow removes from")
struct PutBackPlaceTests {
    private func record(_ box: Sandbox, original: URL, trashed: URL, kind: ItemKind = .caches) -> RemovalRecord {
        RemovalRecord(date: .now, name: "Acme", bundleID: "com.acme.app", items: [
            TrashedItem(original: original, trashed: trashed, kind: kind, size: 1, identity: FileIdentity(of: trashed)),
        ])
    }

    private func file(_ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("contents".utf8).write(to: url)
        return url
    }

    @Test("a folder that is only named like a Trash is no Trash", arguments: [
        "Documents/.Trash/thing",
        "Library/.Trash/thing",
        ".Trashes/501/thing",
    ])
    func lookalike(path: String) throws {
        let box = try Sandbox()
        let victim = try file(box.home.appending(path: path))
        let target = box.library.appending(path: "Caches/com.acme.app")

        let outcome = box.engine.putBack(record(box, original: target, trashed: victim))

        #expect(outcome.failures.map(\.reason) == [.notInTrash])
        #expect(box.exists(victim))
        #expect(!box.exists(target))
    }

    @Test("the user's Trash and the user's Trash on another volume are accepted, another user's is not")
    func trashFolders() throws {
        let box = try Sandbox()
        let mine = try file(box.trashFolder.appending(path: "one"))
        let onVolume = try file(box.volumes.appending(path: "Disk/.Trashes/\(getuid())/two"))
        let someoneElses = try file(box.volumes.appending(path: "Disk/.Trashes/\(getuid() + 1)/three"))
        let nested = try file(box.volumes.appending(path: "Disk/Folder/.Trashes/\(getuid())/four"))

        let policy = SafetyPolicy(roots: box.roots, context: box.context(apps: []))
        #expect(policy.isInUserTrash(mine))
        #expect(policy.isInUserTrash(onVolume))
        #expect(!policy.isInUserTrash(someoneElses))
        #expect(!policy.isInUserTrash(nested))
        let target = box.library.appending(path: "Caches/com.acme.app")
        #expect(box.engine.putBack(record(box, original: target, trashed: onVolume)).restored.count == 1)
        #expect(box.exists(target))
    }

    @Test("an item only goes back to a place Winnow removes from", arguments: [
        ("Documents/thesis.txt", ItemKind.caches),
        ("Library/Caches", .caches),
        ("Library/Caches/com.acme.app/inner", .caches),
        ("Library/Caches/../Fonts/com.acme.app", .caches),
        ("Library/Fonts/com.acme.app", .applicationSupport),
        ("Library/Caches/com.acme.app", .logs),
        ("Library/LaunchAgents/evil.plist", .caches),
        ("Documents/Thing.txt", .app),
        ("Other.app/Contents/Helper.app", .app),
    ])
    func originalPlace(path: String, kind: ItemKind) throws {
        let box = try Sandbox()
        let trashed = try file(box.trashFolder.appending(path: "item"))
        let original = box.home.appending(path: path)

        let outcome = box.engine.putBack(record(box, original: original, trashed: trashed, kind: kind))

        #expect(outcome.failures.map(\.reason) == [.originalPlaceNotAllowed])
        #expect(outcome.restored.isEmpty)
        #expect(box.exists(trashed))
        #expect(outcome.remaining?.items.count == 1)
    }

    @Test("an app does not go back into a system folder")
    func systemFolder() throws {
        let box = try Sandbox()
        let trashed = try file(box.trashFolder.appending(path: "Chess.app"))
        let outcome = box.engine.putBack(record(box, original: box.system.appending(path: "Applications/Chess.app"), trashed: trashed, kind: .app))
        #expect(outcome.failures.map(\.reason) == [.originalPlaceNotAllowed])
    }
}
