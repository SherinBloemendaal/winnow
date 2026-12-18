import CoreServices
import Foundation
import Testing
@testable import Winnow
@testable import WinnowKit
import WinnowTestSupport

/// Settings kept in memory, so tests never write to the real user defaults.
final class MemoryStorage: SettingsStorage {
    private var values: [String: Any] = [:]

    func stored(_ key: String) -> Any? { values[key] }
    func store(_ value: Any?, _ key: String) { values[key] = value }
}

extension DispatchSemaphore {
    /// Waits for the test to signal, never on the main thread: the main actor runs the test that
    /// signals. Gives up after ten seconds, so a test that never signals fails on its own checks
    /// instead of hanging the run.
    nonisolated func waitForTest() {
        dispatchPrecondition(condition: .notOnQueue(.main))
        _ = wait(timeout: .now() + .seconds(10))
    }
}

/// A trash that stops before a chosen item until the test lets it go on, to look at the app
/// while a removal is halfway.
final class GateTrash: Trashing, @unchecked Sendable {
    private let inner: FolderTrash
    private let stopBefore: Int
    private let lock = NSLock()
    private var calls = 0
    private var waiting = false
    private let gate = DispatchSemaphore(value: 0)

    init(folder: URL, stopBefore: Int) {
        inner = FolderTrash(folder: folder)
        self.stopBefore = stopBefore
    }

    var isWaiting: Bool { lock.withLock { waiting } }

    func open() { gate.signal() }

    func trash(_ url: URL) throws -> URL {
        let stop = lock.withLock { () -> Bool in
            calls += 1
            return calls == stopBefore
        }
        if stop {
            lock.withLock { waiting = true }
            gate.waitForTest()
            lock.withLock { waiting = false }
        }
        return try inner.trash(url)
    }
}

/// Holds whoever passes until the test opens it. Only the first to pass waits.
nonisolated final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var hasHeld = false
    private var waiting = false
    private let semaphore = DispatchSemaphore(value: 0)

    var isWaiting: Bool { lock.withLock { waiting } }

    func open() { semaphore.signal() }

    func pass() {
        let hold = lock.withLock { () -> Bool in
            guard !hasHeld else { return false }
            hasHeld = true
            waiting = true
            return true
        }
        guard hold else { return }
        semaphore.waitForTest()
        lock.withLock { waiting = false }
    }
}

/// Holds whoever passes while it is armed, until the test opens it. One at a time.
nonisolated final class Hold: @unchecked Sendable {
    private let lock = NSLock()
    private var armed = false
    private var waiting = false
    private let semaphore = DispatchSemaphore(value: 0)

    var isWaiting: Bool { lock.withLock { waiting } }

    func arm() { lock.withLock { armed = true } }

    func open() {
        lock.withLock { armed = false }
        semaphore.signal()
    }

    func pass() {
        let hold = lock.withLock { () -> Bool in
            guard armed, !waiting else { return false }
            waiting = true
            return true
        }
        guard hold else { return }
        semaphore.waitForTest()
        lock.withLock { waiting = false }
    }

    /// Waits until someone is held; gives up after ten seconds.
    func waitUntilHolding() async throws {
        var waited = 0
        while !isWaiting, waited < 2000 {
            try await Task.sleep(for: .milliseconds(5))
            waited += 1
        }
        try #require(isWaiting, "the scan never reached the hold")
    }
}

/// A clock the test sets.
final class Clock {
    var now: Date

    init(_ now: Date) {
        self.now = now
    }
}

/// What the fake Mac answers about the permissions, and which pages of System Settings
/// Winnow opened.
final class FakeAccess {
    var fullDiskAccess = true
    var opened: [URL] = []
}

/// The app model on a fake Mac: temporary folders, a fake trash, fake answers.
struct Bench {
    let box: Sandbox
    let historyFile: URL
    let storage = MemoryStorage()
    let access = FakeAccess()

    init() throws {
        box = try Sandbox()
        historyFile = box.root.appending(path: "support/history.json")
    }

