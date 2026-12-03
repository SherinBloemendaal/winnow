import Foundation
import Testing
@testable import WinnowKit
import WinnowTestSupport

@Suite("Finding the parts of an app")
struct MatchingTests {
    static let id = "com.figma.Desktop"

    /// Every location, with the exact name the app's identifier gives there.
    static let exact: [(path: String, kind: ItemKind, isFile: Bool)] = [
        ("Application Support/com.figma.Desktop", .applicationSupport, false),
        ("Caches/com.figma.Desktop", .caches, false),
        ("Logs/com.figma.Desktop", .logs, false),
        ("Saved Application State/com.figma.Desktop.savedState", .savedState, false),
        ("Preferences/com.figma.Desktop.plist", .preferences, true),
        ("Preferences/ByHost/com.figma.Desktop.ABCDEF12-3456.plist", .preferences, true),
        ("LaunchAgents/com.figma.Desktop.plist", .launchAgents, true),
        ("Containers/com.figma.Desktop", .containers, false),
        ("Group Containers/group.com.figma.Desktop", .groupContainers, false),
        ("Group Containers/T8RA8NE3B7.com.figma.Desktop", .groupContainers, false),
        ("HTTPStorages/com.figma.Desktop", .httpStorages, false),
        ("HTTPStorages/com.figma.Desktop.binarycookies", .httpStorages, true),
        ("WebKit/com.figma.Desktop", .webKit, false),
        ("Cookies/com.figma.Desktop.binarycookies", .cookies, true),
        ("Application Scripts/com.figma.Desktop", .applicationScripts, false),
    ]

    private func make(_ box: Sandbox, _ path: String, isFile: Bool) throws {
        if isFile { try box.makeFile(path) } else { try box.makeFolder(path) }
    }

