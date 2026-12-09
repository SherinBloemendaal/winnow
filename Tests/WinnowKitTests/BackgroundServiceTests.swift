import Foundation
import Testing
@testable import WinnowKit
import WinnowTestSupport

@Suite("The app being open or only its background services running")
struct RunStateTests {
    @Test("the app itself open refuses, from the snapshot and from the read right before the bundle moves")
    func mainAppOpenRefuses() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        // Open when the removal was asked for.
        let launchd = box.launchd(running: service)
        launchd.open(app.url)
        let context = box.context(apps: [app], running: launchd.snapshot())
        #expect(SafetyPolicy(roots: box.roots, context: context).protection(of: app) == .running)
        #expect(SafetyPolicy(roots: box.roots, context: context).runState(of: app) == .open)
        let outcome = box.engine(launchd: launchd).remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: context)
        #expect(outcome.record == nil)
        #expect(outcome.failures.map(\.reason) == Array(repeating: .refused(.appIsProtected(.running)), count: 3))
        #expect(launchd.stopped.isEmpty)

        // Opened after the removal was asked for: the read right before the bundle moves sees it.
        let later = FakeLaunchd()
        later.open(app.url)
        let asked = box.context(apps: [app])
        let second = box.engine(launchd: later).remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: asked)
        #expect(second.record == nil)
        #expect(second.failures.map(\.reason) == Array(repeating: .refused(.appIsProtected(.running)), count: 3))
        #expect(later.stopped.isEmpty)
        for item in service.items { #expect(box.exists(item.url)) }
    }

    @Test("only a background agent from inside the bundle does not refuse, and exactly its label is stopped")
    func backgroundAgentIsStopped() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let launchd = box.launchd(running: service)
        let context = box.context(apps: [app], running: launchd.snapshot())
        let policy = SafetyPolicy(roots: box.roots, context: context)
        #expect(policy.protection(of: app) == nil)
        #expect(policy.runState(of: app) == .backgroundOnly)

        let outcome = box.engine(launchd: launchd).remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(launchd.stopped == ["com.figma.Desktop.agent"])
        #expect(outcome.failures.isEmpty)
        #expect(outcome.record?.items.count == 3)
        #expect(outcome.stoppedServices == ["com.figma.Desktop.agent"])
        #expect(!box.exists(app.url))
    }

    @Test("nothing is stopped when nothing runs from inside the bundle")
    func nothingRunningStopsNothing() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let launchd = FakeLaunchd()
        let outcome = box.engine(launchd: launchd).remove(service.items, of: service.app, name: "Figma", bundleID: "com.figma.Desktop", context: box.context(apps: [service.app]))
        #expect(launchd.stopped.isEmpty)
        #expect(outcome.record?.stoppedServices == [])
        #expect(outcome.record?.items.count == 3)
    }

    @Test("a label whose program lies outside the bundle is never stopped")
    func programOutsideBundle() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let outside = try box.makeProgram("outside-tool")
        let agents = app.url.appending(path: "Contents/Library/LaunchAgents")
        // Inside the bundle, but the program is somewhere else.
        try box.writePlist(["Label": "com.figma.Desktop.absolute", "Program": outside.path], to: agents.appending(path: "absolute.plist"))
        // A link inside the bundle that leads out of it.
        try FileManager.default.createSymbolicLink(at: agents.appending(path: "linked"), withDestinationURL: outside)
        try box.writePlist(["Label": "com.figma.Desktop.linked", "BundleProgram": "Contents/Library/LaunchAgents/linked"], to: agents.appending(path: "linked.plist"))
        // One program inside and one outside: not all inside, so not taken.
        try box.writePlist(
            ["Label": "com.figma.Desktop.mixed", "BundleProgram": "Contents/Library/LaunchAgents/com.figma.Desktop.agent", "ProgramArguments": [outside.path]],
            to: agents.appending(path: "mixed.plist")
        )
        // Climbing out with dots.
        try box.writePlist(["Label": "com.figma.Desktop.climb", "BundleProgram": "../../outside-tool"], to: agents.appending(path: "climb.plist"))
        // The app's own launch agent in the user's Library, whose program is elsewhere.
        let userAgent = try box.makeFile(
            "LaunchAgents/com.figma.Desktop.updater.plist",
            contents: box.service(program: outside.path, label: "com.figma.Desktop.updater")
        )
        let items = RelatedItemFinder(roots: box.roots).items(for: app, context: box.context(apps: [app]))
        #expect(items.contains { $0.url.lastPathComponent == userAgent.lastPathComponent })
        let launchd = box.launchd(running: service)
        for label in ["com.figma.Desktop.absolute", "com.figma.Desktop.linked", "com.figma.Desktop.mixed", "com.figma.Desktop.climb", "com.figma.Desktop.updater"] {
            launchd.load(label, program: outside)
        }

        let context = box.context(apps: [app], running: launchd.snapshot())
        let labels = ServiceLabels.labels(of: app, agents: [userAgent], policy: SafetyPolicy(roots: box.roots, context: context))
        #expect(labels == ["com.figma.Desktop.agent"])
        let outcome = box.engine(launchd: launchd).remove(items, of: app, name: app.name, bundleID: app.bundleID, context: context)
        #expect(launchd.stopped == ["com.figma.Desktop.agent"])
        #expect(outcome.record != nil)
    }

    @Test("a launch agent of the app in the user's Library whose program is inside the bundle is stopped")
    func userAgentInsideBundle() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let program = try #require(service.agents.first?.program)
        let userAgent = try box.makeFile(
            "LaunchAgents/com.figma.Desktop.login.plist",
            contents: box.service(program: program.path, label: "com.figma.Desktop.login")
        )
        let context = box.context(apps: [app])
        let labels = ServiceLabels.labels(of: app, agents: [userAgent], policy: SafetyPolicy(roots: box.roots, context: context))
        #expect(labels == ["com.figma.Desktop.agent", "com.figma.Desktop.login"])
        // Not among the items being removed: not read.
        #expect(ServiceLabels.labels(of: app, agents: [], policy: SafetyPolicy(roots: box.roots, context: context)) == ["com.figma.Desktop.agent"])
    }

    @Test("launch daemons inside the bundle, macOS, Winnow, protected apps, other apps and unusable labels are never taken")
    func excludedLabels() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let contents = app.url.appending(path: "Contents/Library")
        let program = "Contents/Library/LaunchAgents/com.figma.Desktop.agent"
        try box.writePlist(["Label": "com.figma.Desktop.daemon", "BundleProgram": program], to: contents.appending(path: "LaunchDaemons/com.figma.Desktop.daemon.plist"))
        for label in ["com.apple.Safari.agent", "io.github.sherinbloemendaal.winnow.agent", "com.acme.kept", "gui/501/com.other", "bad label", ".hidden",
                      "com.other.app.agent", "com.running.app", "com.figma.Desktop.helper"] {
            try box.writePlist(["Label": label, "BundleProgram": program], to: contents.appending(path: "LaunchAgents/\(UUID().uuidString).plist"))
        }
        // Another installed app and another running app: their labels are theirs. The app's
        // own longer identifier stays its own.
        let other = try box.makeApp("Other", id: "com.other.app")
        let context = box.context(apps: [app, other], running: RunningSnapshot(bundleIDs: ["com.running.app"]), protectedBundleIDs: ["com.acme.kept"])
        let labels = ServiceLabels.labels(of: app, agents: [], policy: SafetyPolicy(roots: box.roots, context: context))
        #expect(Set(labels) == ["com.figma.Desktop.agent", "com.figma.Desktop.helper"])
    }

    @Test("after stopping, a program of a stopped job that still runs refuses the removal and nothing moves")
    func stillRunningAfterStop() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let launchd = box.launchd(running: service)
        // The job's own program, which the stop does not end.
        launchd.keepRunning(try #require(service.agents.first?.program))
        let context = box.context(apps: [app], running: launchd.snapshot())

        let outcome = box.engine(launchd: launchd, stopWait: 0.3).remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(launchd.stopped == ["com.figma.Desktop.agent"])
        #expect(outcome.record == nil)
        #expect(outcome.stoppedServices == ["com.figma.Desktop.agent"])
        #expect(outcome.failures.map(\.reason) == Array(repeating: .refused(.appIsProtected(.servicesStillRunning)), count: 3))
        for item in service.items { #expect(box.exists(item.url)) }
    }

    @Test(
        "something running from inside the bundle that no stopped job starts refuses before anything stops",
        arguments: ["app extension", "command line tool", "root daemon", "unselected user agent"]
    )
    func uncoveredRefusesFirst(kind: String) throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let launchd = box.launchd(running: service)
        var items = service.items
        let program: URL
        switch kind {
        case "app extension":
            program = app.url.appending(path: "Contents/PlugIns/Share.appex/Contents/MacOS/Share")
            launchd.keepRunning(program)
        case "command line tool":
            // Started from Terminal: no job at all.
            program = app.url.appending(path: "Contents/Resources/figma-cli")
            launchd.keepRunning(program)
        case "root daemon":
            // A system job: never among the labels Winnow stops.
            program = app.url.appending(path: "Contents/Library/LaunchDaemons/com.figma.Desktop.daemon")
            try box.writePlist(
                ["Label": "com.figma.Desktop.daemon", "BundleProgram": "Contents/Library/LaunchDaemons/com.figma.Desktop.daemon"],
                to: app.url.appending(path: "Contents/Library/LaunchDaemons/com.figma.Desktop.daemon.plist")
            )
            launchd.keepRunning(program)
        default:
            // The app's agent in the user's Library, kept by the user: it stays, so it is not
            // stopped, and its program runs from inside the bundle.
            program = app.url.appending(path: "Contents/Resources/login-helper")
            let plist = try box.makeFile(
                "LaunchAgents/com.figma.Desktop.login.plist",
                contents: box.service(program: program.path, label: "com.figma.Desktop.login")
            )
            launchd.load("com.figma.Desktop.login", program: program)
            items = RelatedItemFinder(roots: box.roots).items(for: app, context: box.context(apps: [app]))
                .filter { $0.url != plist }
        }
        try FileManager.default.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh".utf8).write(to: program)
        let context = box.context(apps: [app], running: launchd.snapshot())
        let inside = String(program.path.dropFirst(app.url.path.count + 1))

        let outcome = box.engine(launchd: launchd).remove(items, of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(launchd.stopped.isEmpty)
        #expect(outcome.record == nil)
        #expect(outcome.failures.map(\.reason) == Array(repeating: .refused(.appIsProtected(.unstoppablePrograms([inside]))), count: items.count))
        for item in items { #expect(box.exists(item.url)) }
    }

    @Test("a bundle this user cannot move refuses before anything stops, and nothing moves")
    func immovableBundle() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let launchd = box.launchd(running: service)
        let context = box.context(apps: [app], running: launchd.snapshot())

        let outcome = box.engine(launchd: launchd, trash: ImmovableTrash()).remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(launchd.stopped.isEmpty)
        #expect(outcome.stoppedServices.isEmpty)
        #expect(outcome.failures.map(\.reason) == Array(repeating: .refused(.appIsProtected(.needsAdministrator)), count: 3))
        for item in service.items { #expect(box.exists(item.url)) }
        // The real check reads permissions: a folder without write permission cannot move.
        let locked = box.root.appending(path: "Locked/Thing.app")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        #expect(box.trash.canMove(locked))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        #expect(!box.trash.canMove(locked))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
    }

    @Test("when the move fails after services were stopped, the outcome still names them")
    func moveFailsAfterStop() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let launchd = box.launchd(running: service)
        let context = box.context(apps: [app], running: launchd.snapshot())

        let outcome = box.engine(launchd: launchd, trash: RefusingTrash()).remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(launchd.stopped == ["com.figma.Desktop.agent"])
        #expect(outcome.record == nil)
        #expect(outcome.stoppedServices == ["com.figma.Desktop.agent"])
        #expect(box.exists(app.url))
    }

    @Test("a label whose stop failed is still reported, one that was not loaded is not")
    func failedStopIsReported() throws {
        let box = try Sandbox()
        let service = try box.serviceApp(labels: ["com.figma.Desktop.agent", "com.figma.Desktop.respawn"])
        let app = service.app
        let launchd = box.launchd(running: service)
        launchd.failStopping("com.figma.Desktop.respawn")
        let context = box.context(apps: [app], running: launchd.snapshot())
        let outcome = box.engine(launchd: launchd).remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: context)
        #expect(outcome.record?.stoppedServices == ["com.figma.Desktop.agent", "com.figma.Desktop.respawn"])
    }

    @Test("a loaded job that does not run right now is stopped too before the bundle moves")
    func idleJobIsStopped() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let launchd = FakeLaunchd()
        launchd.load("com.figma.Desktop.agent", program: try #require(service.agents.first?.program), running: false)
        let context = box.context(apps: [app], running: launchd.snapshot())
        #expect(SafetyPolicy(roots: box.roots, context: context).runState(of: app) == .notRunning)

        let outcome = box.engine(launchd: launchd).remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(launchd.stopped == ["com.figma.Desktop.agent"])
        #expect(outcome.record?.stoppedServices == ["com.figma.Desktop.agent"])
    }

    @Test("the bundle moves only after nothing ran for the whole quiet window")
    func quietWindow() throws {
        let box = try Sandbox()
        let program = try #require(try box.serviceApp().agents.first?.program)
        let app = try #require(box.scanner.app(at: box.applications.appending(path: "Figma.app")))
        let items = RelatedItemFinder(roots: box.roots).items(for: app, context: box.context(apps: [app]))

        // Ends a few reads after the stop: the removal waits for it, then goes on.
        let slow = FakeLaunchd()
        slow.load("com.figma.Desktop.agent", program: program)
        slow.keepRunning(program, reads: 4)
        let waited = box.engine(launchd: slow, stopWait: 2, quietWindow: 0.2)
            .remove(items, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app]))
        #expect(waited.failures.isEmpty)
        #expect(!box.exists(app.url))
    }

    @Test("a job that launchd starts again right after the first quiet read refuses the removal")
    func respawnAfterQuietRead() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let program = try #require(service.agents.first?.program)
        let launchd = box.launchd(running: service)
        // Read 1 plans, read 2 is quiet, from read 3 on it runs again.
        launchd.keepRunning(program, afterReads: 2)

        let outcome = box.engine(launchd: launchd, stopWait: 0.5, quietWindow: 0.2)
            .remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app]))

        #expect(outcome.record == nil)
        #expect(outcome.failures.first?.reason == .refused(.appIsProtected(.servicesStillRunning)))
        for item in service.items { #expect(box.exists(item.url)) }
    }

    @Test("the app opening during the wait refuses the removal")
    func opensDuringWait() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let launchd = box.launchd(running: service)
        launchd.open(app.url, afterReads: 2)

        let outcome = box.engine(launchd: launchd, stopWait: 1, quietWindow: 0.3)
            .remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app]))

        #expect(launchd.stopped == ["com.figma.Desktop.agent"])
        #expect(outcome.record == nil)
        #expect(outcome.failures.first?.reason == .refused(.appIsProtected(.running)))
        for item in service.items { #expect(box.exists(item.url)) }
    }

    @Test("a label the bundle claims whose loaded job runs a program elsewhere is never stopped", arguments: ["another app", "system", "home bin"])
    func loadedProgramElsewhere(place: String) throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let elsewhere: URL
        switch place {
        case "another app":
            let other = try box.makeApp("Other", id: "com.other.app")
            elsewhere = other.url.appending(path: "Contents/MacOS/Other")
        case "system":
            elsewhere = box.system.appending(path: "Library/CoreServices/agent")
        default:
            elsewhere = box.home.appending(path: "bin/agent")
        }
        try FileManager.default.createDirectory(at: elsewhere.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh".utf8).write(to: elsewhere)
        // The bundle's plist claims the label; launchd runs something else under it.
        let launchd = FakeLaunchd()
        launchd.load("com.figma.Desktop.agent", program: elsewhere)
        let context = box.context(apps: [app], running: launchd.snapshot())

        let outcome = box.engine(launchd: launchd).remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(launchd.stopped.isEmpty)
        #expect(outcome.record?.stoppedServices == [])
        #expect(outcome.record?.items.count == 3)
    }

    @Test("with two copies only the job whose loaded program is in the copy being removed is stopped")
    func twoCopies() throws {
        let box = try Sandbox()
        let first = try box.serviceApp()
        let firstProgram = try #require(first.agents.first?.program)
        // A second copy elsewhere with the same agent.
        let second = try box.makeApp("Figma", id: "com.figma.Desktop", in: box.userApplications)
        let folder = second.url.appending(path: "Contents/Library/LaunchAgents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("#!/bin/sh".utf8).write(to: folder.appending(path: "com.figma.Desktop.agent"))
        try box.writePlist(
            ["Label": "com.figma.Desktop.agent", "BundleProgram": "Contents/Library/LaunchAgents/com.figma.Desktop.agent"],
            to: folder.appending(path: "com.figma.Desktop.agent.plist")
        )
        let launchd = FakeLaunchd()
        launchd.load("com.figma.Desktop.agent", program: firstProgram)
        let context = box.context(apps: [first.app, second], running: launchd.snapshot())
        let engine = box.engine(launchd: launchd)

        let other = engine.remove([RelatedItem(url: second.url, kind: .app, size: 1)], of: second, name: "Figma", bundleID: "com.figma.Desktop", context: context)
        #expect(launchd.stopped.isEmpty)
        #expect(other.record?.stoppedServices == [])
        #expect(!box.exists(second.url))

        let own = engine.remove([RelatedItem(url: first.app.url, kind: .app, size: 1)], of: first.app, name: "Figma", bundleID: "com.figma.Desktop", context: context)
        #expect(launchd.stopped == ["com.figma.Desktop.agent"])
        #expect(own.record?.stoppedServices == ["com.figma.Desktop.agent"])
    }

    @Test("a refused removal stops nothing and moves nothing", arguments: ["protected", "bundle refused", "bundle not removed"])
    func refusedStopsNothing(reason: String) throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let launchd = box.launchd(running: service)
        var items = service.items
        var context = box.context(apps: [app], running: launchd.snapshot())
        var expected: Protection?
        switch reason {
        case "protected":
            context = box.context(apps: [app], running: launchd.snapshot(), protectedURLs: [app.url])
            expected = .userProtected
        case "bundle refused":
            // A bundle item that is not this app's bundle: it fails its own check.
            let other = try box.makeApp("Other", id: "com.other.app")
            items = items.filter { $0.kind != .app } + [RelatedItem(url: other.url, kind: .app, size: 1)]
        default:
            // Only Library files while the services run: they still use them.
            items = items.filter { $0.kind != .app }
            expected = .servicesRunning
        }

        let outcome = box.engine(launchd: launchd).remove(items, of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(launchd.stopped.isEmpty)
        #expect(outcome.stoppedServices.isEmpty)
        #expect(outcome.record == nil)
        for item in items { #expect(box.exists(item.url)) }
        if let expected {
            #expect(outcome.failures.map(\.reason) == Array(repeating: .refused(.appIsProtected(expected)), count: items.count))
        }
    }

    @Test("services are stopped after every other check and before the bundle moves")
    func stopOrder() throws {
        let box = try Sandbox()
        let service = try box.serviceApp(labels: ["com.figma.Desktop.agent", "com.figma.Desktop.respawn"])
        let app = service.app
        let log = EventLog()
        let launchd = box.launchd(running: service, log: log)
        let context = box.context(apps: [app], running: launchd.snapshot())
        let trash = LoggingTrash(inner: box.trash, log: log)

        let outcome = box.engine(launchd: launchd, trash: trash).remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(outcome.failures.isEmpty)
        #expect(log.events == [
            "stop com.figma.Desktop.agent",
            "stop com.figma.Desktop.respawn",
            "trash Figma.app",
            "trash com.figma.Desktop",
            "trash com.figma.Desktop.plist",
        ])
    }

    @Test("the history record lists the stopped labels, and older records without them still load")
    func recordListsLabels() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let launchd = box.launchd(running: service)
        let context = box.context(apps: [app], running: launchd.snapshot())
        let record = try #require(box.engine(launchd: launchd).remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: context).record)
        #expect(record.stoppedServices == ["com.figma.Desktop.agent"])

        let store = HistoryStore(file: box.root.appending(path: "history.json"))
        try store.save([record])
        #expect(try store.load().records.first?.stoppedServices == ["com.figma.Desktop.agent"])

        let old = Data(#"[{"id":"\#(UUID().uuidString)","date":"2026-01-01T00:00:00Z","name":"Old","bundleID":"com.old.app","items":[]}]"#.utf8)
        try old.write(to: store.file)
        #expect(try store.load().records.first?.stoppedServices == [])
    }

    @Test("put back does not call the stopper")
    func putBackDoesNotStop() throws {
        let box = try Sandbox()
        let service = try box.serviceApp()
        let app = service.app
        let launchd = box.launchd(running: service)
        let context = box.context(apps: [app], running: launchd.snapshot())
        let engine = box.engine(launchd: launchd)
        let record = try #require(engine.remove(service.items, of: app, name: app.name, bundleID: app.bundleID, context: context).record)
        #expect(launchd.stopped.count == 1)

        let back = engine.putBack(record)

        #expect(back.restored.count == 3)
        #expect(launchd.stopped.count == 1)
        #expect(box.exists(app.url))
    }

    @Test("the identifiers of login item helpers in the bundle are found, links out of it are not")
    func loginItems() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        let loginItems = app.url.appending(path: "Contents/Library/LoginItems")
        try box.writeInfo(of: loginItems.appending(path: "Figma Helper.app"), name: "Figma Helper", id: "com.figma.Desktop.helper")
        let elsewhere = try box.makeApp("Elsewhere", id: "com.elsewhere.app", in: box.root)
        try FileManager.default.createSymbolicLink(at: loginItems.appending(path: "Linked.app"), withDestinationURL: elsewhere.url)

        let labels = ServiceLabels.labels(of: app, agents: [], policy: SafetyPolicy(roots: box.roots, context: box.context(apps: [app])))

        #expect(labels == ["com.figma.Desktop.helper"])
    }

    @Test("a Teams-like bundle with an agent and a respawn agent yields both labels")
    func teamsLayout() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Microsoft Teams", id: "com.microsoft.teams2")
        let folder = app.url.appending(path: "Contents/Library/LaunchAgents")
        let launchd = FakeLaunchd()
        for label in ["com.microsoft.teams2.agent", "com.microsoft.teams2.respawn"] {
            let program = folder.appending(path: label)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("#!/bin/sh".utf8).write(to: program)
            try box.writePlist(
                ["Label": label, "BundleProgram": "Contents/Library/LaunchAgents/\(label)", "KeepAlive": true, "RunAtLoad": true,
                 "SpawnConstraint": ["team-identifier": "UBF8T346G9"]],
                to: folder.appending(path: "\(label).plist")
            )
            launchd.load(label, program: program)
        }
        let context = box.context(apps: [app], running: launchd.snapshot())
        let policy = SafetyPolicy(roots: box.roots, context: context)
        #expect(ServiceLabels.labels(of: app, agents: [], policy: policy) == ["com.microsoft.teams2.agent", "com.microsoft.teams2.respawn"])
        #expect(policy.protection(of: app) == nil)

        let outcome = box.engine(launchd: launchd).remove([RelatedItem(url: app.url, kind: .app, size: 1)], of: app, name: app.name, bundleID: app.bundleID, context: context)

        #expect(launchd.stopped == ["com.microsoft.teams2.agent", "com.microsoft.teams2.respawn"])
        #expect(outcome.record?.stoppedServices == ["com.microsoft.teams2.agent", "com.microsoft.teams2.respawn"])
        #expect(!box.exists(app.url))
    }
}