    func model(
        trash: (any Trashing)? = nil,
        privileged: (any PrivilegedTrashing)? = nil,
        running: RunningSnapshot = RunningSnapshot(),
        now: @escaping () -> Date = { .now },
        installedCopies: @escaping @Sendable (String) -> [URL]? = { _ in [] },
        lastUsed: @escaping @Sendable (URL) -> Date? = { _ in nil },
        launchd: FakeLaunchd? = nil,
        quit: @escaping (InstalledApp) -> Void = { _ in }
    ) -> AppModel {
        // A fake launchd is the stopper and, when given, also what runs.
        let services = launchd ?? FakeLaunchd()
        let fixed = running
        let reader: @Sendable () -> RunningSnapshot
        if let launchd {
            reader = launchd.running
        } else {
            reader = { fixed }
        }
        return AppModel(environment: AppEnvironment(
            roots: box.roots,
            historyFile: historyFile,
            storage: storage,
            trash: trash ?? box.trash,
            privilegedTrash: privileged ?? box.privilegedTrash,
            installedCopies: installedCopies,
            running: reader,
            services: services,
            programOfPID: services.programOfPID,
            quit: quit,
            lastUsed: lastUsed,
            volume: { _ in (name: "Fake HD", total: 1000, available: 400) },
            now: now,
            selfBundleID: AppInfo.bundleID,
            selfURL: nil,
            hasFullDiskAccess: { [access] in access.fullDiskAccess },
            openSettings: { [access] in access.opened.append($0) }
        ))
    }

    /// An app with a cache and preferences.
    func figma() throws -> InstalledApp {
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        try box.makeFolder("Caches/com.figma.Desktop")
        try box.makeFile("Preferences/com.figma.Desktop.plist")
        return app
    }

    /// Scans, opens the app and moves everything of it to the trash.
    func remove(_ app: InstalledApp, with model: AppModel) async {
        await model.showDetail(of: app)
        await model.moveToTrash()?.value
    }

    /// The question a removal asks when the history can be saved.
    func unlockedMessage(parts: Int, of model: AppModel) -> String {
        let size = model.detail?.selectedSize ?? 0
        return L("\(Format.parts(parts)), \(Format.bytes(size)). You can put everything back from History or from the Trash.")
    }

    /// Removes the app with Winnow but keeps its cache, as a user who unticks that part.
    func removeKeepingCache(_ app: InstalledApp, with model: AppModel) async throws -> URL {
        let cache = box.library.appending(path: "Caches/com.figma.Desktop")
        await model.showDetail(of: app)
        guard let detail = model.detail else { throw SandboxError(message: "no detail") }
        detail.selection = detail.selection.filter { $0.lastPathComponent != cache.lastPathComponent }
        await model.moveToTrash()?.value
        model.finishRemoved()
        return cache
    }

    func savedHistory() throws -> [RemovalRecord] {
        try HistoryStore(file: historyFile).load().records
    }
}

@Suite("The app model", .timeLimit(.minutes(1)))
struct AppModelTests {
    @Test("a part kept when removing with Winnow is listed as a leftover, under the app's name and unchecked")
    func keptPartListedUnchecked() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        try bench.box.makeFolder("Caches/com.never.removed")
        let model = bench.model()
        await model.reload()
        #expect(model.leftovers.isEmpty)

        let cache = try await bench.removeKeepingCache(app, with: model)

