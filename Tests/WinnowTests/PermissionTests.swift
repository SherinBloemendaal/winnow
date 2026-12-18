import Foundation
import Testing
@testable import Winnow
@testable import WinnowKit
import WinnowTestSupport

@Suite("Permissions", .timeLimit(.minutes(1)))
struct PermissionTests {
    @Test("the sheet stays until both permissions are on: Continue does nothing before that")
    func sheetIsRequired() throws {
        let bench = try Bench()
        bench.access.fullDiskAccess = false
        let model = bench.model()
        #expect(model.isShowingPermissions)
        #expect(!model.hasAllPermissions)

        model.finishPermissions()
        #expect(model.isShowingPermissions)

        // Saying App Management is on only works after its page was opened.
        model.confirmAppManagement()
        #expect(!model.isGranted(.appManagement))
        model.openSettings(for: .appManagement)
        #expect(bench.access.opened == [Permission.appManagement.settingsURL])
        #expect(model.openedAppManagement)
        model.confirmAppManagement()
        #expect(model.isGranted(.appManagement))
        #expect(bench.storage.stored("confirmedAppManagement") as? Bool == true)
        model.finishPermissions()
        #expect(model.isShowingPermissions)

        // Full Disk Access is read again when Winnow becomes active, back from System Settings.
        model.openSettings(for: .fullDiskAccess)
        #expect(bench.access.opened.last == Permission.fullDiskAccess.settingsURL)
        bench.access.fullDiskAccess = true
        _ = model.becameActive()
        #expect(model.isGranted(.fullDiskAccess))
        #expect(model.hasAllPermissions)
        model.finishPermissions()
        #expect(!model.isShowingPermissions)

        // The next launch reads the same settings and shows no sheet.
        #expect(!bench.model().isShowingPermissions)
    }

    @Test("a permission turned off later brings the sheet back when Winnow becomes active")
    func sheetComesBack() throws {
        let bench = try Bench()
        bench.storage.store(true, "confirmedAppManagement")
        let model = bench.model()
        #expect(!model.isShowingPermissions)

        bench.access.fullDiskAccess = false
        _ = model.becameActive()
        #expect(model.isShowingPermissions)
        #expect(!model.isGranted(.fullDiskAccess))
    }

    @Test("each permission opens its own page of System Settings")
    func permissionPages() {
        #expect(Permission.allCases == [.appManagement, .fullDiskAccess])
        #expect(Permission.appManagement.settingsURL.absoluteString == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AppBundles")
        #expect(Permission.fullDiskAccess.settingsURL.absoluteString == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")
        #expect(Permission.appManagement.name == L("App Management"))
        #expect(Permission.appManagement.explanation == L("Lets Winnow move apps to the Trash. Without it, macOS stops Winnow when it removes an app."))
    }

    @Test("a bundle macOS did not let Winnow move: the notice points to App Management, and nothing else moved")
    func deniedBundleNotice() async throws {
        let bench = try Bench()
        bench.storage.store(true, "confirmedAppManagement")
        let app = try bench.figma()
        let trash = BundleRefusingTrash(folder: bench.box.trashFolder, error: CocoaError(.fileWriteNoPermission) as NSError)
        let model = bench.model(trash: trash)
        await model.reload()

        await bench.remove(app, with: model)

        let notice = try #require(model.notice)
        #expect(notice.permission == .appManagement)
        #expect(notice.message.contains(L("macOS did not let Winnow move \("Figma"). Allow Winnow under App Management in System Settings, Privacy & Security.")))
        #expect(bench.box.exists(app.url))
        #expect(bench.box.exists(bench.box.library.appending(path: "Caches/com.figma.Desktop")))
        #expect(bench.box.exists(bench.box.library.appending(path: "Preferences/com.figma.Desktop.plist")))
        #expect(model.history.isEmpty)
        #expect(model.removed == nil)

        // App Management is off after all: the user has to turn it on and say so again.
        #expect(!model.isGranted(.appManagement))
        #expect(!model.openedAppManagement)
        #expect(bench.storage.stored("confirmedAppManagement") as? Bool == false)
        _ = model.becameActive()
        #expect(model.isShowingPermissions)
    }

    @Test("another error on the bundle keeps the old message, without a way to System Settings")
    func otherBundleError() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let error = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        bench.storage.store(true, "confirmedAppManagement")
        let model = bench.model(trash: BundleRefusingTrash(folder: bench.box.trashFolder, error: error))
        await model.reload()

        await bench.remove(app, with: model)

        let notice = try #require(model.notice)
        #expect(notice.permission == nil)
        #expect(notice.message.contains("\(Format.path(app.url)): \(error.localizedDescription)"))
        #expect(!notice.message.contains(L("macOS did not let Winnow move \("Figma"). Allow Winnow under App Management in System Settings, Privacy & Security.")))
        #expect(bench.box.exists(app.url))
        #expect(model.isGranted(.appManagement))
    }

    @Test("a denial after the background services were stopped still records them and says so")
    func deniedAfterStop() async throws {
        let bench = try Bench()
        let service = try bench.box.serviceApp()
        let launchd = bench.box.launchd(running: service)
        let trash = BundleRefusingTrash(folder: bench.box.trashFolder, error: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM)))
        let model = bench.model(trash: trash, launchd: launchd)
        await model.reload()
        await model.showDetail(of: service.app)

        await model.moveToTrash()?.value

        #expect(launchd.stopped == ["com.figma.Desktop.agent"])
        for item in service.items { #expect(bench.box.exists(item.url)) }
        let note = try #require(model.history.first)
        #expect(note.items.isEmpty)
        #expect(note.stoppedServices == ["com.figma.Desktop.agent"])
        let notice = try #require(model.notice)
        #expect(notice.permission == .appManagement)
        #expect(notice.message.contains(L("Background services stay stopped until you open \("Figma") again or log in again.")))
    }
}