@Suite("Parts that need an administrator")
struct AdminPartTests {
    @Test("system-level parts are listed by exact names, never offered and never moved")
    func listedNeverMoved() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        try box.makeFolder("Caches/com.figma.Desktop")
        let mac = box.macLibrary
        let daemon = mac.appending(path: "LaunchDaemons/com.figma.Desktop.updater.plist")
        let agent = mac.appending(path: "LaunchAgents/com.figma.Desktop.plist")
        let tool = mac.appending(path: "PrivilegedHelperTools/com.figma.Desktop.helper")
        let driver = mac.appending(path: "Audio/Plug-Ins/HAL/FigmaAudio.driver")
        try box.writePlist(["Label": "com.figma.Desktop.updater"], to: daemon)
        try box.writePlist(["Label": "com.figma.Desktop"], to: agent)
        try Data("tool".utf8).write(to: tool)
        try box.writePlist(["CFBundleIdentifier": "com.figma.Desktop.audio"], to: driver.appending(path: "Contents/Info.plist"))
        // Not built from the identifier, a driver of someone else, and a link.
        try box.writePlist(["Label": "x"], to: mac.appending(path: "LaunchDaemons/com.figma.DesktopOther.plist"))
        try box.writePlist(["Label": "x"], to: mac.appending(path: "LaunchDaemons/com.figma.plist"))
        try box.writePlist(["CFBundleIdentifier": "com.other.audio"], to: mac.appending(path: "Audio/Plug-Ins/HAL/Other.driver/Contents/Info.plist"))
        try FileManager.default.createSymbolicLink(at: mac.appending(path: "PrivilegedHelperTools/com.figma.Desktop.link"), withDestinationURL: tool)
        let context = box.context(apps: [app])