        #expect(bench.box.exists(cache))
        #expect(!bench.box.exists(app.url))
        let group = try #require(model.leftovers.first)
        #expect(model.leftovers.count == 1)
        #expect(group.name == "Figma")
        #expect(group.items.map(\.url.lastPathComponent) == ["com.figma.Desktop"])
        #expect(model.leftoverSelection.isEmpty)
        #expect(model.badge(for: .leftovers) == 1)
        model.show(.leftovers)
        #expect(!model.canMoveToTrash)
        // The record knows every part that was found, also the one that stayed.
        #expect(try bench.savedHistory().first?.attached.map(\.name).sorted() == ["com.figma.Desktop", "com.figma.Desktop.plist"])
        // A choice the user made stays over the next scan.
        model.leftoverSelection = [group.id]
        await model.reload()
        #expect(model.leftoverSelection == [group.id])
    }

    @Test("the leftovers go when the app is installed again and when the history forgets the app")
    func leftoversFollowTheHistory() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let model = bench.model()
        await model.reload()
        let cache = try await bench.removeKeepingCache(app, with: model)
        #expect(model.leftovers.count == 1)

        // Installed again.
        try bench.box.makeApp("Figma", id: "com.figma.Desktop")
        await model.reload()
        #expect(model.leftovers.isEmpty)
        _ = try bench.box.trash.trash(app.url)
        await model.reload()
        #expect(model.leftovers.count == 1)

        // A new start with the saved history still lists it.
        let restarted = bench.model()
        restarted.loadHistory()
        await restarted.reload()
        #expect(restarted.leftovers.map(\.name) == ["Figma"])

        // Cleared: gone at once, and not found by the next scan either.
        restarted.leftoverSelection = Set(restarted.leftovers.map(\.id))
        restarted.clearHistory()
        #expect(restarted.leftovers.isEmpty)
        #expect(restarted.leftoverSelection.isEmpty)
        await restarted.reload()
        #expect(restarted.leftovers.isEmpty)
        #expect(bench.box.exists(cache))
    }

    @Test("removing only parts of an app does not make it an app removed with Winnow")
    func partsOnlyRemoval() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let model = bench.model()
        await model.reload()
        await model.showDetail(of: app)
        let detail = try #require(model.detail)
        // Only the preferences go; the app and its cache stay.
        detail.selection = detail.selection.filter { $0.lastPathComponent == "com.figma.Desktop.plist" }
        await model.moveToTrash()?.value
        #expect(bench.box.exists(app.url))
        #expect(model.history.count == 1)

        // Later the user throws the app away in Finder. Winnow did not remove it, so what
        // it left is not Winnow's to list.
        _ = try bench.box.trash.trash(app.url)
        await model.reload()

        #expect(model.leftovers.isEmpty)
        #expect(bench.box.exists(bench.box.library.appending(path: "Caches/com.figma.Desktop")))
    }

    @Test("a leftover removal looks at what is installed now, not at the list as it was")
    func staleScan() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let model = bench.model()
        await model.reload()
        let cache = try await bench.removeKeepingCache(app, with: model)
        model.show(.leftovers)
        model.leftoverSelection = Set(model.leftovers.map(\.id))
        #expect(model.canMoveToTrash)

        // Installed again after the list was built; Launch Services (the fake) knows nothing yet.
        let again = try bench.box.makeApp("Figma", id: "com.figma.Desktop")
        await model.moveToTrash()?.value

        #expect(bench.box.exists(cache))
        #expect(bench.box.exists(again.url))
        #expect(model.notice != nil)
        #expect(model.history.map(\.source) == [.app])
        #expect(model.leftovers.isEmpty)
    }

    @Test("coming to the front reads the apps and the leftovers again")
    func becameActive() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let model = bench.model()
        #expect(model.becameActive() == nil)
        await model.reload()
        _ = try await bench.removeKeepingCache(app, with: model)
        #expect(model.leftovers.count == 1)

        try bench.box.makeApp("Figma", id: "com.figma.Desktop")
        await model.becameActive()?.value

        #expect(model.leftovers.isEmpty)
        #expect(model.apps.map(\.name) == ["Figma"])
    }

    @Test("a scan that was running when the history was cleared lists nothing of it")
    func clearDuringScan() async throws {
        let bench = try Bench()
        try bench.box.makeFolder("Caches/com.figma.Desktop")
        try HistoryStore(file: bench.historyFile).save([bench.box.appRecord("Figma", id: "com.figma.Desktop")])
        // The lookup holds the leftover scan until the test lets it go on.
        let gate = Gate()
        let model = bench.model(installedCopies: { _ in
            gate.pass()
            return []
        })
        model.loadHistory()

        let scan = try #require(model.refresh())
        var waited = 0
        while !gate.isWaiting, waited < 2000 {
            try await Task.sleep(for: .milliseconds(5))
            waited += 1
        }
        try #require(gate.isWaiting, "the scan never asked the lookup")
        model.clearHistory()
        gate.open()
        await scan.value

        #expect(model.history.isEmpty)
        #expect(model.leftovers.isEmpty)
    }

    @Test("a record that expires while Winnow stays open takes its leftovers along")
    func expiresWhileOpen() async throws {
        let bench = try Bench()
        try bench.box.makeFolder("Caches/com.figma.Desktop")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try HistoryStore(file: bench.historyFile).save([
            bench.box.appRecord("Figma", id: "com.figma.Desktop", date: start.addingTimeInterval(-86400 * 20)),
        ])
        let clock = Clock(start)
        bench.storage.store(HistoryRetention.days30.rawValue, "historyRetention")
        let model = bench.model(now: { clock.now })
        model.loadHistory()
        await model.reload()
        #expect(model.leftovers.count == 1)

        // Fifteen days later, without a restart and without anything saving the history.
        clock.now = start.addingTimeInterval(86400 * 15)
        await model.reload()

        #expect(model.leftovers.isEmpty)
    }

    @Test("the leftovers go when the record expires by the retention setting")
    func leftoversExpireWithRetention() async throws {
        let bench = try Bench()
        try bench.box.makeFolder("Caches/com.figma.Desktop")
        try HistoryStore(file: bench.historyFile).save([
            bench.box.appRecord("Figma", id: "com.figma.Desktop", date: .now.addingTimeInterval(-86400 * 60)),
        ])
        let model = bench.model()
        model.loadHistory()
        await model.reload()
        #expect(model.leftovers.count == 1)

        model.settings.historyRetention = .days30
        model.applyRetention()

        #expect(model.history.isEmpty)
        #expect(model.leftovers.isEmpty)
        await model.reload()
        #expect(model.leftovers.isEmpty)
    }

    @Test("removing leftovers can be undone, redone and put back from the history")
    func leftoverUndoRedoPutBack() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let model = bench.model()
        await model.reload()
        let cache = try await bench.removeKeepingCache(app, with: model)
        model.show(.leftovers)
        model.leftoverSelection = Set(model.leftovers.map(\.id))

        await model.moveToTrash()?.value
        #expect(!bench.box.exists(cache))
        #expect(model.leftovers.isEmpty)
        #expect(model.history.map(\.source) == [.leftovers, .app])

        await model.undo()?.value
        #expect(bench.box.exists(cache))
        #expect(model.leftovers.count == 1)
        #expect(model.redo?.isLeftovers == true)

        await model.redoRemoval()?.value
        #expect(!bench.box.exists(cache))
        let record = try #require(model.history.first { $0.source == .leftovers })
        #expect(record.name == "Figma")

        await model.putBack([record])?.value
        #expect(bench.box.exists(cache))
        #expect(model.leftovers.count == 1)
    }

    @Test("a damaged history is moved aside and the user is told")
    func damagedHistoryMovedAside() async throws {
        let bench = try Bench()
        try FileManager.default.createDirectory(at: bench.historyFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: bench.historyFile)
        let model = bench.model()

        model.loadHistory()

        #expect(model.notice != nil)
        #expect(!model.historyIsLocked)
        let folder = try FileManager.default.contentsOfDirectory(atPath: bench.historyFile.deletingLastPathComponent().path)
        let aside = try #require(folder.first { $0.hasPrefix("history-damaged-") })
        #expect(try Data(contentsOf: bench.historyFile.deletingLastPathComponent().appending(path: aside)) == Data("not json".utf8))
    }

    @Test("a damaged history that cannot be moved aside is never overwritten, and a removal asks first")
    func damagedHistoryNeverOverwritten() async throws {
        let bench = try Bench()
        let folder = bench.historyFile.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: bench.historyFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let app = try bench.figma()
        let model = bench.model()

        model.loadHistory()
        // Writable again: only the lock keeps the file safe from here on.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        #expect(model.historyIsLocked)
        #expect(model.notice != nil)

        await model.reload()
        await model.showDetail(of: app)
        // Confirmation is off, yet the removal asks: it will not be recorded.
        #expect(!model.settings.confirmBeforeRemoving)
        #expect(model.moveToTrash() == nil)
        let request = try #require(model.pending)
        #expect(request.message != bench.unlockedMessage(parts: 3, of: model))
        #expect(bench.box.exists(app.url))

        await model.remove(request).value
        model.applyRetention()

        #expect(!bench.box.exists(app.url))
        #expect(model.history.count == 1)
        #expect(try Data(contentsOf: bench.historyFile) == Data("not json".utf8))
        // The removal can still be put back in this session.
        await model.undo()?.value
        #expect(bench.box.exists(app.url))
        #expect(try Data(contentsOf: bench.historyFile) == Data("not json".utf8))
    }

    @Test("the history cannot be cleared or shortened while a removal runs")
    func historyClosedWhileWorking() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let gate = GateTrash(folder: bench.box.trashFolder, stopBefore: 2)
        let model = bench.model(trash: gate)
        try HistoryStore(file: bench.historyFile).save([
            RemovalRecord(date: .now.addingTimeInterval(-86400 * 60), name: "Older", bundleID: "com.older.app", items: []),
        ])
        model.loadHistory()
        await model.reload()
        await model.showDetail(of: app)
        #expect(model.canChangeHistory)

        let removal = try #require(model.moveToTrash())
        var waited = 0
        while !gate.isWaiting, waited < 2000 {
            try await Task.sleep(for: .milliseconds(5))
            waited += 1
        }
        try #require(gate.isWaiting, "the removal never reached its second item")

        #expect(!model.canChangeHistory)
        model.clearHistory()
        model.settings.historyRetention = .days30
        model.applyRetention()
        #expect(model.history.map(\.name) == ["Older"])
        #expect(try bench.savedHistory().count == 2)

        gate.open()
        await removal.value

        // The removal is recorded, and the retention chosen meanwhile applies once it is done.
        #expect(model.canChangeHistory)
        #expect(model.history.map(\.name) == ["Figma"])
        #expect(try bench.savedHistory().map(\.name) == ["Figma"])
        model.clearHistory()
        #expect(model.history.isEmpty)
    }

    @Test("the history file has the record while the removal is still running, and quitting waits")
    func recordWrittenPerItemAndQuitWaits() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let gate = GateTrash(folder: bench.box.trashFolder, stopBefore: 2)
        let model = bench.model(trash: gate)
        await model.reload()
        await model.showDetail(of: app)
        #expect(model.detail?.items.count == 3)
        #expect(model.whenIdle {})

        let removal = try #require(model.moveToTrash())
        // Give up after ten seconds rather than hang when the removal never gets that far.
        var waited = 0
        while !gate.isWaiting, waited < 2000 {
            try await Task.sleep(for: .milliseconds(5))
            waited += 1
        }
        try #require(gate.isWaiting, "the removal never reached its second item")

        // Halfway: the bundle moved, the rest did not. The file already says so.
        #expect(model.isWorking)
        let halfway = try bench.savedHistory()
        #expect(halfway.count == 1)
        #expect(halfway.first?.items.map(\.kind) == [.app])
        #expect(halfway.first?.name == "Figma")
        var didQuit = false
        #expect(!model.whenIdle { didQuit = true })
        #expect(!didQuit)

        gate.open()
        await removal.value

        #expect(didQuit)
        #expect(!model.isWorking)
        #expect(try bench.savedHistory().first?.items.count == 3)
        #expect(try bench.savedHistory().first?.id == halfway.first?.id)
    }

    @Test("redo asks first when confirmation is on, like the button")
    func redoAsksAgain() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let model = bench.model()
        await model.reload()
        await bench.remove(app, with: model)
        #expect(!bench.box.exists(app.url))
        await model.undo()?.value
        #expect(bench.box.exists(app.url))
        #expect(model.canRedo)

        model.settings.confirmBeforeRemoving = true
        let started = model.redoRemoval()

        #expect(started == nil)
        let request = try #require(model.pending)
        #expect(request.title.contains("Figma"))
        #expect(bench.box.exists(app.url))
        #expect(bench.box.exists(bench.box.library.appending(path: "Caches/com.figma.Desktop")))

        await model.remove(request).value
        #expect(!bench.box.exists(app.url))
        #expect(model.pending == nil)
        #expect(!model.canRedo)
    }

    @Test("redo without confirmation moves the same items again")
    func redoWithoutConfirmation() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let model = bench.model()
        await model.reload()
        await bench.remove(app, with: model)
        await model.undo()?.value

        await model.redoRemoval()?.value

        #expect(!bench.box.exists(app.url))
        #expect(!bench.box.exists(bench.box.library.appending(path: "Preferences/com.figma.Desktop.plist")))
        #expect(model.history.count == 1)
        #expect(model.canUndo)
    }

    @Test("what the menu calls does nothing while the main window is not in front")
    func menuNeedsMainWindow() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let model = bench.model()
        await model.reload()
        await model.showDetail(of: app)
        let detail = try #require(model.detail)
        let everything = detail.selection
        #expect(everything.count == 3)

        // Not in front: nothing is selected, deselected or moved, whatever the menu shows.
        #expect(!model.isMainWindowKey)
        #expect(model.canMoveToTrash)
        #expect(!model.menuCanMoveToTrash)
        #expect(!model.menuCanSelect)
        model.menuDeselectAll()
        #expect(detail.selection == everything)
        detail.selection = []
        model.menuSelectAll()
        #expect(detail.selection.isEmpty)
        detail.selection = everything
        #expect(model.menuMoveToTrash() == nil)
        #expect(!model.isWorking)
        #expect(bench.box.exists(app.url))
        #expect(model.history.isEmpty)

        // In front: the same calls work.
        model.isMainWindowKey = true
        #expect(model.menuCanSelect)
        model.menuDeselectAll()
        #expect(detail.selection.isEmpty)
        model.menuSelectAll()
        #expect(detail.selection == everything)
        await model.menuMoveToTrash()?.value
        #expect(!bench.box.exists(app.url))

        // Undo and redo the same way.
        model.isMainWindowKey = false
        #expect(model.canUndo)
        #expect(!model.menuCanUndo)
        #expect(model.menuUndo() == nil)
        #expect(!bench.box.exists(app.url))
        model.isMainWindowKey = true
        await model.menuUndo()?.value
        #expect(bench.box.exists(app.url))

        model.isMainWindowKey = false
        #expect(model.canRedo)
        #expect(!model.menuCanRedo)
        #expect(model.menuRedo() == nil)
        #expect(bench.box.exists(app.url))
        model.isMainWindowKey = true
        await model.menuRedo()?.value
        #expect(!bench.box.exists(app.url))
    }

    @Test("a redo of a leftover removal stays a leftover removal")
    func redoOfLeftovers() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let model = bench.model()
        await model.reload()
        let cache = try await bench.removeKeepingCache(app, with: model)
        model.show(.leftovers)
        model.leftoverSelection = Set(model.leftovers.map(\.id))
        await model.moveToTrash()?.value
        #expect(!bench.box.exists(cache))
        await model.undo()?.value
        #expect(bench.box.exists(cache))
        #expect(model.redo?.isLeftovers == true)

        // Figma is installed again before Redo: its files are in use and no leftovers any more.
        let again = try bench.box.makeApp("Figma", id: "com.figma.Desktop")
        await model.reload()
        await model.redoRemoval()?.value

        #expect(bench.box.exists(cache))
        #expect(bench.box.exists(again.url))
        #expect(model.notice != nil)
        #expect(model.history.map(\.source) == [.app])
    }

    @Test("the detail says where the other copy is when only the bundle is offered")
    func detailNamesOtherCopy() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let other = try bench.box.makeApp("Figma", id: "com.figma.Desktop", in: bench.box.root.appending(path: "Elsewhere"))
        let model = bench.model(installedCopies: { $0 == "com.figma.Desktop" ? [app.url, other.url] : [] })
        await model.reload()

        await model.showDetail(of: app)

        let detail = try #require(model.detail)
        #expect(detail.items.map(\.kind) == [.app])
        #expect(detail.offer == .otherCopies([other.url]))
        #expect(detail.protection == nil)
    }

    @Test("a second copy in the scanned folders is named too")
    func detailNamesScannedCopy() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let copy = try bench.box.makeApp("Figma Copy", id: "com.figma.Desktop", in: bench.box.userApplications)
        let model = bench.model()
        await model.reload()
        await model.showDetail(of: app)
        guard case .otherCopies(let places) = model.detail?.offer else {
            Issue.record("expected the other copy to be named")
            return
        }
        #expect(places.map(\.lastPathComponent) == [copy.url.lastPathComponent])
    }

    @Test("a lookup that cannot answer leaves only the bundle and hides the leftovers")
    func unknownLookup() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        try bench.box.makeFolder("Caches/us.zoom.xos")
        try HistoryStore(file: bench.historyFile).save([
            bench.box.appRecord("Zoom", id: "us.zoom.xos"),
        ])
        let answering = bench.model()
        answering.loadHistory()
        await answering.reload()
        #expect(answering.leftovers.map(\.name) == ["Zoom"])

        let model = bench.model(installedCopies: { _ in nil })
        model.loadHistory()
        await model.reload()
        await model.showDetail(of: app)

        #expect(model.leftovers.isEmpty)
        #expect(model.detail?.protection == .lookupFailed)
        #expect(model.detail?.selection.isEmpty == true)
        #expect(model.detail?.offer == .unknown)
        #expect(model.detail?.items.map(\.kind) == [.app])
    }

    @Test("an answer of Launch Services is a list, none, or no answer")
    func launchServicesAnswer() {
        let app = URL(filePath: "/Applications/Figma.app")
        let notFound = Int(kLSApplicationNotFoundErr)
        #expect(AppEnvironment.launchServicesAnswer(found: [app], errorDomain: nil, errorCode: nil) == [app])
        #expect(AppEnvironment.launchServicesAnswer(found: [], errorDomain: nil, errorCode: nil) == [])
        #expect(AppEnvironment.launchServicesAnswer(found: nil, errorDomain: NSOSStatusErrorDomain, errorCode: notFound) == [])
        // Everything else is no answer.
        #expect(AppEnvironment.launchServicesAnswer(found: nil, errorDomain: NSOSStatusErrorDomain, errorCode: -50) == nil)
        #expect(AppEnvironment.launchServicesAnswer(found: nil, errorDomain: NSCocoaErrorDomain, errorCode: notFound) == nil)
        #expect(AppEnvironment.launchServicesAnswer(found: nil, errorDomain: nil, errorCode: nil) == nil)

        // The real database, read only. What it says differs per machine; it must say
        // "none" or "no answer" for an app that cannot exist.
        let real = AppEnvironment.launchServicesCopies("io.github.sherinbloemendaal.winnow.tests.no-such-app")
        #expect(real == nil || real == [])
    }

    @Test("the live environment reads services, bundles and all processes")
    func liveEnvironment() throws {
        let live = AppEnvironment.live
        let services = live.roots.serviceFolders.map(\.path)
        let bundles = live.roots.bundleFolders.map(\.path)
        #expect(services.contains("/Library/LaunchDaemons"))
        #expect(services.contains("/Library/LaunchAgents"))
        #expect(services.contains { $0.hasSuffix("/Library/LaunchAgents") && $0 != "/Library/LaunchAgents" })
        for place in ["SystemExtensions", "DriverExtensions", "CoreMediaIO/Plug-Ins/DAL", "Audio/Plug-Ins/CLAP", "Audio/MIDI Drivers",
                      "Spotlight", "Security/SecurityAgentPlugins", "Printers", "ColorPickers", "Mail/Bundles", "PreferencePanes"] {
            #expect(bundles.contains("/Library/\(place)"), "\(place)")
            #expect(bundles.contains { $0.hasSuffix("/Library/\(place)") && $0 != "/Library/\(place)" }, "\(place) in the home folder")
        }
        #expect(live.roots.volumesFolder.path == "/Volumes")
        // The running snapshot includes this test process, which is no app.
        let own = try #require(ProcessPaths.systemPath(getpid()))
        let real = try #require(realpath(own, nil))
        defer { free(real) }
        #expect(live.running().programPaths.contains(String(cString: real)))
    }

    @Test("undo only reaches removals of this session, not older ones from the history")
    func undoOnlyThisSession() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let first = bench.model()
        await first.reload()
        await bench.remove(app, with: first)
        #expect(first.canUndo)

        // The app starts again: the removal is in the history and still in the trash.
        let second = bench.model()
        second.loadHistory()
        await second.reload()

        let record = try #require(second.history.first)
        #expect(second.canPutBack(record))
        #expect(!second.canUndo)
        #expect(second.undo() == nil)
        #expect(!bench.box.exists(app.url))
        // History's own Put Back still works for it.
        await second.putBack([record])?.value
        #expect(bench.box.exists(app.url))
    }

    @Test("every switch has its default written down, confirmation off and confetti on")
    func registeredDefaults() {
        #expect(AppSettings.registeredDefaults["confirmBeforeRemoving"] == false)
        #expect(AppSettings.registeredDefaults["showConfetti"] == true)
        #expect(AppSettings.registeredDefaults["showAppleApps"] == false)
        let settings = AppSettings(storage: MemoryStorage())
        #expect(!settings.confirmBeforeRemoving)
        #expect(settings.showConfetti)
        #expect(!settings.showAppleApps)

        let storage = MemoryStorage()
        AppSettings(storage: storage).confirmBeforeRemoving = true
        #expect(AppSettings(storage: storage).confirmBeforeRemoving)
    }

    @Test("an app opened before the first scan is done waits for the scan")
    func openBeforeScanWaits() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        // A second copy: once the scan knows it, the shared files may not be offered.
        try bench.box.makeApp("Figma Copy", id: "com.figma.Desktop", in: bench.box.userApplications)
        let model = bench.model()

        #expect(model.open([app.url]))
        #expect(model.detail == nil)

        await model.reload()

        let detail = try #require(model.detail)
        #expect(detail.app.url == app.url)
        #expect(!detail.isLoading)
        #expect(detail.items.map(\.kind) == [.app])
    }

    @Test("a second copy elsewhere on the Mac keeps the Library files out of the detail")
    func copyElsewhere() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let other = try bench.box.makeApp("Figma", id: "com.figma.Desktop", in: bench.box.root.appending(path: "Elsewhere"))
        let model = bench.model(installedCopies: { $0 == "com.figma.Desktop" ? [other.url] : [] })
        await model.reload()

        await model.showDetail(of: app)

        #expect(model.detail?.items.map(\.kind) == [.app])
    }

    @Test("the first scan shows the loader, and no count shows until the scan behind it is done")
    func firstScanLoads() async throws {
        let bench = try Bench()
        _ = try bench.figma()
        // Reading when an app was last used holds the scan of the apps.
        let hold = Hold()
        hold.arm()
        let model = bench.model(lastUsed: { _ in
            hold.pass()
            return nil
        })
        #expect(!model.hasScanned)
        #expect(!model.isScanning)
        #expect(model.canRefresh)

        let scan = try #require(model.refresh())
        // The state is on before the scan task starts, so a second press does nothing.
        #expect(model.isScanning)
        #expect(!model.canRefresh)
        #expect(model.refresh() == nil)
        try await hold.waitUntilHolding()

        // The first scan is a load, not a refresh: the lists show the loader, the sidebar no counts.
        #expect(!model.hasScanned)
        #expect(!model.isRefreshing)
        #expect(!model.hasScannedLeftovers)
        for screen in Screen.allCases {
            #expect(model.badge(for: screen) == nil)
        }

        hold.open()
        await scan.value

        #expect(model.hasScanned)
        #expect(model.hasScannedLeftovers)
        #expect(!model.isScanning)
        #expect(!model.isRefreshing)
        #expect(model.canRefresh)
        #expect(model.badge(for: .allApps) == 1)
        #expect(model.badge(for: .unusedApps) != nil)
        #expect(model.badge(for: .leftovers) == 0)
        #expect(model.badge(for: .history) == nil)
        // The large apps are counted once every app has its size.
        var waited = 0
        while !model.hasMeasured, waited < 2000 {
            try await Task.sleep(for: .milliseconds(5))
            waited += 1
        }
        #expect(model.hasMeasured)
        #expect(model.badge(for: .largeApps) == 0)
    }

    @Test("a refresh shows it runs, keeps the list, the search and what is checked, then ends")
    func refreshKeepsChoices() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let hold = Hold()
        let model = bench.model(lastUsed: { _ in
            hold.pass()
            return nil
        })
        await model.reload()
        await model.showDetail(of: app)
        let detail = try #require(model.detail)
        let cache = try #require(detail.items.first { $0.kind == .caches }).url
        let prefs = try #require(detail.items.first { $0.kind == .preferences }).url
        detail.selection.remove(cache)
        model.search = "fig"
        // Meanwhile the preferences go and a log folder comes.
        try FileManager.default.moveItem(at: prefs, to: bench.box.root.appending(path: "gone.plist"))
        let logs = try bench.box.makeFolder("Logs/com.figma.Desktop")

        hold.arm()
        let scan = try #require(model.refresh())
        try await hold.waitUntilHolding()

        // A refresh of a screen with content: the toolbar shows it, the list stays.
        #expect(model.isScanning)
        #expect(model.isRefreshing)
        #expect(!model.canRefresh)
        #expect(model.refresh() == nil)
        #expect(model.apps.map(\.name) == ["Figma"])
        #expect(model.badge(for: .allApps) == 1)

        hold.open()
        await scan.value

        #expect(!model.isScanning)
        #expect(!model.isRefreshing)
        #expect(model.canRefresh)
        #expect(model.search == "fig")
        #expect(model.detail === detail)
        #expect(!detail.items.contains { $0.url == prefs })
        // The cache the user unchecked stays unchecked, the part that went leaves the
        // selection, and the new part is checked as when the app was opened.
        #expect(Set(detail.selectedItems.map(\.kind)) == [.app, .logs])
        #expect(detail.selectedItems.first { $0.kind == .logs }?.url.lastPathComponent == logs.lastPathComponent)
    }

    @Test("a refresh closes the detail of an app that is no longer on the disk")
    func refreshClosesGoneApp() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let model = bench.model()
        await model.reload()
        await model.showDetail(of: app)
        try FileManager.default.moveItem(at: app.url, to: bench.box.root.appending(path: "Figma moved.app"))

        await model.refresh()?.value

        #expect(model.detail == nil)
        #expect(model.apps.isEmpty)
    }

    @Test("no refresh while a removal runs or waits for the user's yes")
    func refreshBlockedWhileWorking() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let gate = GateTrash(folder: bench.box.trashFolder, stopBefore: 2)
        let model = bench.model(trash: gate)
        await model.reload()

        model.settings.confirmBeforeRemoving = true
        await model.showDetail(of: app)
        #expect(model.moveToTrash() == nil)
        let request = try #require(model.pending)
        #expect(!model.canRefresh)
        #expect(model.refresh() == nil)

        let removal = model.remove(request)
        var waited = 0
        while !gate.isWaiting, waited < 2000 {
            try await Task.sleep(for: .milliseconds(5))
            waited += 1
        }
        try #require(gate.isWaiting, "the removal never reached its second item")

        #expect(model.isWorking)
        #expect(!model.canRefresh)
        #expect(model.refresh() == nil)
        #expect(model.becameActive() == nil)
        #expect(!model.isScanning)

        gate.open()
        await removal.value

        #expect(!model.isWorking)
        #expect(!model.isScanning)
        #expect(model.canRefresh)
    }

    @Test("a scan that ends while a removal waits for the user's yes leaves the parts it asks about alone")
    func scanLeavesPendingRemovalAlone() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let hold = Hold()
        let model = bench.model(lastUsed: { _ in
            hold.pass()
            return nil
        })
        await model.reload()
        model.settings.confirmBeforeRemoving = true
        await model.showDetail(of: app)
        let detail = try #require(model.detail)
        let asked = detail.selectedItems.map(\.url)

        hold.arm()
        let scan = try #require(model.refresh())
        try await hold.waitUntilHolding()
        #expect(model.moveToTrash() == nil)
        #expect(model.pending != nil)
        try bench.box.makeFolder("Logs/com.figma.Desktop")
        hold.open()
        await scan.value

        #expect(detail.selectedItems.map(\.url) == asked)
        #expect(!detail.items.contains { $0.kind == .logs })
    }
}
