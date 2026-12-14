import Foundation
import Testing
@testable import WinnowKit
import WinnowTestSupport

/// An app that belongs to the system, as one a package installed: this user may not move its
/// bundle, so an administrator does, through Finder (here a fake). Its Library items are this
/// user's and go to the Trash as always.
@Suite("Moving an app that belongs to the system with an administrator's password")
struct PrivilegedTrashTests {
    /// The real path of an item, as Finder gets it.
    private func realURL(_ url: URL) throws -> URL {
        URL(filePath: try #require(Paths.real(url)))
    }

    /// A trash on the fake Mac that this user may not move bundles with, logging each move.
    private func systemTrash(_ box: Sandbox, log: EventLog = EventLog()) -> ImmovableTrash {
        ImmovableTrash(inner: LoggingTrash(inner: box.trash, log: log))
    }

    @Test("a bundle this user may not move is no longer refused: it goes through the administrator, after its services stopped")
    func systemBundleIsMoved() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let launchd = box.launchd(running: service)
        let context = box.context(apps: [app], running: launchd.snapshot())
        let privileged = box.privilegedTrash
        let identity = try #require(FileIdentity(of: app.url))
        let real = try realURL(app.url)

        let outcome = box.engine(launchd: launchd, trash: systemTrash(box), privileged: privileged)
            .remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(outcome.failures.isEmpty)
        // Finder gets the real path, not the path as written.
        #expect(privileged.trashed == [real])
        #expect(app.url != real)
        #expect(launchd.stopped == ["com.figma.Desktop.agent"])
        let record = try #require(outcome.record)
        #expect(record.stoppedServices == ["com.figma.Desktop.agent"])
        #expect(record.movedWithAdministrator)
        let bundle = try #require(record.items.first)
        #expect(bundle.kind == .app)
        #expect(bundle.byAdministrator)
        #expect(bundle.identity == identity)
        #expect(SafetyPolicy(roots: box.roots, context: context).isInUserTrash(bundle.trashed))
        for item in service.items { #expect(!box.exists(item.url)) }
    }

    @Test("an app without background services that this user may not move goes through the administrator too")
    func systemBundleWithoutServices() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Teams", id: "com.microsoft.teams2")
        let privileged = box.privilegedTrash
        let item = RelatedItem(url: app.url, kind: .app, size: 10)
        let real = try realURL(app.url)

        let outcome = box.engine(trash: systemTrash(box), privileged: privileged)
            .remove([item], of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app]))

        #expect(outcome.failures.isEmpty)
        #expect(privileged.trashed == [real])
        #expect(outcome.record?.items.map(\.byAdministrator) == [true])
        #expect(!box.exists(app.url))
    }

    @Test("Library items never go through the administrator, with the bundle or without it")
    func libraryItemsUseTheNormalTrash() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let log = EventLog()
        let privileged = FakePrivilegedTrash(folder: box.trashFolder, log: log)
        let libraryItems = service.items.filter { $0.kind != .app }

        // Only the Library items: the administrator is not asked at all.
        let alone = box.engine(trash: systemTrash(box, log: log), privileged: privileged)
            .remove(libraryItems, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app]))
        #expect(alone.failures.isEmpty)
        #expect(privileged.trashed.isEmpty)
        #expect(alone.record?.items.contains { $0.byAdministrator } == false)
        #expect(log.events == ["trash com.figma.Desktop", "trash com.figma.Desktop.plist"])

        // With the bundle: only the bundle goes through it.
        let other = try Sandbox()
        let second = try other.serviceApp()
        let secondLog = EventLog()
        let secondReal = try realURL(second.app.url)
        let secondPrivileged = FakePrivilegedTrash(folder: other.trashFolder, log: secondLog)
        let outcome = other.engine(trash: systemTrash(other, log: secondLog), privileged: secondPrivileged)
            .remove(second.items, of: second.app, name: second.app.name, bundleID: second.app.bundleID, context: other.context(apps: [second.app]))
        #expect(outcome.failures.isEmpty)
        #expect(secondPrivileged.trashed == [secondReal])
        #expect(outcome.record?.items.filter(\.byAdministrator).map(\.kind) == [.app])
    }

    @Test("the order: the stop plan, the stops, the move by the administrator, then the Library items")
    func order() throws {
        let box = try Sandbox()
        let service = try box.serviceApp(labels: ["com.figma.Desktop.agent", "com.figma.Desktop.respawn"])
        let app = service.app
        let log = EventLog()
        let launchd = box.launchd(running: service, log: log)
        let context = box.context(apps: [app], running: launchd.snapshot())
        let privileged = FakePrivilegedTrash(folder: box.trashFolder, log: log)

        let outcome = box.engine(launchd: launchd, trash: systemTrash(box, log: log), privileged: privileged)
            .remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(outcome.failures.isEmpty)
        #expect(log.events == [
            "plan com.figma.Desktop.agent",
            "plan com.figma.Desktop.respawn",
            "stop com.figma.Desktop.agent",
            "stop com.figma.Desktop.respawn",
            "administrator trash Figma.app",
            "trash com.figma.Desktop",
            "trash com.figma.Desktop.plist",
        ])
    }

    @Test("the stop plan comes before any stop or move: when it refuses, neither launchd nor the administrator is asked to act")
    func checksFirst() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let log = EventLog()
        // Programs from inside the bundle that no job starts: refused before anything stops,
        // and the administrator is never asked.
        let launchd = box.launchd(running: service, log: log)
        let helper = app.url.appending(path: "Contents/MacOS/Figma Helper")
        try Data("#!/bin/sh".utf8).write(to: helper)
        launchd.keepRunning(helper)
        let privileged = FakePrivilegedTrash(folder: box.trashFolder, log: log)

        let outcome = box.engine(launchd: launchd, trash: systemTrash(box, log: log), privileged: privileged)
            .remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app], running: launchd.snapshot()))

        #expect(outcome.record == nil)
        #expect(outcome.failures.map(\.reason) == Array(repeating: .refused(.appIsProtected(.unstoppablePrograms(["Contents/MacOS/Figma Helper"]))), count: 3))
        #expect(log.events == ["plan com.figma.Desktop.agent"])
        #expect(privileged.trashed.isEmpty)
        for item in service.items { #expect(box.exists(item.url)) }
    }

    @Test(
        "a cancelled prompt or a denied permission after the stop: the stopped labels are reported and nothing else moves",
        arguments: [PrivilegedMoveError.cancelled, .notPermitted]
    )
    func refusedAfterStop(_ refusal: PrivilegedMoveError) throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let log = EventLog()
        let launchd = box.launchd(running: service, log: log)
        let context = box.context(apps: [app], running: launchd.snapshot())
        let privileged = FakePrivilegedTrash(folder: box.trashFolder, log: log, trash: .refuses(refusal))

        let outcome = box.engine(launchd: launchd, trash: systemTrash(box, log: log), privileged: privileged)
            .remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(launchd.stopped == ["com.figma.Desktop.agent"])
        #expect(outcome.stoppedServices == ["com.figma.Desktop.agent"])
        #expect(outcome.record == nil)
        #expect(outcome.failures.map(\.reason) == [.administratorMove(refusal), .skipped, .skipped])
        #expect(!log.events.contains { $0.hasPrefix("trash ") })
        for item in service.items { #expect(box.exists(item.url)) }
    }

    @Test("a place outside this user's Trash reported for the bundle is an error, and nothing else moves")
    func reportedOutsideTrash() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let launchd = box.launchd(running: service)
        let context = box.context(apps: [app], running: launchd.snapshot())
        let elsewhere = box.root.appending(path: "Elsewhere/Figma.app")
        let privileged = FakePrivilegedTrash(folder: box.trashFolder, trash: .movesTo(elsewhere))

        let outcome = box.engine(launchd: launchd, trash: systemTrash(box), privileged: privileged)
            .remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(outcome.record == nil)
        #expect(outcome.stoppedServices == ["com.figma.Desktop.agent"])
        #expect(outcome.failures.map(\.reason) == [.administratorMove(.unexpectedLocation(elsewhere)), .skipped, .skipped])
        for item in service.items where item.kind != .app { #expect(box.exists(item.url)) }

        // A folder named like a Trash somewhere else does not count either.
        let other = try Sandbox()
        let teams = try other.makeApp("Teams", id: "com.microsoft.teams2")
        let fakeTrash = other.root.appending(path: "Volumes/Data/.Trash/Teams.app")
        let cache = try other.makeFolder("Caches/com.microsoft.teams2")
        let items = [RelatedItem(url: teams.url, kind: .app, size: 10), RelatedItem(url: cache, kind: .caches, size: 4)]
        let second = other.engine(trash: systemTrash(other), privileged: FakePrivilegedTrash(folder: other.trashFolder, trash: .movesTo(fakeTrash)))
            .remove(items, of: teams, name: teams.name, bundleID: teams.bundleID, context: other.context(apps: [teams]))
        #expect(second.record == nil)
        #expect(second.failures.map(\.reason) == [.administratorMove(.unexpectedLocation(fakeTrash)), .skipped])
        #expect(other.exists(cache))
    }

    @Test("a bundle this user may move never goes through the administrator, also not when put back")
    func movableBundleNeverUsesIt() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let launchd = box.launchd(running: service)
        let privileged = box.privilegedTrash
        let engine = box.engine(launchd: launchd, privileged: privileged)

        let outcome = engine.remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app], running: launchd.snapshot()))
        let record = try #require(outcome.record)
        #expect(outcome.failures.isEmpty)
        #expect(!record.movedWithAdministrator)

        let back = engine.putBack(record)
        #expect(back.failures.isEmpty)
        #expect(box.exists(app.url))
        #expect(privileged.trashed.isEmpty)
        #expect(privileged.putBack.isEmpty)
    }

    /// Removes a system app with the administrator and returns the engine, the record and the
    /// fake that moved it.
    private func removedSystemApp(
        _ box: Sandbox,
        putBack: FakePrivilegedTrash.Answer = .moves
    ) throws -> (RemovalEngine, RemovalRecord, FakePrivilegedTrash, InstalledApp) {
        let app = try box.makeApp("Teams", id: "com.microsoft.teams2")
        let privileged = FakePrivilegedTrash(folder: box.trashFolder, putBack: putBack)
        let engine = box.engine(trash: systemTrash(box), privileged: privileged)
        let outcome = engine.remove([RelatedItem(url: app.url, kind: .app, size: 10)], of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app]))
        return (engine, try #require(outcome.record), privileged, app)
    }

    @Test("put back of an item the administrator moved goes through the administrator to its own place")
    func putBackUsesAdministrator() throws {
        let box = try Sandbox()
        let (engine, record, privileged, app) = try removedSystemApp(box)
        let trashed = try #require(record.items.first?.trashed)

        let back = engine.putBack(record)

        #expect(back.failures.isEmpty)
        #expect(back.remaining == nil)
        #expect(privileged.putBack == [trashed])
        #expect(box.exists(app.url))
        #expect(!box.exists(trashed))
    }

    @Test("put back by the administrator keeps every refusal, and asks nothing then")
    func putBackRefusals() throws {
        // The original place is taken.
        let taken = try Sandbox()
        let (takenEngine, takenRecord, takenFake, takenApp) = try removedSystemApp(taken)
        try FileManager.default.createDirectory(at: takenApp.url, withIntermediateDirectories: true)
        #expect(takenEngine.putBack(takenRecord).failures.map(\.reason) == [.originalPlaceTaken])
        #expect(takenFake.putBack.isEmpty)

        // Another item lies in its place in the Trash now.
        let changed = try Sandbox()
        let (changedEngine, changedRecord, changedFake, _) = try removedSystemApp(changed)
        let trashed = try #require(changedRecord.items.first?.trashed)
        try FileManager.default.moveItem(at: trashed, to: changed.root.appending(path: "Moved.app"))
        try FileManager.default.createDirectory(at: trashed, withIntermediateDirectories: true)
        #expect(changedEngine.putBack(changedRecord).failures.map(\.reason) == [.notTheSameItem])
        #expect(changedFake.putBack.isEmpty)

        // The recorded place is not in a Trash folder.
        let outside = try Sandbox()
        let (outsideEngine, outsideRecord, outsideFake, _) = try removedSystemApp(outside)
        var moved = outsideRecord
        let elsewhere = outside.root.appending(path: "Elsewhere/Teams.app")
        try FileManager.default.createDirectory(at: elsewhere.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: try #require(outsideRecord.items.first?.trashed), to: elsewhere)
        moved.items[0].trashed = elsewhere
        #expect(outsideEngine.putBack(moved).failures.map(\.reason) == [.notInTrash])
        #expect(outsideFake.putBack.isEmpty)

        // Another name in the Trash: Finder would put it back under that name.
        let renamed = try Sandbox()
        let (renamedEngine, renamedRecord, renamedFake, _) = try removedSystemApp(renamed)
        var other = renamedRecord
        let renamedPlace = try #require(renamedRecord.items.first?.trashed).deletingLastPathComponent().appending(path: "Teams 14.02.11.app")
        try FileManager.default.moveItem(at: try #require(renamedRecord.items.first?.trashed), to: renamedPlace)
        other.items[0].trashed = renamedPlace
        let renamedOutcome = renamedEngine.putBack(other)
        #expect(renamedOutcome.failures.map(\.reason) == [.renamedInTrash])
        #expect(renamedOutcome.remaining?.items.count == 1)
        #expect(renamedFake.putBack.isEmpty)
    }

    @Test("put back that macOS refuses or sends elsewhere is reported, and an item still in the Trash stays in the record")
    func putBackAnswers() throws {
        let cancelled = try Sandbox()
        let (engine, record, _, app) = try removedSystemApp(cancelled, putBack: .refuses(.cancelled))
        let outcome = engine.putBack(record)
        #expect(outcome.failures.map(\.reason) == [.administratorMove(.cancelled)])
        #expect(outcome.remaining?.items == record.items)
        #expect(!cancelled.exists(app.url))

        // Somewhere else than its own place: the record keeps where it went.
        let wrong = try Sandbox()
        let place = wrong.root.appending(path: "Elsewhere/Teams.app")
        let (wrongEngine, wrongRecord, _, _) = try removedSystemApp(wrong, putBack: .movesTo(place))
        let wrongOutcome = wrongEngine.putBack(wrongRecord)
        #expect(wrongOutcome.failures.map(\.reason) == [.administratorMove(.unexpectedLocation(place))])
        #expect(wrongOutcome.restored.isEmpty)
        let kept = try #require(wrongOutcome.remaining?.items.first)
        #expect(kept.trashed == place)
        #expect(kept.identity == wrongRecord.items.first?.identity)
        #expect(wrongOutcome.remaining?.items.count == 1)
    }

    @Test("put back that macOS carried out although it answered with an error counts as put back")
    func putBackLateReply() throws {
        let box = try Sandbox()
        let (engine, record, privileged, app) = try removedSystemApp(box, putBack: .movesThenFails(nil, .failed("no reply in time")))
        let outcome = engine.putBack(record)
        #expect(outcome.failures.isEmpty)
        #expect(outcome.restored.count == 1)
        #expect(outcome.remaining == nil)
        #expect(box.exists(app.url))
        #expect(privileged.putBack.count == 1)

        // Gone from the Trash, but not at its own place either: said so, not kept.
        let lost = try Sandbox()
        let (lostEngine, lostRecord, _, _) = try removedSystemApp(lost, putBack: .movesThenFails(lost.root.appending(path: "Elsewhere/Teams.app"), .failed("no reply in time")))
        let lostOutcome = lostEngine.putBack(lostRecord)
        #expect(lostOutcome.failures.map(\.reason) == [.administratorMove(.movedButNotFound)])
        #expect(lostOutcome.remaining == nil)
    }

    @Test(
        "a bundle that macOS moved although the answer was an error is found in the Trash by its identity, and the removal goes on",
        arguments: [PrivilegedMoveError.failed("Finder did not say where it moved the item."), .failed("Finder did not answer in time.")]
    )
    func movedThenFailed(_ error: PrivilegedMoveError) throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let launchd = box.launchd(running: service)
        let identity = try #require(FileIdentity(of: app.url))
        let privileged = FakePrivilegedTrash(folder: box.trashFolder, trash: .movesThenFails(nil, error))

        let outcome = box.engine(launchd: launchd, trash: systemTrash(box), privileged: privileged)
            .remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app], running: launchd.snapshot()))

        #expect(outcome.failures.isEmpty)
        let record = try #require(outcome.record)
        #expect(record.items.count == 3)
        let bundle = try #require(record.items.first)
        #expect(bundle.byAdministrator)
        #expect(Paths.real(bundle.trashed) == Paths.real(box.trashFolder.appending(path: "Figma.app")))
        #expect(bundle.identity == identity)
        #expect(record.stoppedServices == ["com.figma.Desktop.agent"])
        for item in service.items { #expect(!box.exists(item.url)) }
    }

    @Test("a bundle that is gone but not in the Trash records nothing for it, and nothing else moves")
    func movedButNotFound() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let launchd = box.launchd(running: service)
        let privileged = FakePrivilegedTrash(folder: box.trashFolder, trash: .movesThenFails(box.root.appending(path: "Elsewhere/Figma.app"), .failed("Finder did not answer in time.")))

        let outcome = box.engine(launchd: launchd, trash: systemTrash(box), privileged: privileged)
            .remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app], running: launchd.snapshot()))

        #expect(outcome.record == nil)
        #expect(outcome.stoppedServices == ["com.figma.Desktop.agent"])
        #expect(outcome.failures.map(\.reason) == [.administratorMove(.movedButNotFound), .skipped, .skipped])
        for item in service.items where item.kind != .app { #expect(box.exists(item.url)) }
    }

    @Test("a reported place in the Trash that holds another item does not count: the bundle is found by its identity")
    func identityMismatch() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Teams", id: "com.microsoft.teams2")
        let cache = try box.makeFolder("Caches/com.microsoft.teams2")
        let decoy = box.trashFolder.appending(path: "Other.app")
        try FileManager.default.createDirectory(at: decoy, withIntermediateDirectories: true)
        let items = [RelatedItem(url: app.url, kind: .app, size: 10), RelatedItem(url: cache, kind: .caches, size: 4)]
        let privileged = FakePrivilegedTrash(folder: box.trashFolder, trash: .movesReporting(decoy))

        let outcome = box.engine(trash: systemTrash(box), privileged: privileged)
            .remove(items, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app]))

        #expect(outcome.failures.isEmpty)
        #expect(outcome.record.flatMap { Paths.real($0.items[0].trashed) } == Paths.real(box.trashFolder.appending(path: "Teams.app")))
        #expect(outcome.record?.items.first?.trashed != decoy)
        #expect(!box.exists(cache))
    }

    @Test("the boot volume's Trash of this user counts as a Trash folder, a .Trashes of another user does not")
    func bootVolumeTrash() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Teams", id: "com.microsoft.teams2")
        let bootTrash = box.root.appending(path: ".Trashes/\(getuid())/Teams.app")
        let policy = SafetyPolicy(roots: box.roots, context: box.context(apps: [app]))
        #expect(policy.isInUserTrash(bootTrash))
        #expect(!policy.isInUserTrash(box.root.appending(path: ".Trashes/\(getuid() + 1)/Teams.app")))

        let outcome = box.engine(trash: systemTrash(box), privileged: FakePrivilegedTrash(folder: box.trashFolder, trash: .movesTo(bootTrash)))
            .remove([RelatedItem(url: app.url, kind: .app, size: 10)], of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app]))
        #expect(outcome.failures.isEmpty)
        #expect(outcome.record?.items.first?.trashed == bootTrash)
    }

    enum Guarded: String, CaseIterable {
        case appleProtected, running, userProtected, systemCopy, systemFolder
    }

    @Test("a protected, open, user-protected or system app is refused before the administrator is ever asked", arguments: Guarded.allCases)
    func refusedBeforeAdministrator(_ guarded: Guarded) throws {
        let box = try Sandbox()
        let launchd = FakeLaunchd()
        let app: InstalledApp
        let context: SafetyContext
        let expected: Protection
        switch guarded {
        case .appleProtected:
            app = try box.makeApp("Safari", id: "com.apple.Safari")
            context = box.context(apps: [app])
            expected = .appleProtected
        case .running:
            app = try box.makeApp("Teams", id: "com.microsoft.teams2")
            launchd.open(app.url)
            context = box.context(apps: [app], running: launchd.snapshot())
            expected = .running
        case .userProtected:
            app = try box.makeApp("Teams", id: "com.microsoft.teams2")
            context = box.context(apps: [app], protectedURLs: [app.url])
            expected = .userProtected
        case .systemCopy:
            app = try box.makeApp("Teams", id: "com.microsoft.teams2")
            let copy = box.system.appending(path: "Applications/Teams.app")
            context = box.context(apps: [app], installedCopies: { _ in [copy] })
            expected = .systemLocation
        case .systemFolder:
            app = try box.makeApp("Teams", id: "com.microsoft.teams2", in: box.system)
            context = box.context(apps: [app])
            expected = .systemLocation
        }
        let privileged = box.privilegedTrash

        let outcome = box.engine(launchd: launchd, trash: ImmovableTrash(), privileged: privileged)
            .remove([RelatedItem(url: app.url, kind: .app, size: 10)], of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(outcome.record == nil)
        #expect(outcome.failures.map(\.reason) == [.refused(.appIsProtected(expected))])
        #expect(privileged.trashed.isEmpty)
        #expect(box.exists(app.url))
    }

    @Test("an item that went to the Trash by an administrator keeps that in the history, and older items still load")
    func recordKeepsAdministrator() throws {
        let box = try Sandbox()
        let (_, record, _, _) = try removedSystemApp(box)
        let store = HistoryStore(file: box.root.appending(path: "history.json"))
        try store.save([record])
        let loaded = try #require(try store.load().records.first)
        #expect(loaded.movedWithAdministrator)
        #expect(loaded.items == record.items)

        let old = Data(#"{"original":"file:///Applications/Old.app","trashed":"file:///Users/me/.Trash/Old.app","kind":"app","size":3}"#.utf8)
        let item = try JSONDecoder().decode(TrashedItem.self, from: old)
        #expect(!item.byAdministrator)
        #expect(item.identity == nil)
    }
}
