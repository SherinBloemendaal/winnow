import Foundation
import Testing
@testable import WinnowKit
import WinnowTestSupport

@Suite("Moving to the Trash and back")
struct RemovalTests {
    /// An app with a cache, preferences and a launch agent, plus a neighbour that must stay.
    private func figma(_ box: Sandbox) throws -> (app: InstalledApp, items: [RelatedItem], context: SafetyContext) {
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        let neighbour = try box.makeApp("Sketch", id: "com.bohemiancoding.sketch3")
        try box.makeFolder("Caches/com.figma.Desktop")
        try box.makeFile("Preferences/com.figma.Desktop.plist", contents: Data("prefs".utf8))
        try box.makeFile("LaunchAgents/com.figma.Desktop.plist")
        try box.makeFolder("Caches/com.bohemiancoding.sketch3")
        try box.makeFolder("Application Support/Figma")
        let context = box.context(apps: [app, neighbour])
        return (app, RelatedItemFinder(roots: box.roots).items(for: app, context: context), context)
    }

    @Test("the selected items go to the trash, everything else stays")
    func removesOnlySelection() throws {
        let box = try Sandbox()
        let (app, items, context) = try figma(box)
        #expect(items.count == 4)
        let selected = items.filter { $0.kind != .launchAgents }
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let outcome = box.engine.remove(selected, of: app, name: app.name, bundleID: app.bundleID, context: context, now: now)

        #expect(outcome.failures.isEmpty)
        let record = try #require(outcome.record)
        #expect(record.name == "Figma")
        #expect(record.bundleID == "com.figma.Desktop")
        #expect(record.date == now)
        #expect(Set(record.items.map(\.original)) == Set(selected.map(\.url)))
        #expect(record.size == selected.reduce(0) { $0 + $1.size })
        for item in record.items {
            #expect(!box.exists(item.original))
            #expect(box.exists(item.trashed))
            #expect(item.trashed.path.hasPrefix(box.trashFolder.path + "/"))
        }
        // Not selected, another app's, and merely named alike: all still there.
        #expect(box.exists(box.library.appending(path: "LaunchAgents/com.figma.Desktop.plist")))
        #expect(box.exists(box.library.appending(path: "Caches/com.bohemiancoding.sketch3/file.bin")))
        #expect(box.exists(box.library.appending(path: "Application Support/Figma/file.bin")))
        #expect(box.exists(box.applications.appending(path: "Sketch.app")))
    }

    @Test("put back restores every item to where it was, with its contents")
    func putBack() throws {
        let box = try Sandbox()
        let (app, items, context) = try figma(box)
        let record = try #require(box.engine.remove(items, of: app, name: app.name, bundleID: app.bundleID, context: context).record)
        #expect(!box.exists(app.url))
        #expect(record.itemsInTrash.count == 4)

        let outcome = box.engine.putBack(record)

        #expect(outcome.failures.isEmpty)
        #expect(outcome.remaining == nil)
        #expect(Set(outcome.restored.map(\.original)) == Set(items.map(\.url)))
        for item in items {
            #expect(box.exists(item.url))
        }
        #expect(try Data(contentsOf: box.library.appending(path: "Preferences/com.figma.Desktop.plist")) == Data("prefs".utf8))
        #expect(box.exists(app.url.appending(path: "Contents/MacOS/Figma")))
        #expect(box.exists(box.library.appending(path: "Caches/com.figma.Desktop/file.bin")))
        #expect(record.itemsInTrash.isEmpty)
        // The app reads the same as before.
        #expect(box.scanner.app(at: app.url)?.bundleID == "com.figma.Desktop")
    }

    @Test("put back makes a missing parent folder again")
    func putBackRecreatesFolder() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Solo", id: "com.acme.solo")
        let state = try box.makeFolder("Saved Application State/com.acme.solo.savedState")
        let context = box.context(apps: [app])
        let item = RelatedItem(url: state, kind: .savedState, size: 4)
        let record = try #require(box.engine.remove([item], of: app, name: app.name, bundleID: app.bundleID, context: context).record)
        // The now empty folder is taken away by the test's own trash, as a user might in Finder.
        _ = try box.trash.trash(box.library.appending(path: "Saved Application State"))

