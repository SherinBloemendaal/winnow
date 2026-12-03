import Foundation
import Testing
@testable import WinnowKit
import WinnowTestSupport

@Suite("What may never be removed")
struct SafetyTests {
    @Test("an ordinary app is removable")
    func ordinary() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        #expect(SafetyPolicy(roots: box.roots, context: box.context(apps: [app])).protection(of: app) == nil)
    }

    @Test("an app in a system folder is refused")
    func system() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Chess", id: "com.apple.Chess", in: box.system.appending(path: "Applications"))
        #expect(SafetyPolicy(roots: box.roots, context: box.context(apps: [app])).protection(of: app) == .systemLocation)
    }

    @Test("an app that is part of macOS is refused wherever it is")
    func appleProtected() throws {
        let box = try Sandbox()
        let safari = try box.makeApp("Safari", id: "com.apple.Safari")
        let pages = try box.makeApp("Pages", id: "com.apple.iWork.Pages")
        let policy = SafetyPolicy(roots: box.roots, context: box.context(apps: [safari, pages]))
        #expect(policy.protection(of: safari) == .appleProtected)
        // An Apple app that is not part of macOS can go.
        #expect(policy.protection(of: pages) == nil)
        #expect(pages.isApple)
    }

    @Test("Winnow itself is refused, by identifier and by path")
    func winnowItself() throws {
        let box = try Sandbox()
        let byID = try box.makeApp("Winnow", id: "io.github.sherinbloemendaal.winnow")
        let byPath = try box.makeApp("Renamed", id: "com.acme.renamed")
        let policy = SafetyPolicy(roots: box.roots, context: box.context(apps: [byID, byPath], selfURL: byPath.url))
        #expect(policy.protection(of: byID) == .winnowItself)
        #expect(policy.protection(of: byPath) == .winnowItself)
    }

    @Test("a running app is refused, by identifier and by path")
    func running() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        let other = try box.makeApp("Other", id: "com.acme.other")
        let byID = box.context(apps: [app], running: RunningSnapshot(bundleIDs: ["COM.figma.desktop"]))
        let byPath = box.context(apps: [app], running: RunningSnapshot(bundleURLs: [app.url]))
        #expect(SafetyPolicy(roots: box.roots, context: byID).protection(of: app) == .running)
        #expect(SafetyPolicy(roots: box.roots, context: byPath).protection(of: app) == .running)
        #expect(SafetyPolicy(roots: box.roots, context: byID).protection(of: other) == nil)
    }

    @Test("an app the user protected is refused, by identifier and by path")
    func userProtected() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        let byPath = box.context(apps: [app], protectedURLs: [app.url])
        let byID = box.context(apps: [app], protectedBundleIDs: ["com.figma.desktop"])
        #expect(SafetyPolicy(roots: box.roots, context: byPath).protection(of: app) == .userProtected)
        #expect(SafetyPolicy(roots: box.roots, context: byID).protection(of: app) == .userProtected)
    }

    @Test("a helper inside another app, a link and a plain folder are refused")
    func notRemovableThings() throws {
        let box = try Sandbox()
        let host = try box.makeApp("Host", id: "com.acme.host")
        let helper = try box.makeApp("Helper", id: "com.acme.host.helper", in: host.url.appending(path: "Contents/Library"))
        let policy = SafetyPolicy(roots: box.roots, context: box.context(apps: [host]))
        #expect(policy.protection(of: helper) == .insideAnotherApp)

        let link = box.applications.appending(path: "Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: host.url)
        let linked = InstalledApp(url: link, name: "Link", bundleID: "com.acme.link", version: nil, lastUsed: nil)
        #expect(policy.protection(of: linked) == .notAnApp)

        let folder = InstalledApp(url: box.applications, name: "Applications", bundleID: nil, version: nil, lastUsed: nil)
        #expect(policy.protection(of: folder) == .notAnApp)
    }

    @Test("for a protected app nothing is offered, not even its files in the Library")
    func protectedAppFiles() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        let cache = try box.makeFolder("Caches/com.figma.Desktop")
        let context = box.context(apps: [app], running: RunningSnapshot(bundleIDs: ["com.figma.Desktop"]))
        let policy = SafetyPolicy(roots: box.roots, context: context)

        #expect(policy.violation(RelatedItem(url: cache, kind: .caches, size: 1), of: app) == .appIsProtected(.running))
        #expect(policy.violation(RelatedItem(url: app.url, kind: .app, size: 1), of: app) == .appIsProtected(.running))
    }

    @Test("paths outside the bundle and the Library locations are refused")
    func outside() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        let other = try box.makeApp("Other", id: "com.acme.other")
        let policy = SafetyPolicy(roots: box.roots, context: box.context(apps: [app, other]))
        try box.makeFolder("Caches/com.figma.Desktop/inner")
        try box.makeFolder("Fonts/com.figma.Desktop")
        let documents = box.home.appending(path: "Documents/com.figma.Desktop")
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)

        let refused: [(URL, ItemKind)] = [
            (box.home, .caches),
            (box.library, .caches),
            (box.library.appending(path: "Caches"), .caches),
            (box.library.appending(path: "Caches/com.figma.Desktop/inner"), .caches),
            (box.library.appending(path: "Fonts/com.figma.Desktop"), .caches),
            (documents, .applicationSupport),
            (box.library.appending(path: "Caches/../Caches/com.figma.Desktop/.."), .caches),
            // The right folder under the wrong kind.
            (box.library.appending(path: "Caches/com.figma.Desktop"), .logs),
            // Another app's bundle passed off as this app's.
            (other.url, .app),
            (box.applications, .app),
        ]
        for (url, kind) in refused {
            #expect(policy.violation(RelatedItem(url: url, kind: kind, size: 1), of: app) == .outsideAllowedLocations, "\(url.path) as \(kind)")
        }
        // The same folder under its own kind is fine.
        #expect(policy.violation(RelatedItem(url: box.library.appending(path: "Caches/com.figma.Desktop"), kind: .caches, size: 1), of: app) == nil)
    }

    @Test("a file of another app is refused even inside a Library location")
    func otherAppsFile() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        let foreign = try box.makeFolder("Caches/com.other.app")
        let named = try box.makeFolder("Application Support/Figma")
        let policy = SafetyPolicy(roots: box.roots, context: box.context(apps: [app]))

        for url in [foreign, named] {
            #expect(policy.violation(RelatedItem(url: url, kind: url == foreign ? .caches : .applicationSupport, size: 1), of: app) == .notOwnedByApp)
        }
    }

    @Test("links and missing files are refused")
    func linksAndMissing() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        let policy = SafetyPolicy(roots: box.roots, context: box.context(apps: [app]))
        let outside = box.root.appending(path: "Outside")
        try FileManager.default.createDirectory(at: outside.appending(path: "com.figma.Desktop"), withIntermediateDirectories: true)

        try FileManager.default.createDirectory(at: box.library.appending(path: "Caches"), withIntermediateDirectories: true)
        let link = box.library.appending(path: "Caches/com.figma.Desktop")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside.appending(path: "com.figma.Desktop"))
        #expect(policy.violation(RelatedItem(url: link, kind: .caches, size: 1), of: app) == .symbolicLink)

        // A location that is itself a link: what looks like Library/Logs/<id> is really elsewhere.
        try FileManager.default.createSymbolicLink(at: box.library.appending(path: "Logs"), withDestinationURL: outside)
        #expect(policy.violation(RelatedItem(url: box.library.appending(path: "Logs/com.figma.Desktop"), kind: .logs, size: 1), of: app) == .outsideAllowedLocations)

        #expect(policy.violation(RelatedItem(url: box.library.appending(path: "WebKit/com.figma.Desktop"), kind: .webKit, size: 1), of: app) == .missing)
    }
}
