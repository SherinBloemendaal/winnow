import Foundation
import Testing
@testable import Winnow
@testable import WinnowKit
import WinnowTestSupport

/// Records which apps were asked to quit, and lets them quit in the fake launchd.
final class QuitRecorder {
    var asked: [URL] = []
}

@Suite("Background services in the app", .timeLimit(.minutes(1)))
struct BackgroundServiceModelTests {
    @Test("only background services running: the detail does not refuse, the question names them, the record keeps the labels")
    func backgroundOnly() async throws {
        let bench = try Bench()
        let service = try bench.box.serviceApp()
        let launchd = bench.box.launchd(running: service)
        let model = bench.model(launchd: launchd)
        await model.reload()
        await model.showDetail(of: service.app)
        let detail = try #require(model.detail)
        #expect(detail.protection == nil)
        #expect(detail.runState == .backgroundOnly)
        #expect(detail.selection.count == 3)
        #expect(launchd.stopped.isEmpty)

        model.settings.confirmBeforeRemoving = true
        #expect(model.moveToTrash() == nil)
        let request = try #require(model.pending)
        #expect(request.message.contains(L("Winnow first stops the background services of \("Figma"). They stay stopped until you open \("Figma") again or log in again.")))
        // Nothing is stopped while the question waits.
        #expect(launchd.stopped.isEmpty)

        await model.remove(request).value

        #expect(launchd.stopped == ["com.figma.Desktop.agent"])
        #expect(!bench.box.exists(service.app.url))
        #expect(model.history.first?.stoppedServices == ["com.figma.Desktop.agent"])
        #expect(try bench.savedHistory().first?.stoppedServices == ["com.figma.Desktop.agent"])
    }

    @Test("the question says nothing of services when only Library files go")
    func questionWithoutBundle() async throws {
        let bench = try Bench()
        let service = try bench.box.serviceApp()
        let model = bench.model(launchd: bench.box.launchd(running: service))
        await model.reload()
        await model.showDetail(of: service.app)
        let detail = try #require(model.detail)
        detail.selection.remove(service.app.url)
        model.settings.confirmBeforeRemoving = true
        model.moveToTrash()
        let request = try #require(model.pending)
        #expect(!request.message.contains(L("Winnow first stops the background services of \("Figma"). They stay stopped until you open \("Figma") again or log in again.")))
    }

    @Test("the app itself open refuses; Quit asks it to quit and the state is read again")
    func quitOpenApp() async throws {
        let bench = try Bench()
        let service = try bench.box.serviceApp()
        let launchd = bench.box.launchd(running: service)
        launchd.open(service.app.url)
        let quits = QuitRecorder()
        let model = bench.model(launchd: launchd, quit: { app in
            quits.asked.append(app.url)
            launchd.close(app.url)
        })
        await model.reload()
        await model.showDetail(of: service.app)
        let detail = try #require(model.detail)
        #expect(detail.protection == .running)
        #expect(detail.selection.isEmpty)
        #expect(!model.canMoveToTrash)

        await model.quitOpenApp()?.value

        #expect(quits.asked == [service.app.url])
        #expect(model.detail === detail)
        #expect(detail.protection == nil)
        #expect(detail.runState == .backgroundOnly)
        // Nothing could be checked while it was open; now it starts as when it was opened.
        #expect(detail.selection.count == 3)
        #expect(launchd.stopped.isEmpty)
    }

    @Test("services that start after the detail opened are named in the question")
    func freshStateAtSubmit() async throws {
        let bench = try Bench()
        let service = try bench.box.serviceApp()
        let launchd = FakeLaunchd()
        let model = bench.model(launchd: launchd)
        await model.reload()
        await model.showDetail(of: service.app)
        let detail = try #require(model.detail)
        #expect(detail.runState == .notRunning)
        // The agent starts while the detail is open.
        for agent in service.agents { launchd.load(agent.label, program: agent.program) }

        model.settings.confirmBeforeRemoving = true
        model.moveToTrash()

        let request = try #require(model.pending)
        #expect(request.message.contains(L("Winnow first stops the background services of \("Figma"). They stay stopped until you open \("Figma") again or log in again.")))
        #expect(detail.runState == .backgroundOnly)
    }

    @Test("a move that fails after services were stopped leaves a record of them and says so")
    func moveFailsAfterStop() async throws {
        let bench = try Bench()
        let service = try bench.box.serviceApp()
        let launchd = bench.box.launchd(running: service)
        let model = bench.model(trash: RefusingTrash(), launchd: launchd)
        await model.reload()
        await model.showDetail(of: service.app)

        await model.moveToTrash()?.value

        #expect(launchd.stopped == ["com.figma.Desktop.agent"])
        #expect(bench.box.exists(service.app.url))
        #expect(model.removed == nil)
        let note = try #require(model.history.first)
        #expect(note.items.isEmpty)
        #expect(note.stoppedServices == ["com.figma.Desktop.agent"])
        #expect(try bench.savedHistory().first?.stoppedServices == ["com.figma.Desktop.agent"])
        #expect(!model.restorable.contains(note.id))
        #expect(model.notice?.message.contains(L("Background services stay stopped until you open \("Figma") again or log in again.")) == true)
    }

    @Test("Quit is offered only for the copy that is open, not for another copy with the same identifier")
    func quitOnlyThisCopy() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let elsewhere = bench.box.userApplications.appending(path: "Figma.app")
        let quits = QuitRecorder()
        let model = bench.model(running: RunningSnapshot(bundleIDs: ["com.figma.Desktop"], bundleURLs: [elsewhere]), quit: { quits.asked.append($0.url) })
        await model.reload()
        await model.showDetail(of: app)
        let detail = try #require(model.detail)
        #expect(detail.protection == .running)
        #expect(!detail.isOpenHere)

        #expect(model.quitOpenApp() == nil)
        #expect(quits.asked.isEmpty)
    }

    @Test("put back does not start or stop services")
    func putBackLeavesServices() async throws {
        let bench = try Bench()
        let service = try bench.box.serviceApp()
        let launchd = bench.box.launchd(running: service)
        let model = bench.model(launchd: launchd)
        await model.reload()
        await bench.remove(service.app, with: model)
        let record = try #require(model.history.first)
        #expect(launchd.stopped == ["com.figma.Desktop.agent"])

        await model.putBack([record])?.value

        #expect(bench.box.exists(service.app.url))
        #expect(launchd.stopped == ["com.figma.Desktop.agent"])
        #expect(launchd.snapshot().programPaths.isEmpty)
    }

    @Test("the detail lists the app's parts that need an administrator, and they stay")
    func adminParts() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let daemon = bench.box.macLibrary.appending(path: "LaunchDaemons/com.figma.Desktop.updater.plist")
        try bench.box.writePlist(["Label": "com.figma.Desktop.updater"], to: daemon)
        let model = bench.model()
        await model.reload()
        await model.showDetail(of: app)
        let detail = try #require(model.detail)
        #expect(detail.adminParts.map(\.url) == [daemon])
        #expect(!detail.items.contains { $0.url == daemon })

        await model.moveToTrash()?.value

        #expect(!bench.box.exists(app.url))
        #expect(bench.box.exists(daemon))
    }
}