    @Test("the bundle and every Library location named after the identifier are found")
    func everyLocation() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: Self.id)
        for entry in Self.exact { try make(box, entry.path, isFile: entry.isFile) }

        let items = RelatedItemFinder(roots: box.roots).items(for: app, context: box.context(apps: [app]))

        #expect(items.first?.kind == .app)
        #expect(items.first?.url == app.url)
        #expect(box.names(items) == Set(Self.exact.map(\.path)))
        for entry in Self.exact {
            let item = try #require(items.first { $0.url.lastPathComponent == URL(filePath: entry.path).lastPathComponent && $0.kind == entry.kind })
            #expect(item.size > 0)
        }
    }

    @Test("the identifier is compared without regard to case")
    func caseInsensitive() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: Self.id)
        try box.makeFolder("Caches/COM.FIGMA.desktop")
        let items = RelatedItemFinder(roots: box.roots).items(for: app, context: box.context(apps: [app]))
        #expect(box.names(items) == ["Caches/COM.FIGMA.desktop"])
    }

    @Test("names that only look alike are never matched", arguments: [
        // The app's name, or a part of it.
        "Application Support/Figma",
        "Application Support/Figma Helper",
        "Caches/Figma",
        "Logs/Figma",
        "Preferences/Figma.plist",
        // The identifier as a part of a longer word.
        "Caches/com.figma.DesktopX",
        "Caches/xcom.figma.Desktop",
        "Caches/com.figma.Desktop-backup",
        "Caches/com.figma",
        "Preferences/com.figma.Desktopplist",
        "Preferences/com.figma.Desktop.plist.bak",
        "Saved Application State/com.figma.Desktop",
        "Saved Application State/com.figma.Desktop.helper.savedState",
        "Cookies/com.figma.Desktop",
        "Group Containers/group.com.figma",
        "Group Containers/T8RA8NE3B.com.figma.Desktop",
        // The longer form in a location that only knows the exact name.
        "Application Support/com.figma.Desktop.extra",
        "Logs/com.figma.Desktop.old",
        "WebKit/com.figma.Desktop.extra",
        "HTTPStorages/com.figma.Desktop.extra",
        // A place this app does not read at all.
        "Fonts/com.figma.Desktop",
        "com.figma.Desktop",
    ])
    func lookAlikes(path: String) throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: Self.id)
        try box.makeFolder(path)

        let items = RelatedItemFinder(roots: box.roots).items(for: app, context: box.context(apps: [app]))
        #expect(items.count == 1, "only the bundle should be found, not \(path)")
    }

    @Test("names that start with the identifier and a dot match where the location allows it", arguments: [
        "Caches/com.figma.Desktop.ShipIt",
        "Preferences/com.figma.Desktop.helper.plist",
        "LaunchAgents/com.figma.Desktop.agent.plist",
        "Containers/com.figma.Desktop.ShareExtension",
        "Application Scripts/com.figma.Desktop.ShareExtension",
        "Group Containers/group.com.figma.Desktop.shared",
    ])
    func prefixed(path: String) throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: Self.id)
        try box.makeFolder(path)

        let items = RelatedItemFinder(roots: box.roots).items(for: app, context: box.context(apps: [app]))
        #expect(box.names(items) == [path])
    }

    @Test("a short identifier never claims names that merely start with it")
    func shortIdentifier() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Vendor", id: "com.vendor")
        try box.makeFolder("Caches/com.vendor")
        try box.makeFolder("Caches/com.vendor.otherapp")
        try box.makeFile("Preferences/com.vendor.otherapp.plist")

        let items = RelatedItemFinder(roots: box.roots).items(for: app, context: box.context(apps: [app]))
        #expect(box.names(items) == ["Caches/com.vendor"])
    }

    @Test("an app does not take what belongs to an installed app with a longer identifier")
    func longerIdentifierWins() throws {
        let box = try Sandbox()
        let chrome = try box.makeApp("Chrome", id: "com.google.Chrome")
        let canary = try box.makeApp("Chrome Canary", id: "com.google.Chrome.canary")
        try box.makeFolder("Caches/com.google.Chrome")
        try box.makeFolder("Caches/com.google.Chrome.canary")
        try box.makeFolder("Caches/com.google.Chrome.canary.ShipIt")
        try box.makeFolder("Caches/com.google.Chrome.helper")
        let context = box.context(apps: [chrome, canary])
        let finder = RelatedItemFinder(roots: box.roots)

        #expect(box.names(finder.items(for: chrome, context: context)) == ["Caches/com.google.Chrome", "Caches/com.google.Chrome.helper"])
        #expect(box.names(finder.items(for: canary, context: context)) == ["Caches/com.google.Chrome.canary", "Caches/com.google.Chrome.canary.ShipIt"])
    }

    @Test("an app without a usable identifier only offers its bundle", arguments: [nil, "", "figma", "com..figma", "com.figma/../..", "com.fig ma.app"] as [String?])
    func unusableIdentifier(id: String?) throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: id)
        try box.makeFolder("Caches/figma")
        try box.makeFolder("Caches/Figma")
        if let id, !id.isEmpty, !id.contains("/") { try box.makeFolder("Caches/\(id)") }

        let items = RelatedItemFinder(roots: box.roots).items(for: app, context: box.context(apps: [app]))
        #expect(items.map(\.kind) == [.app])
    }

    @Test("two copies of one app share their files, so neither offers them")
    func twoCopies() throws {
        let box = try Sandbox()
        let first = try box.makeApp("Figma", id: Self.id)
        let second = try box.makeApp("Figma Copy", id: Self.id, in: box.userApplications)
        try box.makeFolder("Caches/com.figma.Desktop")
        let context = box.context(apps: [first, second])

        #expect(RelatedItemFinder(roots: box.roots).items(for: first, context: context).map(\.kind) == [.app])
        #expect(RelatedItemFinder(roots: box.roots).items(for: second, context: context).map(\.kind) == [.app])
    }

    @Test("links in the Library are never followed or offered")
    func links() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: Self.id)
        let outside = box.root.appending(path: "Outside")
        try FileManager.default.createDirectory(at: outside.appending(path: "com.figma.Desktop"), withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: outside.appending(path: "com.figma.Desktop/precious.txt"))

        // An entry that is a link to somewhere else.
        try FileManager.default.createDirectory(at: box.library.appending(path: "Caches"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: box.library.appending(path: "Caches/com.figma.Desktop"),
            withDestinationURL: outside.appending(path: "com.figma.Desktop")
        )
        // A whole location that is a link out of the Library.
        try FileManager.default.createSymbolicLink(at: box.library.appending(path: "Logs"), withDestinationURL: outside)

        let items = RelatedItemFinder(roots: box.roots).items(for: app, context: box.context(apps: [app]))
        #expect(items.map(\.kind) == [.app])
    }

    @Test("bundle identifier rules")
    func identifiers() {
        #expect(BundleID.isValid("com.figma"))
        #expect(BundleID.isValid("io.github.some-one.app_2"))
        #expect(!BundleID.isValid("figma"))
        #expect(!BundleID.isValid("com.figma."))
        #expect(!BundleID.isValid("com.fig*ma"))
        #expect(!BundleID.isSpecific("com.figma"))
        #expect(BundleID.isSpecific("com.figma.Desktop"))
        #expect(BundleID.looksLikeIdentifier("com.figma.desktop"))
        #expect(!BundleID.looksLikeIdentifier("1.2.3"))
        #expect(!BundleID.looksLikeIdentifier("my.backup"))
        #expect(!BundleID.looksLikeIdentifier("Some Folder.with.dots"))
    }
}
