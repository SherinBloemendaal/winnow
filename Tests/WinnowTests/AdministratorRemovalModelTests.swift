import Foundation
import Testing
@testable import Winnow
@testable import WinnowKit
import WinnowTestSupport

@Suite("An app that belongs to the system in the app", .timeLimit(.minutes(1)))
struct AdministratorRemovalModelTests {
    @Test("the detail says macOS asks for a password, the question too, and History marks the removal")
    func movedWithAdministrator() async throws {
        let bench = try Bench()
        let service = try bench.box.serviceApp()
        let launchd = bench.box.launchd(running: service)
        let privileged = bench.box.privilegedTrash
        let model = bench.model(trash: ImmovableTrash(inner: bench.box.trash), privileged: privileged, launchd: launchd)
        await model.reload()
        await model.showDetail(of: service.app)
        let detail = try #require(model.detail)
        #expect(detail.protection == nil)
        #expect(detail.needsAdministrator)
        #expect(detail.selection.count == 3)

        model.settings.confirmBeforeRemoving = true
        model.moveToTrash()
        let request = try #require(model.pending)
        #expect(request.message.contains(L("macOS asks for an administrator password to move \("Figma") to the Trash.")))
        #expect(privileged.trashed.isEmpty)

        await model.remove(request).value

        #expect(privileged.trashed.map(\.lastPathComponent) == ["Figma.app"])
        #expect(!bench.box.exists(service.app.url))
        #expect(model.notice == nil)
        let record = try #require(model.history.first)
        #expect(record.movedWithAdministrator)
        #expect(record.stoppedServices == ["com.figma.Desktop.agent"])
        #expect(try bench.savedHistory().first?.movedWithAdministrator == true)

        // Put back goes through the administrator as well.
        await model.putBack([record])?.value
        #expect(bench.box.exists(service.app.url))
        #expect(privileged.putBack.count == 1)
    }

    @Test("an app this user may move: no notice, and the question says nothing of a password")
    func movableApp() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let model = bench.model()
        await model.reload()
        await model.showDetail(of: app)
        #expect(model.detail?.needsAdministrator == false)
        model.settings.confirmBeforeRemoving = true
        model.moveToTrash()
        let request = try #require(model.pending)
        #expect(!request.message.contains(L("macOS asks for an administrator password to move \("Figma") to the Trash.")))
    }

    @Test(
        "a cancelled prompt or a denied permission: the notice says so, the stopped services are recorded, nothing moved",
        arguments: [PrivilegedMoveError.cancelled, .notPermitted]
    )
    func refused(_ refusal: PrivilegedMoveError) async throws {
        let bench = try Bench()
        let service = try bench.box.serviceApp()
        let launchd = bench.box.launchd(running: service)
        let privileged = FakePrivilegedTrash(folder: bench.box.trashFolder, trash: .refuses(refusal))
        let model = bench.model(trash: ImmovableTrash(inner: bench.box.trash), privileged: privileged, launchd: launchd)
        await model.reload()
        await model.showDetail(of: service.app)

        await model.moveToTrash()?.value

        #expect(launchd.stopped == ["com.figma.Desktop.agent"])
        for item in service.items { #expect(bench.box.exists(item.url)) }
        #expect(model.removed == nil)
        let note = try #require(model.history.first)
        #expect(note.items.isEmpty)
        #expect(note.stoppedServices == ["com.figma.Desktop.agent"])
        let message = try #require(model.notice?.message)
        let sentence = refusal == .cancelled
            ? L("macOS did not move \("Figma"): the administrator prompt was cancelled.")
            : L("macOS did not move \("Figma"): Winnow may not ask Finder. Allow it in System Settings, Privacy & Security, Automation.")
        #expect(message.hasPrefix(sentence))
        #expect(message.contains(L("Left alone, because the app itself could not be moved.")))
        #expect(message.contains(L("Background services stay stopped until you open \("Figma") again or log in again.")))
    }

    @Test("a bundle that macOS moved but that is not in the Trash: the notice says so and nothing is recorded for it")
    func movedButNotFound() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let elsewhere = bench.box.root.appending(path: "Elsewhere/Figma.app")
        let privileged = FakePrivilegedTrash(folder: bench.box.trashFolder, trash: .movesThenFails(elsewhere, .failed("Finder did not answer in time.")))
        let model = bench.model(trash: ImmovableTrash(inner: bench.box.trash), privileged: privileged)
        await model.reload()
        await model.showDetail(of: app)

        await model.moveToTrash()?.value

        #expect(model.history.isEmpty)
        #expect(model.removed == nil)
        let message = try #require(model.notice?.message)
        #expect(message.hasPrefix(L("macOS moved \("Figma"), but Winnow could not find it in the Trash.")))
        #expect(bench.box.exists(bench.box.library.appending(path: "Caches/com.figma.Desktop")))
    }
}