        let parts = AdminPartFinder(roots: box.roots).parts(for: app, context: context)

        #expect(Set(parts.map(\.url.lastPathComponent)) == ["com.figma.Desktop.updater.plist", "com.figma.Desktop.plist", "com.figma.Desktop.helper", "FigmaAudio.driver"])
        #expect(parts.first { $0.url.lastPathComponent == "FigmaAudio.driver" }?.kind == .audioDriver)
        // Never among what can be removed.
        let items = RelatedItemFinder(roots: box.roots).items(for: app, context: context)
        #expect(!items.contains { item in parts.contains { $0.url == item.url } })
        let outcome = box.engine.remove(items, of: app, name: app.name, bundleID: app.bundleID, context: context)
        #expect(outcome.failures.isEmpty)
        for part in parts { #expect(box.exists(part.url)) }
        // Asked for directly, the removal refuses them.
        let direct = box.engine.remove(parts.map { RelatedItem(url: $0.url, kind: .launchAgents, size: 1) }, of: nil, name: nil, bundleID: nil, context: context)
        #expect(direct.record == nil)
        for part in parts { #expect(box.exists(part.url)) }
    }

    @Test("an Apple app or an app without a usable identifier lists none")
    func appleAndUnusable() throws {
        let box = try Sandbox()
        let safari = try box.makeApp("Safari", id: "com.apple.Safari")
        let plain = try box.makeApp("Plain", id: nil)
        try box.writePlist(["Label": "com.apple.Safari.agent"], to: box.macLibrary.appending(path: "LaunchDaemons/com.apple.Safari.agent.plist"))
        let finder = AdminPartFinder(roots: box.roots)
        #expect(finder.parts(for: safari, context: box.context(apps: [safari])).isEmpty)
        #expect(finder.parts(for: plain, context: box.context(apps: [plain])).isEmpty)
    }

    @Test("a longer identifier of another installed app takes the name")
    func longerIdentifierWins() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        let beta = try box.makeApp("Figma Beta", id: "com.figma.Desktop.beta")
        try box.writePlist(["Label": "x"], to: box.macLibrary.appending(path: "LaunchDaemons/com.figma.Desktop.beta.updater.plist"))
        let context = box.context(apps: [app, beta])
        #expect(AdminPartFinder(roots: box.roots).parts(for: app, context: context).isEmpty)
        #expect(AdminPartFinder(roots: box.roots).parts(for: beta, context: context).count == 1)
    }
}

