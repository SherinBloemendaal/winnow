import Foundation
import Testing
@testable import WinnowKit
import WinnowTestSupport

/// The guards of the removal itself, each through the engine as the app uses it.
@Suite("Guards at the moment of removal")
struct RemovalGuardTests {
    private func figma(_ box: Sandbox) throws -> (app: InstalledApp, items: [RelatedItem]) {
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        try box.makeFolder("Caches/com.figma.Desktop")
        try box.makeFile("Preferences/com.figma.Desktop.plist")
        try box.makeFolder("Logs/com.figma.Desktop")
        return (app, RelatedItemFinder(roots: box.roots).items(for: app, context: box.context(apps: [app])))
    }

    private func reasons(_ outcome: RemovalOutcome) -> [RemovalFailure.Reason] {
        outcome.failures.map(\.reason)
    }

    @Test("a second copy that appeared after the parts were listed keeps the Library files")
    func sharedIdentifierAtRemoval() throws {
        let box = try Sandbox()
        let (app, items) = try figma(box)
        #expect(items.count == 4)
        let copy = try box.makeApp("Figma Copy", id: "com.figma.Desktop", in: box.userApplications)

        let outcome = box.engine.remove(items, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app, copy]))

        // The bundle goes, the shared files stay.
        #expect(outcome.record?.items.map(\.kind) == [.app])
        #expect(reasons(outcome) == Array(repeating: .refused(.notOwnedByApp), count: 3))
        #expect(box.exists(box.library.appending(path: "Caches/com.figma.Desktop")))
    }

    @Test("an identifier that is not usable never matches a name", arguments: ["figma", "", "com..figma", "com.figma/x", "com.fig ma"])
    func unusableIdentifier(id: String) {
        for rule in MatchRules.all {
            #expect(MatchRules.match(name: id, bundleID: id, rule: rule) == nil)
            #expect(MatchRules.match(name: id + ".plist", bundleID: id, rule: rule) == nil)
        }
        #expect(!BundleID.isValid(id))
    }

    @Test("an item of the kind app without an app is refused")
    func appItemWithoutApp() throws {
        let box = try Sandbox()
        let (app, _) = try figma(box)
        let item = RelatedItem(url: app.url, kind: .app, size: 1)

        #expect(SafetyPolicy(roots: box.roots, context: box.context(apps: [])).violation(item, of: nil) == .outsideAllowedLocations)
        let outcome = box.engine.remove([item], of: nil, name: nil, bundleID: nil, context: box.context(apps: []))
        #expect(outcome.record == nil)
        #expect(reasons(outcome) == [.refused(.outsideAllowedLocations)])
        #expect(box.exists(app.url))
    }

    @Test("an app the user protected loses nothing through the engine")
    func userProtected() throws {
        let box = try Sandbox()
        let (app, items) = try figma(box)
        let context = box.context(apps: [app], protectedURLs: [app.url])

        let outcome = box.engine.remove(items, of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(outcome.record == nil)
        #expect(reasons(outcome) == Array(repeating: .refused(.appIsProtected(.userProtected)), count: 4))
        for item in items { #expect(box.exists(item.url)) }
    }

    @Test("an app that is part of macOS loses nothing through the engine")
    func appleProtected() throws {
        let box = try Sandbox()
        let safari = try box.makeApp("Safari", id: "com.apple.Safari")
        let cache = try box.makeFolder("Caches/com.apple.Safari")
        let items = [RelatedItem(url: safari.url, kind: .app, size: 1), RelatedItem(url: cache, kind: .caches, size: 1)]

        let outcome = box.engine.remove(items, of: safari, name: "Safari", bundleID: safari.bundleID, context: box.context(apps: [safari]))

        #expect(outcome.record == nil)
        #expect(reasons(outcome) == Array(repeating: .refused(.appIsProtected(.appleProtected)), count: 2))
        #expect(box.exists(safari.url))
        #expect(box.exists(cache))
    }

    @Test("the bundle is read from disk again before anything moves")
    func bundleChangedSinceListed() throws {
        let box = try Sandbox()
        let (app, items) = try figma(box)
        // The bundle at this path is now something else than what was listed.
        try box.writeInfo(of: app.url, name: "Safari", id: "com.apple.Safari")

        let outcome = box.engine.remove(items, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app]))

        #expect(outcome.record == nil)
        #expect(reasons(outcome) == Array(repeating: .refused(.appIsProtected(.appleProtected)), count: 4))
        for item in items { #expect(box.exists(item.url)) }
    }

    @Test("a bundle that lost its Info.plist is no app any more and nothing moves")
    func bundleNoLongerAnApp() throws {
        let box = try Sandbox()
        let (app, items) = try figma(box)
        _ = try box.trash.trash(app.url.appending(path: "Contents/Info.plist"))

        let outcome = box.engine.remove(items, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app]))
        #expect(outcome.record == nil)
        #expect(reasons(outcome) == Array(repeating: .refused(.appIsProtected(.notAnApp)), count: 4))
    }

    @Test("when the bundle is refused, the Library items are skipped")
    func bundleRefusedSkipsLibrary() throws {
        let box = try Sandbox()
        let (app, items) = try figma(box)
        let other = try box.makeApp("Other", id: "com.other.app")
        // A bundle item that is not this app's bundle, followed by the app's real files.
        let wrong = RelatedItem(url: other.url, kind: .app, size: 1)
        let library = items.filter { $0.kind != .app }

        let outcome = box.engine.remove(library + [wrong], of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app, other]))

        #expect(outcome.record == nil)
        #expect(reasons(outcome) == [.refused(.outsideAllowedLocations), .skipped, .skipped, .skipped])
        #expect(box.exists(other.url))
        for item in library { #expect(box.exists(item.url)) }
    }

    @Test("a failure after the bundle moved leaves a record of what did move")
    func partialFailure() throws {
        let box = try Sandbox()
        let (app, items) = try figma(box)
        let engine = box.engine(trash: LimitedTrash(folder: box.trashFolder, limit: 2))

        let outcome = engine.remove(items, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app]))

        let record = try #require(outcome.record)
        #expect(record.items.map(\.original) == Array(items.prefix(2).map(\.url)))
        #expect(outcome.failures.count == 2)
        for failure in outcome.failures {
            guard case .trashFailed = failure.reason else {
                Issue.record("expected a trash failure, got \(failure.reason)")
                continue
            }
            #expect(box.exists(failure.item.url))
        }
        // What moved can be put back.
        #expect(box.engine.putBack(record).restored.count == 2)
        #expect(box.exists(app.url))
    }

    @Test("the record is handed over after every item that moved")
    func progressPerItem() throws {
        let box = try Sandbox()
        let (app, items) = try figma(box)
        var seen: [RemovalRecord] = []

        let outcome = box.engine.remove(items, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app])) {
            seen.append($0)
        }

        #expect(seen.map(\.items.count) == [1, 2, 3, 4])
        #expect(Set(seen.map(\.id)).count == 1)
        #expect(seen.last == outcome.record)
        // Each step is a record the put back can work with.
        #expect(seen[0].items[0].kind == .app)
        #expect(seen[0].items[0].identity != nil)
    }

    @Test("a helper or login item running from inside the bundle is a background service, not the app being open")
    func helperRunningInsideBundle() throws {
        let box = try Sandbox()
        let (app, items) = try figma(box)
        let helper = app.url.appending(path: "Contents/Library/LoginItems/Helper.app")
        try FileManager.default.createDirectory(at: helper, withIntermediateDirectories: true)
        let context = box.context(apps: [app], running: RunningSnapshot(bundleIDs: ["com.figma.agent"], bundleURLs: [helper]))
        let policy = SafetyPolicy(roots: box.roots, context: context)

        #expect(policy.protection(of: app) == nil)
        #expect(policy.runState(of: app) == .backgroundOnly)
        // No job of the app starts it, so it cannot be stopped: refused before anything stops.
        let launchd = FakeLaunchd()
        launchd.open(helper)
        let outcome = box.engine(launchd: launchd).remove(items, of: app, name: app.name, bundleID: app.bundleID, context: context)
        #expect(outcome.record == nil)
        #expect(reasons(outcome) == Array(repeating: .refused(.appIsProtected(.unstoppablePrograms(["Contents/Library/LoginItems/Helper.app"]))), count: 4))
        #expect(launchd.stopped.isEmpty)
        #expect(box.exists(app.url))
        // Something running next to the bundle is not the app.
        let neighbour = box.context(apps: [app], running: RunningSnapshot(bundleURLs: [box.applications.appending(path: "Figma.app.helper")]))
        #expect(SafetyPolicy(roots: box.roots, context: neighbour).protection(of: app) == nil)
        #expect(SafetyPolicy(roots: box.roots, context: neighbour).runState(of: app) == .notRunning)
    }
}

