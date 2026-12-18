import Foundation
import Testing
@testable import Winnow
@testable import WinnowKit
import WinnowTestSupport

@Suite("Permissions", .timeLimit(.minutes(1)))
struct PermissionTests {
    @Test("the permissions sheet shows at the first launch, not after Continue, also not for a new model")
    func sheetOnce() throws {
        let bench = try Bench()
        let first = bench.model()
        #expect(first.isShowingPermissions)

        first.finishPermissions()
        #expect(!first.isShowingPermissions)
        #expect(bench.storage.stored("hasSeenPermissions") as? Bool == true)

        // The next launch reads the same settings.
        #expect(!bench.model().isShowingPermissions)
        // Settings of another user still get the sheet.
        #expect(try Bench().model().isShowingPermissions)
    }

    @Test("each permission opens its own page of System Settings, and only Full Disk Access can be read")
    func permissionPages() {
        #expect(Permission.allCases == [.appManagement, .fullDiskAccess])
        #expect(Permission.appManagement.settingsURL.absoluteString == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AppBundles")
        #expect(Permission.fullDiskAccess.settingsURL.absoluteString == "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")
        #expect(!Permission.appManagement.isStatusReadable)
        #expect(Permission.appManagement.isGranted == nil)
        #expect(Permission.fullDiskAccess.isStatusReadable)
        #expect(Permission.fullDiskAccess.isGranted != nil)
        #expect(Permission.appManagement.name == L("App Management"))
        #expect(Permission.appManagement.explanation == L("Lets Winnow move apps to the Trash. Without it, macOS stops Winnow when it removes an app."))
    }

    @Test("a bundle macOS did not let Winnow move: the notice points to App Management, and nothing else moved")
    func deniedBundleNotice() async throws {
        let bench = try Bench()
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
    }

    @Test("another error on the bundle keeps the old message, without a way to System Settings")
    func otherBundleError() async throws {
        let bench = try Bench()
        let app = try bench.figma()
        let error = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        let model = bench.model(trash: BundleRefusingTrash(folder: bench.box.trashFolder, error: error))
        await model.reload()

        await bench.remove(app, with: model)

        let notice = try #require(model.notice)
        #expect(notice.permission == nil)
        #expect(notice.message.contains("\(Format.path(app.url)): \(error.localizedDescription)"))
        #expect(!notice.message.contains(L("macOS did not let Winnow move \("Figma"). Allow Winnow under App Management in System Settings, Privacy & Security.")))
        #expect(bench.box.exists(app.url))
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
