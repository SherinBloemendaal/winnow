import Foundation
import Testing
@testable import WinnowKit
import WinnowTestSupport

/// Leftovers are only what remains of apps that were removed with Winnow itself.
@Suite("Leftovers of apps removed with Winnow")
struct LeftoverTests {
    static let figma = RemovedApp(bundleID: "com.figma.Desktop", name: "Figma")

    private func groups(_ box: Sandbox, _ context: SafetyContext) -> [LeftoverGroup] {
        LeftoverFinder(roots: box.roots).groups(context: context)
    }

    private func names(_ box: Sandbox, _ context: SafetyContext) -> Set<String> {
        box.names(groups(box, context).flatMap(\.items))
    }

    /// Asserts that the item is not offered and that the removal refuses it too.
    private func expectRefused(_ box: Sandbox, _ path: String, _ context: SafetyContext, as violation: SafetyViolation) throws {
        let kind = try #require(MatchRules.all.first { path.hasPrefix($0.directory + "/") }?.kind)
        let item = RelatedItem(url: box.library.appending(path: path), kind: kind, size: 1)
        #expect(SafetyPolicy(roots: box.roots, context: context).violation(item, of: nil) == violation)
        let outcome = box.engine.remove([item], of: nil, name: nil, bundleID: nil, context: context)
        #expect(outcome.record == nil)
        #expect(box.exists(item.url))
    }

    // MARK: - Only apps in the history

    @Test("a folder named after an app Winnow never removed is not listed, even when nothing owns it", arguments: [
        "Caches/com.gone.app",
        "Application Support/us.zoom.xos",
        "Preferences/com.getpostman.app.plist",
        "Containers/com.gone.app",
        "Saved Application State/com.gone.app.savedState",
        "Logs/com.figma.Desktopish",
        "Caches/com.figma.other",
    ])
    func neverRemovedWithWinnow(path: String) throws {
        let box = try Sandbox()
        try box.makeFolder(path)

        #expect(groups(box, box.context(apps: [])).isEmpty)
        // Another app in the history changes nothing for this one.
        let context = box.context(apps: [], removed: [Self.figma])
        #expect(groups(box, context).isEmpty)
        try expectRefused(box, path, context, as: .notOwnedByApp)
    }

