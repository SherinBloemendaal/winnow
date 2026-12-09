import Foundation
import WinnowKit

/// An app whose background services run while the app itself is not open, as Microsoft
/// Teams: launch agents inside the bundle that launchd keeps alive.
public struct ServiceApp: Sendable {
    public let app: InstalledApp
    public let items: [RelatedItem]
    /// Label and program of each agent inside the bundle.
    public let agents: [(label: String, program: URL)]
}

public extension Sandbox {
    /// Figma with a cache, preferences and, inside its bundle, one launch agent per label:
    /// the program next to a property list that names it by `BundleProgram`, as Teams does.
    func serviceApp(labels: [String] = ["com.figma.Desktop.agent"]) throws -> ServiceApp {
        let app = try makeApp("Figma", id: "com.figma.Desktop")
        try makeFolder("Caches/com.figma.Desktop")
        try makeFile("Preferences/com.figma.Desktop.plist")
        let folder = app.url.appending(path: "Contents/Library/LaunchAgents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var agents: [(String, URL)] = []
        for label in labels {
            let program = folder.appending(path: label)
            try Data("#!/bin/sh".utf8).write(to: program)
            let plist: [String: Any] = [
                "Label": label,
                "BundleProgram": "Contents/Library/LaunchAgents/\(label)",
                "KeepAlive": true,
                "RunAtLoad": true,
            ]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: folder.appending(path: "\(label).plist"))
            agents.append((label, program))
        }
        let items = RelatedItemFinder(roots: roots).items(for: app, context: context(apps: [app]))
        return ServiceApp(app: app, items: items, agents: agents)
    }

    /// A fake launchd with the app's agents loaded and running.
    func launchd(running service: ServiceApp, log: EventLog? = nil) -> FakeLaunchd {
        let launchd = FakeLaunchd(log: log)
        for agent in service.agents { launchd.load(agent.label, program: agent.program) }
        return launchd
    }

    func writePlist(_ value: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0).write(to: url)
    }
}