@Suite("Jobs registered through ServiceManagement")
struct ServiceManagementJobTests {
    private static let label = "com.microsoft.teams2.agent"
    private static let identifier = "Contents/Library/LaunchAgents/com.microsoft.teams2.agent"

    /// Teams as it is laid out: its agent inside the bundle, named by `BundleProgram`.
    private func teams(_ box: Sandbox, in folder: URL? = nil) throws -> (app: InstalledApp, program: URL) {
        let app = try box.makeApp("Microsoft Teams", id: "com.microsoft.teams2", in: folder)
        let program = app.url.appending(path: Self.identifier)
        try FileManager.default.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh".utf8).write(to: program)
        try box.writePlist(["Label": Self.label, "BundleProgram": Self.identifier], to: program.appendingPathExtension("plist"))
        return (app, program)
    }

    private func remove(_ app: InstalledApp, _ box: Sandbox, launchd: FakeLaunchd, context: SafetyContext) -> RemovalOutcome {
        box.engine(launchd: launchd).remove([RelatedItem(url: app.url, kind: .app, size: 1)], of: app, name: app.name, bundleID: app.bundleID, context: context)
    }

    @Test("a running job whose process runs a program inside the bundle is stopped")
    func pidInsideBundle() throws {
        let box = try Sandbox()
        let (app, program) = try teams(box)
        let launchd = FakeLaunchd()
        launchd.loadSubmitted(Self.label, identifier: Self.identifier, parent: "com.microsoft.teams2", running: program)
        let context = box.context(apps: [app], running: launchd.snapshot())
        #expect(SafetyPolicy(roots: box.roots, context: context).runState(of: app) == .backgroundOnly)

        let outcome = remove(app, box, launchd: launchd, context: context)

        #expect(launchd.stopped == [Self.label])
        #expect(outcome.record?.stoppedServices == [Self.label])
        #expect(!box.exists(app.url))
    }

