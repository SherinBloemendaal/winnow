import Foundation
import Testing
@testable import WinnowKit
import WinnowTestSupport

/// macOS refusing to let Winnow move an app's bundle that this user may move: what macOS
/// does to an app without App Management.
@Suite("A bundle that macOS does not let Winnow move")
struct PermissionDeniedTests {
    private func figma(_ box: Sandbox) throws -> (app: InstalledApp, items: [RelatedItem]) {
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        try box.makeFolder("Caches/com.figma.Desktop")
        try box.makeFile("Preferences/com.figma.Desktop.plist")
        try box.makeFolder("Logs/com.figma.Desktop")
        return (app, RelatedItemFinder(roots: box.roots).items(for: app, context: box.context(apps: [app])))
    }

    /// The errors macOS gives for a move it does not allow.
    static let denials: [NSError] = [
        NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM)),
        NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES)),
        CocoaError(.fileWriteNoPermission) as NSError,
        NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM)),
        ]),
    ]

    @Test("a permission error on the bundle is a denial, and the Library items never move", arguments: denials)
    func deniedBundle(error: NSError) throws {
        let box = try Sandbox()
        let (app, items) = try figma(box)
        let engine = box.engine(trash: BundleRefusingTrash(folder: box.trashFolder, error: error))

        let outcome = engine.remove(items, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app]))

        #expect(outcome.record == nil)
        #expect(outcome.failures.map(\.reason) == [.permissionDenied, .skipped, .skipped, .skipped])
        for item in items { #expect(box.exists(item.url)) }
    }

    @Test("another error on the bundle keeps the system's message")
    func otherBundleError() throws {
        let box = try Sandbox()
        let (app, items) = try figma(box)
        let error = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        let engine = box.engine(trash: BundleRefusingTrash(folder: box.trashFolder, error: error))

        let outcome = engine.remove(items, of: app, name: app.name, bundleID: app.bundleID, context: box.context(apps: [app]))

        #expect(outcome.record == nil)
        #expect(outcome.failures.map(\.reason) == [.trashFailed(error.localizedDescription), .skipped, .skipped, .skipped])
        for item in items { #expect(box.exists(item.url)) }
    }

    @Test("only permission errors count as a denial")
    func classification() {
        for error in Self.denials { #expect(RemovalEngine.isPermissionDenied(error)) }
        #expect(!RemovalEngine.isPermissionDenied(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))))
        #expect(!RemovalEngine.isPermissionDenied(CocoaError(.fileNoSuchFile)))
        #expect(!RemovalEngine.isPermissionDenied(CocoaError(.fileReadNoPermission)))
        #expect(!RemovalEngine.isPermissionDenied(NSError(domain: NSOSStatusErrorDomain, code: Int(EPERM))))
    }
}