        let outcome = box.engine.putBack(record)
        #expect(outcome.failures.isEmpty)
        #expect(box.exists(state.appending(path: "file.bin")))
    }

    @Test("put back never overwrites what is at the original place now")
    func putBackKeepsNewFile() throws {
        let box = try Sandbox()
        let (app, items, context) = try figma(box)
        let record = try #require(box.engine.remove(items, of: app, name: app.name, bundleID: app.bundleID, context: context).record)
        let prefs = try box.makeFile("Preferences/com.figma.Desktop.plist", contents: Data("newer".utf8))

        let outcome = box.engine.putBack(record)

        #expect(outcome.failures.count == 1)
        #expect(outcome.failures.first?.reason == .originalPlaceTaken)
        #expect(outcome.failures.first?.item.original == prefs)
        #expect(try Data(contentsOf: prefs) == Data("newer".utf8))
        #expect(outcome.restored.count == 3)
        // The one that could not go back is still in the trash and stays in the record.
        let remaining = try #require(outcome.remaining)
        #expect(remaining.id == record.id)
        #expect(remaining.items.map(\.original) == [prefs])
        #expect(box.exists(remaining.items[0].trashed))
    }

    @Test("put back reports what is no longer in the trash")
    func putBackAfterEmptying() throws {
        let box = try Sandbox()
        let (app, items, context) = try figma(box)
        let record = try #require(box.engine.remove(items, of: app, name: app.name, bundleID: app.bundleID, context: context).record)
        let gone = try #require(record.items.first { $0.kind == .caches })
        // Stands in for the user emptying the Trash: the item leaves the place the record knows.
        try FileManager.default.moveItem(at: gone.trashed, to: box.root.appending(path: "emptied"))

        #expect(record.itemsInTrash.count == 3)
        let outcome = box.engine.putBack(record)
        #expect(outcome.failures.map(\.reason) == [.noLongerInTrash])
        #expect(outcome.restored.count == 3)
        #expect(outcome.remaining == nil)
        #expect(!box.exists(gone.original))
    }

    @Test("when the bundle cannot be moved, nothing else is touched")
    func bundleFailureStopsAll() throws {
        let box = try Sandbox()
        let (app, items, context) = try figma(box)
        let engine = RemovalEngine(roots: box.roots, trash: RefusingTrash())

        let outcome = engine.remove(Array(items.reversed()), of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(outcome.record == nil)
        #expect(outcome.failures.count == 4)
        #expect(outcome.failures.first?.item.kind == .app)
        for item in items { #expect(box.exists(item.url)) }
    }

    @Test("items that fail the safety rules are refused at the moment of removal")
    func refusedAtRemoval() throws {
        let box = try Sandbox()
        let (app, items, context) = try figma(box)
        let foreign = RelatedItem(url: box.library.appending(path: "Caches/com.bohemiancoding.sketch3"), kind: .caches, size: 1)
        let home = RelatedItem(url: box.home, kind: .applicationSupport, size: 1)
        let cache = try #require(items.first { $0.kind == .caches })

        let outcome = box.engine.remove([foreign, home, cache], of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(outcome.record?.items.map(\.original) == [cache.url])
        #expect(outcome.failures.count == 2)
        #expect(box.exists(foreign.url))
        #expect(box.exists(box.home))
        #expect(box.exists(app.url))
    }

    @Test("an app that started running after it was opened is not removed")
    func startedRunning() throws {
        let box = try Sandbox()
        let (app, items, _) = try figma(box)
        let nowRunning = box.context(apps: [app], running: RunningSnapshot(bundleIDs: ["com.figma.Desktop"]))

        let outcome = box.engine.remove(items, of: app, name: app.name, bundleID: app.bundleID, context: nowRunning)

        #expect(outcome.record == nil)
        #expect(outcome.failures.count == items.count)
        for item in items { #expect(box.exists(item.url)) }
    }

    @Test("the system trash passes on where the item went and fails when it is not told")
    func systemTrash() throws {
        // The move is a fake: nothing is ever handed to the real Trash.
        let source = URL(filePath: "/somewhere/Thing.app")
        let destination = URL(filePath: "/home/.Trash/Thing.app")
        let asked = Recorder()
        let working = SystemTrash { url in
            asked.add(url.path)
            return destination
        }
        #expect(try working.trash(source) == destination)
        #expect(asked.values == ["/somewhere/Thing.app"])
        #expect(throws: (any Error).self) { try SystemTrash { _ in nil }.trash(source) }
        #expect(throws: CocoaError.self) { try SystemTrash { _ in throw CocoaError(.fileWriteNoPermission) }.trash(source) }
    }
}

/// Collects what a fake was asked, from any thread.
final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    func add(_ value: String) { lock.withLock { stored.append(value) } }
    var values: [String] { lock.withLock { stored } }
}

@Suite("History")
struct HistoryTests {
    private func record(daysAgo: Double, now: Date, name: String = "App") -> RemovalRecord {
        RemovalRecord(
            date: now.addingTimeInterval(-daysAgo * 86400),
            name: name,
            bundleID: "com.acme.\(name.lowercased())",
            items: [TrashedItem(original: URL(filePath: "/a/\(name)"), trashed: URL(filePath: "/t/\(name)"), kind: .caches, size: 10, identity: FileIdentity(volume: 1, file: 2))]
        )
    }

    @Test("saved removals come back the same, newest first")
    func roundTrip() throws {
        let box = try Sandbox()
        let store = HistoryStore(file: box.root.appending(path: "support/history.json"))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(try store.load().records.isEmpty)

        let records = [record(daysAgo: 5, now: now, name: "Old"), record(daysAgo: 1, now: now, name: "New")]
        try store.save(records)

        let loaded = try store.load()
        #expect(loaded.records.map(\.name) == ["New", "Old"])
        #expect(Set(loaded.records) == Set(records))
        #expect(loaded.damagedRecords == 0)
        #expect(loaded.movedAside == nil)
    }

    @Test("one damaged record does not take the others with it, and the file is kept aside")
    func damagedRecord() throws {
        let box = try Sandbox()
        let file = box.root.appending(path: "support/history.json")
        let store = HistoryStore(file: file)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try store.save([record(daysAgo: 1, now: now, name: "Good"), record(daysAgo: 2, now: now, name: "Other")])
        // Break one record: its date becomes something that is no date.
        var text = try String(contentsOf: file, encoding: .utf8)
        let range = try #require(text.range(of: "\"date\" : \""))
        text.replaceSubrange(range, with: "\"date\" : \"broken ")
        try Data(text.utf8).write(to: file)
        let original = try Data(contentsOf: file)

        let loaded = try store.load(now: now)

        #expect(loaded.records.count == 1)
        #expect(loaded.damagedRecords == 1)
        let aside = try #require(loaded.movedAside)
        #expect(aside.lastPathComponent.hasPrefix("history-damaged-"))
        #expect(try Data(contentsOf: aside) == original)
        // The readable record was saved again, so the next load is clean.
        let again = try store.load(now: now)
        #expect(again.records == loaded.records)
        #expect(again.movedAside == nil)
    }

    @Test("a file that cannot be read at all is moved aside, never emptied")
    func damagedFile() throws {
        let box = try Sandbox()
        let file = box.root.appending(path: "history.json")
        try Data("not json".utf8).write(to: file)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let first = try HistoryStore(file: file).load(now: now)
        #expect(first.records.isEmpty)
        let aside = try #require(first.movedAside)
        #expect(try Data(contentsOf: aside) == Data("not json".utf8))
        #expect(!box.exists(file))

        // A second damaged file in the same second gets its own name.
        try Data("also not json".utf8).write(to: file)
        let second = try #require(try HistoryStore(file: file).load(now: now).movedAside)
        #expect(second != aside)
        #expect(try Data(contentsOf: aside) == Data("not json".utf8))
    }

    @Test("a damaged file that cannot be moved aside is an error and stays untouched")
    func stuckFile() throws {
        let box = try Sandbox()
        let folder = box.root.appending(path: "locked")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "history.json")
        try Data("not json".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }

        #expect(throws: HistoryUnreadable.self) { try HistoryStore(file: file).load() }
        #expect(try Data(contentsOf: file) == Data("not json".utf8))
    }

    @Test("retention drops records that are too old and keeps the rest")
    func retention() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let records = [record(daysAgo: 1, now: now), record(daysAgo: 29, now: now), record(daysAgo: 31, now: now), record(daysAgo: 400, now: now)]
        #expect(HistoryStore.pruned(records, retentionDays: 30, now: now).count == 2)
        #expect(HistoryStore.pruned(records, retentionDays: 365, now: now).count == 3)
        #expect(HistoryStore.pruned(records, retentionDays: nil, now: now).count == 4)
    }

    @Test("the disk is read through the injected reader")
    func disk() throws {
        let box = try Sandbox()
        let space = try DiskSpace.read(at: box.home) { _ in (name: "Fake HD", total: 500, available: 120) }
        #expect(space == DiskSpace(volumeName: "Fake HD", total: 500, available: 120))
        #expect(space.used == 380)
        #expect(throws: CocoaError.self) {
            try DiskSpace.read(at: box.home) { _ in throw CocoaError(.fileReadUnknown) }
        }
    }
}