    @Test("a running job whose process runs the program of another copy is not stopped")
    func pidInAnotherCopy() throws {
        let box = try Sandbox()
        let (app, _) = try teams(box)
        let (copy, copyProgram) = try teams(box, in: box.userApplications)
        let launchd = FakeLaunchd()
        launchd.loadSubmitted(Self.label, identifier: Self.identifier, parent: "com.microsoft.teams2", running: copyProgram)
        let context = box.context(apps: [app, copy], running: launchd.snapshot())

        let outcome = remove(app, box, launchd: launchd, context: context)

        #expect(launchd.stopped.isEmpty)
        #expect(outcome.record?.stoppedServices == [])
        #expect(!box.exists(app.url))
        #expect(box.exists(copyProgram))
    }

    @Test("a job that does not run, registered by this app, with one copy known, is stopped when the bundle moves")
    func idleJobOneCopy() throws {
        let box = try Sandbox()
        let (app, _) = try teams(box)
        let launchd = FakeLaunchd()
        launchd.loadSubmitted(Self.label, identifier: Self.identifier, parent: "COM.microsoft.Teams2")
        let context = box.context(apps: [app], running: launchd.snapshot())
        #expect(SafetyPolicy(roots: box.roots, context: context).runState(of: app) == .notRunning)

        let outcome = remove(app, box, launchd: launchd, context: context)

        #expect(launchd.stopped == [Self.label])
        #expect(outcome.record?.stoppedServices == [Self.label])
        #expect(!box.exists(app.url))
    }

