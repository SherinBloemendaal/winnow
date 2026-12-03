import Foundation
import Testing
@testable import WinnowKit
import WinnowTestSupport

/// Names of app groups: a team id and `group.` in front of the identifier.
@Suite("Group names")
struct GroupNameTests {
    @Test("a team id and the group prefix are taken off, in either order", arguments: [
        ("J6S6Q257EK.group.ch.protonvpn.mac", "ch.protonvpn.mac"),
        ("group.J6S6Q257EK.ch.protonvpn.mac", "ch.protonvpn.mac"),
        ("UBF8T346G9.group.com.microsoft.shared", "com.microsoft.shared"),
        ("group.us.zoom.xos", "us.zoom.xos"),
        ("T8RA8NE3B7.us.zoom.xos", "us.zoom.xos"),
        // A team id of letters only.
        ("ABCDEFGHIJ.group.us.zoom.xos", "us.zoom.xos"),
        ("us.zoom.xos", "us.zoom.xos"),
        // Nine characters are no team id.
        ("T8RA8NE3B.us.zoom.xos", "T8RA8NE3B.us.zoom.xos"),
    ])
    func stripping(name: String, identifier: String) {
        #expect(BundleID.strippingGroupPrefixes(name) == identifier)
    }

    @Test("a group container with a team id and the group prefix belongs to its installed app", arguments: [
        "Group Containers/J6S6Q257EK.group.ch.protonvpn.mac",
        "Group Containers/group.J6S6Q257EK.ch.protonvpn.mac",
    ])
    func teamGroupOfInstalledApp(path: String) throws {
        let box = try Sandbox()
        let app = try box.makeApp("Proton VPN", id: "ch.protonvpn.mac")
        try box.makeFolder(path)
        let context = box.context(apps: [app])
        #expect(box.names(RelatedItemFinder(roots: box.roots).items(for: app, context: context)) == [path])
    }

    @Test("identifiers of macOS", arguments: [
        ("com.apple.notes", true), ("groups.com.apple.podcasts", true), ("net.vendor.com.apple.helper", true),
        ("systemgroup.vendor.shared", true), ("org.cups.printingprefs", true), ("is.workflow.shortcuts", true),
        ("com.applesauce.app", false), ("com.figma.desktop", false),
    ])
    func systemOwned(id: String, expected: Bool) {
        #expect(BundleID.isSystemOwned(id) == expected)
    }
}

/// Copies of an app and apps with a longer identifier that the scan of the application
/// folders cannot see.
@Suite("Apps outside the scanned folders")
struct ElsewhereTests {
    @Test("when another copy of the app exists anywhere, only the bundle is offered")
    func copyElsewhere() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        let cache = try box.makeFolder("Caches/com.figma.Desktop")
        let other = try box.makeApp("Figma", id: "com.figma.Desktop", in: box.root.appending(path: "Elsewhere")).url
        let alone = box.context(apps: [app], installedCopies: { $0 == "com.figma.Desktop" ? [app.url] : [] })
        let twice = box.context(apps: [app], installedCopies: { $0 == "com.figma.Desktop" ? [app.url, other] : [] })
        let finder = RelatedItemFinder(roots: box.roots)

        // The lookup naming the app itself is no second copy.
        #expect(finder.items(for: app, context: alone).count == 2)
        #expect(finder.items(for: app, context: twice).map(\.kind) == [.app])
        let item = RelatedItem(url: cache, kind: .caches, size: 1)
        #expect(SafetyPolicy(roots: box.roots, context: twice).violation(item, of: app) == .notOwnedByApp)
        let outcome = box.engine.remove([item], of: app, name: app.name, bundleID: app.bundleID, context: twice)
        #expect(outcome.record == nil)
        #expect(box.exists(cache))
    }

    @Test("one bundle listed twice under different spellings of its path is one copy")
    func sameBundleTwice() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        try box.makeFolder("Caches/com.figma.Desktop")
        var again = app
        again.url = URL(filePath: app.url.path + "/")
        var dotted = app
        dotted.url = box.applications.appending(path: "../Applications/Figma.app")
        let context = box.context(apps: [app, again, dotted])

        #expect(context.copies["com.figma.desktop"]?.count == 1)
        #expect(RelatedItemFinder(roots: box.roots).items(for: app, context: context).count == 2)
    }

    @Test("an app elsewhere with a longer identifier keeps its files")
    func longerIdentifierElsewhere() throws {
        let box = try Sandbox()
        let chrome = try box.makeApp("Chrome", id: "com.google.Chrome")
        try box.makeFolder("Caches/com.google.Chrome")
        try box.makeFolder("Caches/com.google.Chrome.helper")
        try box.makeFolder("Caches/com.google.Chrome.canary")
        let shipIt = try box.makeFolder("Caches/com.google.Chrome.canary.ShipIt")
        let canary = URL(filePath: "/Volumes/Work/Chrome Canary.app")
        let context = box.context(apps: [chrome], installedCopies: { $0 == "com.google.Chrome.canary" ? [canary] : [] })

        let items = RelatedItemFinder(roots: box.roots).items(for: chrome, context: context)
        #expect(box.names(items) == ["Caches/com.google.Chrome", "Caches/com.google.Chrome.helper"])
        #expect(SafetyPolicy(roots: box.roots, context: context).violation(RelatedItem(url: shipIt, kind: .caches, size: 1), of: chrome) == .notOwnedByApp)
    }

    @Test("for an Apple app only the bundle is ever offered")
    func appleApp() throws {
        let box = try Sandbox()
        let pages = try box.makeApp("Pages", id: "com.apple.iWork.Pages")
        let container = try box.makeFolder("Containers/com.apple.iWork.Pages")
        let context = box.context(apps: [pages])

        #expect(RelatedItemFinder(roots: box.roots).items(for: pages, context: context).map(\.kind) == [.app])
        #expect(SafetyPolicy(roots: box.roots, context: context).violation(RelatedItem(url: container, kind: .containers, size: 1), of: pages) == .notOwnedByApp)
        // The bundle itself can still go.
        #expect(SafetyPolicy(roots: box.roots, context: context).violation(RelatedItem(url: pages.url, kind: .app, size: 1), of: pages) == nil)
    }

    @Test("an app whose identifier also exists under the system folder is refused")
    func identifierUnderSystem() throws {
        let box = try Sandbox()
        let copy = try box.makeApp("Chess", id: "com.apple.Chess")
        let builtIn = try box.makeApp("Chess", id: "com.apple.Chess", in: box.system.appending(path: "Applications"))
        let context = box.context(apps: [copy], installedCopies: { $0 == "com.apple.Chess" ? [copy.url, builtIn.url] : [] })

        #expect(SafetyPolicy(roots: box.roots, context: context).protection(of: copy) == .systemLocation)
        let outcome = box.engine.remove([RelatedItem(url: copy.url, kind: .app, size: 1)], of: copy, name: "Chess", bundleID: copy.bundleID, context: context)
        #expect(outcome.record == nil)
        #expect(box.exists(copy.url))
    }
}
