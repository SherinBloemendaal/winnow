import Foundation

/// A place in the Mac's own Library where apps put parts that need an administrator.
public enum AdminPartKind: String, CaseIterable, Sendable {
    case launchDaemon
    case launchAgent
    case helperTool
    case audioDriver

    /// Folder below the Mac's Library.
    var directory: String {
        switch self {
        case .launchDaemon: "LaunchDaemons"
        case .launchAgent: "LaunchAgents"
        case .helperTool: "PrivilegedHelperTools"
        case .audioDriver: "Audio/Plug-Ins/HAL"
        }
    }
}

/// A part of an app outside the user's Library. Winnow lists it and never offers or moves it.
public struct AdminPart: Identifiable, Hashable, Sendable {
    public var url: URL
    public var kind: AdminPartKind

    public var id: URL { url }

    public init(url: URL, kind: AdminPartKind) {
        self.url = url
        self.kind = kind
    }
}

/// Finds an app's parts in the Mac's own Library, to list them. Only names built from the
/// app's identifier count, by the same rules as in the user's Library (`MatchRules`):
///
/// - LaunchDaemons and LaunchAgents: `ID.plist` or `ID.<more>.plist`.
/// - PrivilegedHelperTools: `ID` or `ID.<more>`.
/// - Audio/Plug-Ins/HAL: a `.driver` bundle whose `CFBundleIdentifier` is `ID` or `ID.<more>`.
///
/// The `ID.<more>` forms need a specific identifier, and an app with a longer identifier
/// that fits better takes the name (`SafetyPolicy.claims`). Apple apps and links are left out.
public struct AdminPartFinder: Sendable {
    public let roots: ScanRoots

    public init(roots: ScanRoots) {
        self.roots = roots
    }

    public func parts(for app: InstalledApp, context: SafetyContext) -> [AdminPart] {
        guard let macLibrary = roots.macLibrary, let id = app.bundleID, BundleID.isValid(id), !app.isApple else { return [] }
        let policy = SafetyPolicy(roots: roots, context: context)
        var parts: [AdminPart] = []
        for kind in AdminPartKind.allCases {
            for entry in entries(of: macLibrary, kind: kind) {
                let match: MatchRules.Match?
                switch kind {
                case .launchDaemon, .launchAgent:
                    match = MatchRules.match(name: entry.lastPathComponent, bundleID: id, suffix: ".plist")
                case .helperTool:
                    match = MatchRules.match(name: entry.lastPathComponent, bundleID: id, suffix: "")
                case .audioDriver:
                    guard entry.pathExtension.lowercased() == "driver", Paths.status(entry).isDirectory,
                          let driver = LivingOwners.plist(entry.appending(path: "Contents/Info.plist"))?["CFBundleIdentifier"] as? String
                    else { continue }
                    match = MatchRules.match(name: driver, bundleID: id, suffix: "")
                }
                if policy.claims(match, bundleID: id) { parts.append(AdminPart(url: entry, kind: kind)) }
            }
        }
        return parts
    }

    /// The real entries directly in the folder of a kind. Nothing when the folder is a link
    /// that leads out of the Mac's Library; entries that are links are left out.
    private func entries(of macLibrary: URL, kind: AdminPartKind) -> [URL] {
        let folder = macLibrary.appending(path: kind.directory, directoryHint: .isDirectory)
        guard let library = Paths.real(macLibrary), let real = Paths.real(folder), real == library + "/" + kind.directory else {
            return []
        }
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [])) ?? []
        return found
            .filter { url in
                let status = Paths.status(url)
                return status.exists && !status.isSymlink
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