    @Test(
        "a job that does not run is not stopped when the copy it belongs to cannot be told, or it is not this app's",
        arguments: ["second copy scanned", "second copy elsewhere", "lookup unknown", "other parent", "missing program"]
    )
    func idleJobNotStopped(reason: String) throws {
        let box = try Sandbox()
        let (app, program) = try teams(box)
        var apps = [app]
        var parent = "com.microsoft.teams2"
        var installedCopies: @Sendable (String) -> [URL]? = { _ in [] }
        switch reason {
        case "second copy scanned":
            apps.append(try teams(box, in: box.userApplications).app)
        case "second copy elsewhere":
            let elsewhere = try teams(box, in: box.root.appending(path: "Elsewhere")).app.url
            installedCopies = { _ in [elsewhere] }
        case "lookup unknown":
            installedCopies = { _ in nil }
        case "other parent":
            parent = "com.microsoft.teams"
        default:
            _ = try box.trash.trash(program)
        }
        let launchd = FakeLaunchd()
        launchd.loadSubmitted(Self.label, identifier: Self.identifier, parent: parent)
        let context = box.context(apps: apps, installedCopies: installedCopies)
        let policy = SafetyPolicy(roots: box.roots, context: context)
        let bundle = try #require(Paths.real(app.url))

        let plan = StopPlan(
            candidates: [Self.label], app: app, bundle: bundle, running: launchd.snapshot(),
            services: launchd, policy: policy, programOfPID: launchd.programOfPID
        )

        #expect(plan.labels.isEmpty)
        #expect(launchd.stopped.isEmpty)
    }
}