    @Test("a part kept when the app was removed is listed, and so is what its helper wrote afterwards")
    func keptPart() throws {
        let box = try Sandbox()
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        try box.makeFolder("Caches/com.figma.Desktop")
        try box.makeFile("Preferences/com.figma.Desktop.plist")
        let before = box.context(apps: [app])
        let parts = RelatedItemFinder(roots: box.roots).items(for: app, context: before)
        let attached = parts.filter { $0.kind != .app }.map { AttachedName(kind: $0.kind, name: $0.url.lastPathComponent) }
        // The user unticked the cache.
        let chosen = parts.filter { $0.kind != .caches }

        let record = try #require(box.engine.remove(chosen, of: app, name: app.name, bundleID: app.bundleID, context: before, attached: attached).record)
        #expect(record.source == .app)
        #expect(Set(record.attached) == Set(attached))
        let removed = HistoryStore.removedApps(in: [record])
        #expect(removed.map(\.name) == ["Figma"])
        let after = box.context(apps: [], removed: removed)

        let group = try #require(groups(box, after).first)
        #expect(groups(box, after).count == 1)
        #expect(group.ownerID == "com.figma.Desktop")
        #expect(group.name == "Figma")
        #expect(box.names(group.items) == ["Caches/com.figma.Desktop"])

        try box.makeFolder("Caches/com.figma.Desktop.ShipIt")
        try box.makeFolder("Logs/com.figma.Desktop")
        try box.makeFile("Preferences/ByHost/com.figma.Desktop.ABCD.plist")
        #expect(names(box, after) == [
            "Caches/com.figma.Desktop", "Caches/com.figma.Desktop.ShipIt", "Logs/com.figma.Desktop",
            "Preferences/ByHost/com.figma.Desktop.ABCD.plist",
        ])
    }

    @Test("only what the match rules tie to the removed app is listed", arguments: [
        "Application Support/Figma",
        "Caches/Figma",
        "Caches/com.figma.DesktopX",
        "Caches/com.figma",
        "Caches/com.figma.other",
        "Application Support/com.figma.Desktop.extra",
        "Logs/com.figma.Desktop.old",
        "Saved Application State/com.figma.Desktop",
        "Fonts/com.figma.Desktop",
    ])
    func onlyWhatTheRulesAttach(path: String) throws {
        let box = try Sandbox()
        try box.makeFolder(path)
        try box.makeFolder("Caches/com.figma.Desktop")
        #expect(names(box, box.context(apps: [], removed: [Self.figma])) == ["Caches/com.figma.Desktop"])
    }

    @Test("when the history record is gone, its leftovers are no longer listed")
    func recordGone() throws {
        let box = try Sandbox()
        try box.makeFolder("Caches/com.figma.Desktop")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let record = box.appRecord("Figma", id: "com.figma.Desktop", date: now.addingTimeInterval(-86400 * 40))
        let kept = HistoryStore.removedApps(in: HistoryStore.pruned([record], retentionDays: 90, now: now))
        let expired = HistoryStore.removedApps(in: HistoryStore.pruned([record], retentionDays: 30, now: now))

        #expect(groups(box, box.context(apps: [], removed: kept)).count == 1)
        #expect(expired.isEmpty)
        #expect(groups(box, box.context(apps: [], removed: expired)).isEmpty)
        try expectRefused(box, "Caches/com.figma.Desktop", box.context(apps: [], removed: expired), as: .notOwnedByApp)
    }

    @Test("only the removal of an app with its bundle makes its files leftovers, and one app is one group")
    func removedApps() throws {
        let box = try Sandbox()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let cache = AttachedName(kind: .caches, name: "com.figma.Desktop")
        let group = AttachedName(kind: .groupContainers, name: "group.com.figma.Desktop")
        let part = TrashedItem(original: box.library.appending(path: "Caches/x"), trashed: box.trashFolder.appending(path: "x"), kind: .caches, size: 1, identity: nil)
        var leftovers = box.appRecord("Zoom", id: "us.zoom.xos", date: now)
        leftovers.source = .leftovers
        // The app is back at its place, by hand or by a new install.
        let back = try box.makeApp("Back", id: "com.back.app")
        var backRecord = box.appRecord("Back", id: "com.back.app", date: now)
        backRecord.items[0].original = back.url
        let records = [
            box.appRecord("Figma", id: "com.figma.Desktop", date: now, attached: [cache]),
            box.appRecord("Figma", id: "COM.FIGMA.DESKTOP", date: now.addingTimeInterval(-10), attached: [group]),
            leftovers,
            box.appRecord("Nameless", id: nil, date: now),
            box.appRecord("Odd", id: "odd", date: now),
            // Only some parts of an app that stayed were removed.
            RemovalRecord(date: now, name: "Kept", bundleID: "com.kept.app", items: [part], source: .app),
            // A record that says it removed an app but has nothing to show for it.
            RemovalRecord(date: now, name: "Tampered", bundleID: "com.tampered.app", items: [], source: .app, attached: [cache]),
            backRecord,
        ]

        let apps = HistoryStore.removedApps(in: records)
        #expect(apps.map(\.bundleID) == ["com.figma.Desktop"])
        #expect(apps.first?.name == "Figma")
        #expect(apps.first?.attached == [cache, group])
    }

    @Test("a tampered record that claims an app removal without the bundle lists nothing")
    func tamperedRecord() throws {
        let box = try Sandbox()
        try box.makeFolder("Caches/com.tampered.app")
        let file = box.root.appending(path: "history.json")
        let tampered = """
        [{"id": "6F1B6C0E-1111-4222-8333-444455558888", "date": "2026-11-01T10:00:00Z", "name": "Tampered", "bundleID": "com.tampered.app",
          "source": "app", "attached": [{"kind": "caches", "name": "com.tampered.app"}],
          "items": [{"original": "file:///Users/me/Library/Caches/other", "trashed": "file:///Users/me/.Trash/other", "kind": "caches", "size": 5}]}]
        """
        try Data(tampered.utf8).write(to: file)

        let records = try HistoryStore(file: file).load().records
        #expect(records.first?.source == .app)
        let removed = HistoryStore.removedApps(in: records)
        #expect(removed.isEmpty)
        #expect(groups(box, box.context(apps: [], removed: removed)).isEmpty)
    }

    @Test("when a name fits several removed apps, it is listed under the longest identifier")
    func longestIdentifierWins() throws {
        let box = try Sandbox()
        try box.makeFolder("Caches/com.figma.Desktop.helper")
        try box.makeFolder("Caches/com.figma.Desktop.helper.ShipIt")
        try box.makeFolder("Caches/com.figma.Desktop")
        let helper = RemovedApp(bundleID: "com.figma.Desktop.helper", name: "Figma Helper")

        for removed in [[Self.figma, helper], [helper, Self.figma]] {
            let found = groups(box, box.context(apps: [], removed: removed))
            #expect(found.count == 2)
            #expect(box.names(found.first { $0.name == "Figma Helper" }?.items ?? []) == ["Caches/com.figma.Desktop.helper", "Caches/com.figma.Desktop.helper.ShipIt"])
            #expect(box.names(found.first { $0.name == "Figma" }?.items ?? []) == ["Caches/com.figma.Desktop"])
        }
    }

    @Test("the lookup is also asked for the shorter identifiers of the app's family")
    func familyAskedOfLookup() throws {
        let box = try Sandbox()
        try box.makeFolder("Caches/com.figma.Desktop.helper")
        let helper = [RemovedApp(bundleID: "com.figma.Desktop.helper", name: "Figma Helper")]
        let parent = try box.makeApp("Figma", id: "com.figma.Desktop", in: box.root.appending(path: "Elsewhere")).url

        #expect(groups(box, box.context(apps: [], removed: helper)).count == 1)
        let installed = box.context(apps: [], removed: helper, installedCopies: { $0 == "com.figma.Desktop" ? [parent] : [] })
        #expect(groups(box, installed).isEmpty)
        try expectRefused(box, "Caches/com.figma.Desktop.helper", installed, as: .ownedByAnotherApp)
        let unknown = box.context(apps: [], removed: helper, installedCopies: { $0 == "com.figma.Desktop" ? nil : [] })
        #expect(groups(box, unknown).isEmpty)
    }

    @Test("a recorded group container stays hidden while an app of the same family is alive")
    func groupFamilyAlive() throws {
        let box = try Sandbox()
        let name = "group.com.vendor.suite.editor"
        try box.makeFolder("Group Containers/\(name)")
        try box.makeFolder("Caches/com.vendor.suite.editor")
        let editor = [RemovedApp(bundleID: "com.vendor.suite.editor", name: "Editor", attached: [AttachedName(kind: .groupContainers, name: name)])]
        let both: Set<String> = ["Caches/com.vendor.suite.editor", "Group Containers/\(name)"]
        #expect(names(box, box.context(apps: [], removed: editor)) == both)

        // The viewer of the same suite is installed: the cache is the editor's alone, the
        // group may be shared.
        let viewer = try box.makeApp("Viewer", id: "com.vendor.suite.viewer")
        let installed = box.context(apps: [viewer], removed: editor)
        #expect(names(box, installed) == ["Caches/com.vendor.suite.editor"])
        try expectRefused(box, "Group Containers/\(name)", installed, as: .ownedByAnotherApp)
        let running = box.context(apps: [], running: RunningSnapshot(bundleIDs: ["com.vendor.suite.agent"]), removed: editor)
        #expect(names(box, running) == ["Caches/com.vendor.suite.editor"])
        // Another maker's app changes nothing.
        let other = try box.makeApp("Other", id: "com.vendor.other.app", in: box.userApplications)
        #expect(names(box, box.context(apps: [other], removed: editor)) == both)
    }

    // MARK: - The app must really be gone

    @Test("the leftovers disappear when the app is installed again")
    func installedAgain() throws {
        let box = try Sandbox()
        try box.makeFolder("Caches/com.figma.Desktop")
        #expect(groups(box, box.context(apps: [], removed: [Self.figma])).count == 1)

        let app = try box.makeApp("Figma", id: "com.figma.Desktop")
        let context = box.context(apps: [app], removed: [Self.figma])
        #expect(groups(box, context).isEmpty)
        try expectRefused(box, "Caches/com.figma.Desktop", context, as: .ownedByAnotherApp)
    }

    @Test("the leftovers disappear when the app is somewhere else on this Mac")
    func installedElsewhere() throws {
        let box = try Sandbox()
        try box.makeFolder("Caches/com.figma.Desktop")
        let other = try box.makeApp("Figma", id: "com.figma.Desktop", in: box.root.appending(path: "Elsewhere")).url
        let context = box.context(apps: [], removed: [Self.figma], installedCopies: { $0 == "com.figma.Desktop" ? [other] : [] })

        #expect(groups(box, context).isEmpty)
        try expectRefused(box, "Caches/com.figma.Desktop", context, as: .ownedByAnotherApp)
    }

    @Test("the leftovers disappear when the lookup cannot answer")
    func lookupUnknown() throws {
        let box = try Sandbox()
        try box.makeFolder("Caches/com.figma.Desktop")
        let context = box.context(apps: [], removed: [Self.figma], installedCopies: { _ in nil })

        #expect(groups(box, context).isEmpty)
        try expectRefused(box, "Caches/com.figma.Desktop", context, as: .ownedByAnotherApp)
    }

    @Test("the removed app lying in the Trash does not hide what it left behind")
    func bundleInTrash() throws {
        let box = try Sandbox()
        try box.makeFolder("Caches/com.figma.Desktop")
        let thrownAway = try box.makeApp("Figma", id: "com.figma.Desktop", in: box.trashFolder).url
        let stale = URL(filePath: "/Volumes/Gone/Figma.app")
        let context = box.context(apps: [], removed: [Self.figma], installedCopies: { _ in [thrownAway, stale] })

        #expect(groups(box, context).count == 1)
    }

    @Test("the lookup is asked for the identifier in the case the history has it in")
    func lookupKeepsCase() throws {
        let box = try Sandbox()
        try box.makeFolder("Caches/com.acme.editor")
        let other = try box.makeApp("Editor", id: "com.Acme.Editor", in: box.root.appending(path: "Elsewhere")).url
        let asked = Recorder()
        // Answers like Launch Services: only to the exact spelling.
        let context = box.context(
            apps: [],
            removed: [RemovedApp(bundleID: "com.Acme.Editor", name: "Editor")],
            installedCopies: { id in
                asked.add(id)
                return id == "com.Acme.Editor" ? [other] : []
            }
        )

        #expect(groups(box, context).isEmpty)
        #expect(asked.values.contains("com.Acme.Editor"))
        #expect(!asked.values.contains("com.acme.editor"))
    }

    @Test("nothing is a leftover while something related to the app is still alive")
    func stillAlive() throws {
        let box = try Sandbox()
        try box.makeFolder("Caches/com.figma.Desktop")
        let removed = [Self.figma]
        #expect(groups(box, box.context(apps: [], removed: removed)).count == 1)

        // Its helper is running.
        let running = box.context(apps: [], running: RunningSnapshot(bundleIDs: ["com.figma.Desktop.helper"]), removed: removed)
        #expect(groups(box, running).isEmpty)
        try expectRefused(box, "Caches/com.figma.Desktop", running, as: .ownedByAnotherApp)
        // The user protected it.
        #expect(groups(box, box.context(apps: [], protectedBundleIDs: ["com.figma.desktop"], removed: removed)).isEmpty)
        // An app with a longer identifier of the same family is installed.
        let helper = try box.makeApp("Figma Helper", id: "com.figma.Desktop.helper")
        #expect(groups(box, box.context(apps: [helper], removed: removed)).isEmpty)
        // An unrelated app does not matter.
        let other = try box.makeApp("Other", id: "com.figma.other", in: box.userApplications)
        #expect(groups(box, box.context(apps: [other], removed: removed)).count == 1)
    }

    @Test("a folder named like the app with a damaged Info.plist counts as the app being back")
    func unreadableApp() throws {
        let box = try Sandbox()
        try box.makeFolder("Caches/com.figma.Desktop")
        let bundle = box.applications.appending(path: "Figma.app")
        try FileManager.default.createDirectory(at: bundle.appending(path: "Contents"), withIntermediateDirectories: true)
        let damaged = "<?xml version=\"1.0\"?><plist><dict><key>CFBundleIdentifier</key>\n  <string>com.figma.Desktop</string><key>Cut"
        try Data(damaged.utf8).write(to: bundle.appending(path: "Contents/Info.plist"))
        let blank = box.applications.appending(path: "Blank.app")
        try FileManager.default.createDirectory(at: blank.appending(path: "Contents"), withIntermediateDirectories: true)

        let unreadable = box.scanner.unreadableApps()
        #expect(Set(unreadable.map(\.bundleID)) == ["com.figma.Desktop", nil])
        // Still no app, so never removable.
        #expect(box.scanner.scan().isEmpty)
        #expect(box.scanner.app(at: bundle) == nil)

        #expect(groups(box, box.context(apps: [], removed: [Self.figma])).count == 1)
        #expect(groups(box, box.context(apps: [], unreadableApps: unreadable, removed: [Self.figma])).isEmpty)
    }

    @Test("a launch daemon, a preference pane or a system extension of the app keeps its files")
    func livingOwners() throws {
        let removed = [Self.figma]
        // A daemon whose program is still there.
        let first = try Sandbox()
        try first.makeFolder("Caches/com.figma.Desktop")
        try first.service(program: first.makeProgram().path, label: "com.figma.Desktop.agent")
            .write(to: first.daemons.appending(path: "figma-agent.plist"))
        #expect(groups(first, first.context(apps: [], removed: removed)).isEmpty)
        try expectRefused(first, "Caches/com.figma.Desktop", first.context(apps: [], removed: removed), as: .ownedByAnotherApp)

        // A daemon whose program is gone keeps nothing.
        let second = try Sandbox()
        try second.makeFolder("Caches/com.figma.Desktop")
        try second.service(program: second.root.appending(path: "missing").path, label: "com.figma.Desktop.agent")
            .write(to: second.daemons.appending(path: "com.figma.Desktop.agent.plist"))
        #expect(groups(second, second.context(apps: [], removed: removed)).count == 1)

        // A system extension, one folder deeper than the folder that is read.
        let third = try Sandbox()
        try third.makeFolder("Caches/com.figma.Desktop")
        let bundle = third.preferencePanes.appending(path: "0F2C1A9E-0000-4000-8000-000000000001/Net.systemextension/Contents")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.figma.Desktop.extension"], format: .xml, options: 0)
            .write(to: bundle.appending(path: "Info.plist"))
        #expect(groups(third, third.context(apps: [], removed: removed)).isEmpty)

        // A helper tool, a plain file named after its identifier.
        let fourth = try Sandbox()
        try fourth.makeFolder("Caches/com.figma.Desktop")
        try Data("tool".utf8).write(to: fourth.helperTools.appending(path: "com.figma.Desktop.helper"))
        #expect(groups(fourth, fourth.context(apps: [], removed: removed)).isEmpty)
    }

    @Test("files of an Apple app and of Winnow itself are never leftovers", arguments: [
        ("com.apple.iWork.Pages", "Containers/com.apple.iWork.Pages"),
        ("com.apple.dt.Xcode", "Caches/com.apple.dt.Xcode"),
        ("is.workflow.my.app", "Caches/is.workflow.my.app"),
        ("io.github.sherinbloemendaal.winnow", "Caches/io.github.sherinbloemendaal.winnow"),
    ])
    func systemAndOwn(id: String, path: String) throws {
        let box = try Sandbox()
        try box.makeFolder(path)
        let context = box.context(apps: [], removed: [RemovedApp(bundleID: id, name: "App")])

        #expect(groups(box, context).isEmpty)
        try expectRefused(box, path, context, as: .ownedByAnotherApp)
    }

    @Test("a launch agent of the removed app is a leftover only when its program is gone", arguments: ["ProgramArguments", "Program"])
    func launchAgents(key: String) throws {
        let gone = try Sandbox()
        try gone.makeFile("LaunchAgents/com.figma.Desktop.plist", contents: gone.service(program: gone.root.appending(path: "missing").path, key: key))
        #expect(names(gone, gone.context(apps: [], removed: [Self.figma])) == ["LaunchAgents/com.figma.Desktop.plist"])

        let present = try Sandbox()
        try present.makeFile("LaunchAgents/com.figma.Desktop.plist", contents: present.service(program: present.makeProgram().path, key: key))
        try present.makeFolder("Caches/com.figma.Desktop")
        #expect(groups(present, present.context(apps: [], removed: [Self.figma])).isEmpty)

        // On a volume that is not mounted the program is away, not gone.
        let away = try Sandbox()
        try away.makeFile("LaunchAgents/com.figma.Desktop.plist", contents: away.service(program: away.volumes.appending(path: "Backup/agent").path, key: key))
        #expect(groups(away, away.context(apps: [], removed: [Self.figma])).isEmpty)

        // On a mounted volume that does not have it, it is gone.
        let mounted = try Sandbox()
        try FileManager.default.createDirectory(at: mounted.volumes.appending(path: "Disk"), withIntermediateDirectories: true)
        try mounted.makeFile("LaunchAgents/com.figma.Desktop.plist", contents: mounted.service(program: mounted.volumes.appending(path: "Disk/agent").path, key: key))
        #expect(groups(mounted, mounted.context(apps: [], removed: [Self.figma])).count == 1)

        for unknown in [Data("not a plist".utf8), try gone.service(program: "relative/tool", key: key)] {
            let box = try Sandbox()
            try box.makeFile("LaunchAgents/com.figma.Desktop.plist", contents: unknown)
            #expect(groups(box, box.context(apps: [], removed: [Self.figma])).isEmpty)
        }
    }

    @Test("group containers and script folders are listed only when the history tied them to the app", arguments: [
        (ItemKind.groupContainers, "Group Containers/group.com.figma.Desktop"),
        (.groupContainers, "Group Containers/T8RA8NE3B7.group.com.figma.Desktop"),
        (.applicationScripts, "Application Scripts/com.figma.Desktop"),
        (.applicationScripts, "Application Scripts/com.figma.Desktop.ShareExtension"),
    ])
    func groupNamesNeedRecord(kind: ItemKind, path: String) throws {
        let box = try Sandbox()
        try box.makeFolder(path)
        try box.makeFolder("Caches/com.figma.Desktop")
        let name = URL(filePath: path).lastPathComponent

        // A record from before names were kept, or one that did not have this name.
        let without = box.context(apps: [], removed: [Self.figma])
        #expect(names(box, without) == ["Caches/com.figma.Desktop"])
        try expectRefused(box, path, without, as: .notOwnedByApp)
        let wrongKind = RemovedApp(bundleID: "com.figma.Desktop", name: "Figma", attached: [AttachedName(kind: .caches, name: name)])
        #expect(names(box, box.context(apps: [], removed: [wrongKind])) == ["Caches/com.figma.Desktop"])

        let recorded = RemovedApp(bundleID: "com.figma.Desktop", name: "Figma", attached: [AttachedName(kind: kind, name: name.uppercased())])
        #expect(names(box, box.context(apps: [], removed: [recorded])) == ["Caches/com.figma.Desktop", path])
        // Recorded for one app, the name is still not another app's.
        let foreign = RemovedApp(bundleID: "com.other.app", name: "Other", attached: [AttachedName(kind: kind, name: name)])
        #expect(groups(box, box.context(apps: [], removed: [foreign])).isEmpty)
    }

    @Test("links are never leftovers")
    func links() throws {
        let box = try Sandbox()
        let outside = box.root.appending(path: "Outside")
        try FileManager.default.createDirectory(at: outside.appending(path: "com.figma.Desktop"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: box.library.appending(path: "Caches"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: box.library.appending(path: "Caches/com.figma.Desktop"),
            withDestinationURL: outside.appending(path: "com.figma.Desktop")
        )
        try FileManager.default.createSymbolicLink(at: box.library.appending(path: "Logs"), withDestinationURL: outside)

        #expect(groups(box, box.context(apps: [], removed: [Self.figma])).isEmpty)
    }

    // MARK: - Removing leftovers

    @Test("leftovers go to the trash, come back, and can go again")
    func removeAndPutBack() throws {
        let box = try Sandbox()
        try box.makeFolder("Caches/com.figma.Desktop")
        try box.makeFile("Preferences/com.figma.Desktop.plist")
        let context = box.context(apps: [], removed: [Self.figma])
        let group = try #require(groups(box, context).first)

        let outcome = box.engine.remove(group.items, of: nil, name: group.name, bundleID: group.ownerID, context: context, attached: [AttachedName(kind: .caches, name: "x")])
        let record = try #require(outcome.record)
        #expect(outcome.failures.isEmpty)
        #expect(record.name == "Figma")
        #expect(record.bundleID == "com.figma.Desktop")
        #expect(record.source == .leftovers)
        #expect(record.attached.isEmpty)
        #expect(groups(box, context).isEmpty)
        // A removal of leftovers does not make an app "removed with Winnow".
        #expect(HistoryStore.removedApps(in: [record]).isEmpty)

        #expect(box.engine.putBack(record).failures.isEmpty)
        let again = try #require(groups(box, context).first)
        #expect(again.items.count == 2)
        #expect(box.engine.remove(again.items, of: nil, name: again.name, bundleID: again.ownerID, context: context).record?.items.count == 2)
    }

    @Test("a leftover is refused at removal once its app is installed again")
    func refusedOnceInstalledAgain() throws {
        let box = try Sandbox()
        try box.makeFolder("Caches/com.figma.Desktop")
        let group = try #require(groups(box, box.context(apps: [], removed: [Self.figma])).first)
        let app = try box.makeApp("Figma", id: "com.figma.Desktop")

        let outcome = box.engine.remove(group.items, of: nil, name: group.name, bundleID: group.ownerID, context: box.context(apps: [app], removed: [Self.figma]))
        #expect(outcome.record == nil)
        #expect(outcome.failures.map(\.reason) == [.refused(.ownedByAnotherApp)])
        #expect(box.exists(box.library.appending(path: "Caches/com.figma.Desktop/file.bin")))
    }

    @Test("what is still alive is read once for a removal of several groups")
    func livingOwnersReadOnce() throws {
        let box = try Sandbox()
        let removed = ["com.one.app", "com.two.app", "com.three.app"].map { RemovedApp(bundleID: $0, name: $0) }
        for app in removed { try box.makeFolder("Caches/\(app.bundleID)") }
        let reads = Recorder()
        var context = box.context(apps: [], removed: removed)
        context.livingReader = { roots in
            reads.add("read")
            return LivingOwners.identifiers(roots)
        }
        let found = groups(box, context)
        #expect(found.count == 3)
        #expect(reads.values.count == 1)

        let prepared = context.withLivingOwners(roots: box.roots)
        #expect(reads.values.count == 2)
        for group in found {
            #expect(box.engine.remove(group.items, of: nil, name: group.name, bundleID: group.ownerID, context: prepared).record != nil)
        }
        #expect(reads.values.count == 2)
    }

    @Test("a history record written before this version still loads")
    func oldRecord() throws {
        let box = try Sandbox()
        let file = box.root.appending(path: "history.json")
        let old = """
        [
          {"id": "6F1B6C0E-1111-4222-8333-444455556666", "date": "2026-11-01T10:00:00Z", "name": "Figma", "bundleID": "com.figma.Desktop",
           "items": [{"original": "file:///Applications/Figma.app", "trashed": "file:///Users/me/.Trash/Figma.app", "kind": "app", "size": 10,
                      "identity": {"volume": 1, "file": 2}}]},
          {"id": "6F1B6C0E-1111-4222-8333-444455557777", "date": "2026-11-02T10:00:00Z", "bundleID": "us.zoom.xos",
           "items": [{"original": "file:///Users/me/Library/Caches/us.zoom.xos", "trashed": "file:///Users/me/.Trash/us.zoom.xos", "kind": "caches", "size": 5}]}
        ]
        """
        try Data(old.utf8).write(to: file)

        let load = try HistoryStore(file: file).load()

        #expect(load.damagedRecords == 0)
        #expect(load.movedAside == nil)
        #expect(load.records.count == 2)
        let figma = try #require(load.records.first { $0.name == "Figma" })
        #expect(figma.source == .app)
        #expect(figma.attached.isEmpty)
        #expect(load.records.first { $0.name == nil }?.source == .leftovers)
        #expect(HistoryStore.removedApps(in: load.records).map(\.bundleID) == ["com.figma.Desktop"])

        // Saved again and read back, the new fields are there.
        try HistoryStore(file: file).save(load.records)
        #expect(try HistoryStore(file: file).load().records == load.records)
    }
}
