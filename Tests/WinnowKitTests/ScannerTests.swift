import Foundation
import Testing
@testable import WinnowKit
import WinnowTestSupport

@Suite("Finding apps")
struct ScannerTests {
    @Test("apps are found at the top level and one subfolder down, not deeper")
    func depth() throws {
        let box = try Sandbox()
        try box.makeApp("Top", id: "com.acme.top")
        let utilities = box.applications.appending(path: "Utilities")
        try box.makeApp("Nested", id: "com.acme.nested", in: utilities)
        try box.makeApp("TooDeep", id: "com.acme.deep", in: utilities.appending(path: "More"))
        try box.makeApp("Mine", id: "com.acme.mine", in: box.userApplications)

        let names = Set(box.scanner.scan().map(\.name))
        #expect(names == ["Top", "Nested", "Mine"])
    }

    @Test("an app inside another app's bundle is not listed")
    func insideBundle() throws {
        let box = try Sandbox()
        let host = try box.makeApp("Host", id: "com.acme.host")
        try box.makeApp("Helper", id: "com.acme.host.helper", in: host.url.appending(path: "Contents"))

        #expect(box.scanner.scan().map(\.name) == ["Host"])
    }

    @Test("links and hidden entries in the application folder are skipped")
    func linksAndHidden() throws {
        let box = try Sandbox()
        let outside = box.root.appending(path: "Elsewhere")
        let real = try box.makeApp("Real", id: "com.acme.real", in: outside)
        try FileManager.default.createSymbolicLink(at: box.applications.appending(path: "Linked.app"), withDestinationURL: real.url)
        try FileManager.default.createSymbolicLink(at: box.applications.appending(path: "LinkedFolder"), withDestinationURL: outside)
        try box.makeApp(".Hidden", id: "com.acme.hidden")

        #expect(box.scanner.scan().isEmpty)
        #expect(box.scanner.app(at: box.applications.appending(path: "Linked.app")) == nil)
    }

    @Test("name, version, identifier and last use are read from the bundle")
    func reading() throws {
        let box = try Sandbox()
        try box.makeApp("Figma", id: "com.figma.Desktop", version: "125.3")
        let used = Date(timeIntervalSince1970: 1_700_000_000)
        let app = try #require(AppScanner(roots: box.roots, lastUsed: { _ in used }).scan().first)

        #expect(app.name == "Figma")
        #expect(app.version == "125.3")
        #expect(app.bundleID == "com.figma.Desktop")
        #expect(app.lastUsed == used)
        #expect(!app.isApple)
    }

    @Test("a folder named like an app but without a readable Info.plist is not an app")
    func folderNamedLikeApp() throws {
        let box = try Sandbox()
        let empty = box.applications.appending(path: "Empty.app")
        try FileManager.default.createDirectory(at: empty.appending(path: "Contents"), withIntermediateDirectories: true)
        let broken = box.applications.appending(path: "Broken.app")
        try FileManager.default.createDirectory(at: broken.appending(path: "Contents"), withIntermediateDirectories: true)
        try Data("not a plist".utf8).write(to: broken.appending(path: "Contents/Info.plist"))

        #expect(box.scanner.app(at: empty) == nil)
        #expect(box.scanner.app(at: broken) == nil)
        #expect(box.scanner.scan().isEmpty)
    }

    @Test("an iPhone app is read from the app inside its Wrapper folder")
    func wrappedApp() throws {
        let box = try Sandbox()
        let outer = box.applications.appending(path: "Phone.app")
        let inner = outer.appending(path: "Wrapper/Phone.app")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.acme.phone", "CFBundleName": "Phone"], format: .xml, options: 0)
            .write(to: inner.appending(path: "Info.plist"))

        #expect(box.scanner.app(at: outer)?.bundleID == "com.acme.phone")
    }

    @Test("a folder that is not an app bundle is not read as one")
    func notAnApp() throws {
        let box = try Sandbox()
        let folder = box.applications.appending(path: "Folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(box.scanner.app(at: folder) == nil)
        #expect(box.scanner.app(at: box.applications.appending(path: "Missing.app")) == nil)
    }

    @Test("size counts the files of a folder and never follows a link")
    func size() throws {
        let box = try Sandbox()
        let folder = try box.makeFolder("Caches/com.acme.app")
        try Data(repeating: 1, count: 100_000).write(to: folder.appending(path: "big.bin"))
        let outside = box.root.appending(path: "Huge")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 5_000_000).write(to: outside.appending(path: "huge.bin"))
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "link"), withDestinationURL: outside)

        let usage = DiskUsage.measure(folder)
        #expect(usage.files == 2)
        #expect(usage.bytes >= 100_000)
        #expect(usage.bytes < 1_000_000)
        #expect(DiskUsage.measure(folder.appending(path: "link")).bytes == 0)
    }
}

@Suite("Lists")
struct ListTests {
    private func app(_ name: String, size: Int64?, lastUsed: Date? = nil) -> InstalledApp {
        InstalledApp(url: URL(filePath: "/Applications/\(name).app"), name: name, bundleID: nil, version: nil, lastUsed: lastUsed, size: size)
    }

    @Test("sorting by size, name and last use")
    func sorting() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let apps = [
            app("Beta", size: 10, lastUsed: now),
            app("alpha", size: 30, lastUsed: now.addingTimeInterval(-86400 * 400)),
            app("Gamma", size: nil, lastUsed: nil),
        ]
        #expect(AppSort.size.sorted(apps).map(\.name) == ["alpha", "Beta", "Gamma"])
        #expect(AppSort.name.sorted(apps).map(\.name) == ["alpha", "Beta", "Gamma"])
        #expect(AppSort.lastUsed.sorted(apps).map(\.name) == ["alpha", "Beta", "Gamma"])
        #expect(AppSort.size.sorted([app("B", size: 5), app("A", size: 5)]).map(\.name) == ["A", "B"])
    }

    @Test("large apps and apps not used for a long time")
    func filters() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let calendar = Calendar(identifier: .gregorian)
        let sevenMonths = calendar.date(byAdding: .month, value: -7, to: now)
        let fiveMonths = calendar.date(byAdding: .month, value: -5, to: now)

        #expect(AppFilter.isLarge(app("A", size: 1_000_000_000), thresholdBytes: 1_000_000_000))
        #expect(!AppFilter.isLarge(app("A", size: 999_999_999), thresholdBytes: 1_000_000_000))
        #expect(!AppFilter.isLarge(app("A", size: nil), thresholdBytes: 1))

        #expect(AppFilter.isLongUnused(app("A", size: 1, lastUsed: sevenMonths), months: 6, now: now, calendar: calendar))
        #expect(!AppFilter.isLongUnused(app("A", size: 1, lastUsed: fiveMonths), months: 6, now: now, calendar: calendar))
        // An unknown date never counts as unused.
        #expect(!AppFilter.isLongUnused(app("A", size: 1, lastUsed: nil), months: 6, now: now, calendar: calendar))
    }

    @Test("search matches a part of the name, whatever the case")
    func search() {
        #expect(AppFilter.matches(app("Figma", size: 1), search: "fig"))
        #expect(AppFilter.matches(app("Figma", size: 1), search: "  "))
        #expect(!AppFilter.matches(app("Figma", size: 1), search: "sketch"))
    }
}