@Suite("Put back only what was put there")
struct PutBackGuardTests {
    private func removed(_ box: Sandbox, trash: (any Trashing)? = nil) throws -> (items: [RelatedItem], record: RemovalRecord) {
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        try box.makeFile("Preferences/com.figma.Desktop.plist", contents: Data("prefs".utf8))
        let context = box.context(apps: [app])
        let items = RelatedItemFinder(roots: box.roots).items(for: app, context: context)
        let engine = box.engine(trash: trash)
        let record = try #require(engine.remove(items, of: app, name: app.name, bundleID: app.bundleID, context: context).record)
        return (items, record)
    }

    @Test("an item the trash renamed goes back under its own name")
    func renamedInTrash() throws {
        let box = try Sandbox()
        let (items, record) = try removed(box, trash: FolderTrash(folder: box.trashFolder, renames: true))
        #expect(record.items.allSatisfy { $0.trashed.lastPathComponent != $0.original.lastPathComponent })

        let outcome = box.engine.putBack(record)

        #expect(outcome.failures.isEmpty)
        for item in items { #expect(box.exists(item.url)) }
        #expect(try Data(contentsOf: box.library.appending(path: "Preferences/com.figma.Desktop.plist")) == Data("prefs".utf8))
    }

    @Test("another file at the recorded place in the trash is not moved")
    func differentItemInTrash() throws {
        let box = try Sandbox()
        let (_, record) = try removed(box)
        let prefs = try #require(record.items.first { $0.kind == .preferences })
        // The user took the file out of the Trash and something else with that name got in.
        try FileManager.default.moveItem(at: prefs.trashed, to: box.root.appending(path: "taken-out.plist"))
        try Data("someone else's".utf8).write(to: prefs.trashed)

        let outcome = box.engine.putBack(record)

        #expect(outcome.failures.map(\.reason) == [.notTheSameItem])
        #expect(!box.exists(prefs.original))
        #expect(try Data(contentsOf: prefs.trashed) == Data("someone else's".utf8))
        #expect(outcome.remaining?.items == [prefs])
        #expect(outcome.restored.count == 1)
    }

    @Test("an item without a recorded identity is not moved")
    func unknownIdentity() throws {
        let box = try Sandbox()
        var (_, record) = try removed(box)
        for index in record.items.indices { record.items[index].identity = nil }

        let outcome = box.engine.putBack(record)
        #expect(outcome.restored.isEmpty)
        #expect(outcome.failures.map(\.reason) == [.notTheSameItem, .notTheSameItem])
    }

    @Test("a recorded place outside a Trash folder is never moved from")
    func outsideTrash() throws {
        let box = try Sandbox()
        // A record, as a damaged or tampered history file could hold it, that points at a
        // file somewhere else and even knows that file's identity.
        let victim = box.home.appending(path: "Documents/thesis.txt")
        try FileManager.default.createDirectory(at: victim.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("years of work".utf8).write(to: victim)
        let target = box.library.appending(path: "Caches/com.acme.app")
        let record = RemovalRecord(date: .now, name: "Acme", bundleID: "com.acme.app", items: [
            TrashedItem(original: target, trashed: victim, kind: .caches, size: 1, identity: FileIdentity(of: victim)),
        ])

        let outcome = box.engine.putBack(record)

        #expect(outcome.failures.map(\.reason) == [.notInTrash])
        #expect(outcome.restored.isEmpty)
        #expect(try Data(contentsOf: victim) == Data("years of work".utf8))
        #expect(!box.exists(target))
        #expect(outcome.remaining?.items.count == 1)
    }

    @Test("the identity of a file survives a move and tells files apart")
    func identity() throws {
        let box = try Sandbox()
        let first = try box.makeFile("Caches/one")
        let second = try box.makeFile("Caches/two")
        let before = try #require(FileIdentity(of: first))
        let moved = box.root.appending(path: "moved")
        try FileManager.default.moveItem(at: first, to: moved)

        #expect(FileIdentity(of: moved) == before)
        #expect(FileIdentity(of: second) != before)
        #expect(FileIdentity(of: first) == nil)
    }
}
