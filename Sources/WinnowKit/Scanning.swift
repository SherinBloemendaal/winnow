import Foundation

/// Bytes and file count of a file or a folder with everything in it. Symbolic links are
/// counted as nothing and never followed.
public enum DiskUsage {
    public static func measure(_ url: URL) -> (bytes: Int64, files: Int) {
        let status = Paths.status(url)
        guard status.exists, !status.isSymlink else { return (0, 0) }
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard status.isDirectory else {
            let size = (try? url.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0
            return (Int64(size), 1)
        }
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: []) else {
            return (0, 0)
        }
        var bytes: Int64 = 0
        var files = 0
        for case let file as URL in walker {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            bytes += Int64(values.totalFileAllocatedSize ?? 0)
            files += 1
        }
        return (bytes, files)
    }

    static func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }
}

/// Finds the apps in the application folders.
public struct AppScanner: Sendable {
    public let roots: ScanRoots
    /// When an app was last opened. Injected so tests do not depend on Spotlight.
    public let lastUsed: @Sendable (URL) -> Date?

    public init(roots: ScanRoots, lastUsed: @escaping @Sendable (URL) -> Date? = AppScanner.spotlightLastUsed) {
        self.roots = roots
        self.lastUsed = lastUsed
    }

    /// The date Spotlight recorded for the last launch, or nil when it has none.
    public static let spotlightLastUsed: @Sendable (URL) -> Date? = { url in
        NSMetadataItem(url: url)?.value(forAttribute: "kMDItemLastUsedDate") as? Date
    }

    /// Every app directly in an application folder or one subfolder below it. Never looks
    /// inside an app bundle, and skips symbolic links and hidden entries.
    public func scan() -> [InstalledApp] {
        var apps: [InstalledApp] = []
        var seen: Set<String> = []
        for url in bundles() {
            guard let app = app(at: url), let path = Paths.real(url), seen.insert(path).inserted else { continue }
            apps.append(app)
        }
        return apps
    }

    /// The folders in the same places that are named like an app but cannot be read as one.
    /// They are never removable. What their damaged Info.plist still shows of the identifier
    /// is read, so their files stay out of the leftovers; without it Launch Services decides.
    public func unreadableApps() -> [UnreadableApp] {
        bundles().filter { app(at: $0) == nil }.map { url in
            UnreadableApp(url: url, bundleID: Self.salvagedIdentifier(of: url))
        }
    }

    /// Every real folder ending in `.app`, at the top level and one subfolder down.
    private func bundles() -> [URL] {
        var found: [URL] = []
        for folder in roots.applicationFolders {
            for entry in entries(of: folder) {
                if entry.pathExtension.lowercased() == "app" {
                    found.append(entry)
                } else {
                    found.append(contentsOf: entries(of: entry).filter { $0.pathExtension.lowercased() == "app" })
                }
            }
        }
        return found
    }

    /// The identifier in an Info.plist that no longer parses as a whole, read from its text.
    private static func salvagedIdentifier(of bundle: URL) -> String? {
        guard let data = try? Data(contentsOf: bundle.appending(path: "Contents/Info.plist")) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        guard let match = text.firstMatch(of: /<key>CFBundleIdentifier<\/key>\s*<string>([^<]+)<\/string>/) else { return nil }
        let id = String(match.1).trimmingCharacters(in: .whitespacesAndNewlines)
        return BundleID.isValid(id) ? id : nil
    }

    /// Real folders inside a folder; links and hidden entries are left out.
    private func entries(of folder: URL) -> [URL] {
        let status = Paths.status(folder)
        guard status.isDirectory, !status.isSymlink else { return [] }
        let found = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        return found
            .filter { url in
                let status = Paths.status(url)
                return status.isDirectory && !status.isSymlink
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Reads one app bundle, wherever it is. Nil when the path is not an app bundle: a real
    /// folder (no link) whose name ends in `.app` and that holds a readable Info.plist. A
    /// folder that is merely named like an app is not one.
    public func app(at url: URL) -> InstalledApp? {
        let url = url.standardizedFileURL
        let status = Paths.status(url)
        guard status.isDirectory, !status.isSymlink, url.pathExtension.lowercased() == "app",
              let info = Self.info(of: url)
        else { return nil }
        func text(_ key: String) -> String? {
            guard let value = info[key] as? String, !value.isEmpty else { return nil }
            return value
        }
        return InstalledApp(
            url: url,
            name: text("CFBundleDisplayName") ?? text("CFBundleName") ?? url.deletingPathExtension().lastPathComponent,
            bundleID: text("CFBundleIdentifier"),
            version: text("CFBundleShortVersionString") ?? text("CFBundleVersion"),
            lastUsed: lastUsed(url)
        )
    }

    /// The Info.plist of a bundle: in `Contents`, or for an iPhone or iPad app in the app
    /// inside its `Wrapper` folder.
    private static func info(of bundle: URL) -> [String: Any]? {
        if let info = LivingOwners.plist(bundle.appending(path: "Contents/Info.plist")) { return info }
        let wrapper = bundle.appending(path: "Wrapper")
        let wrapped = (try? FileManager.default.contentsOfDirectory(at: wrapper, includingPropertiesForKeys: nil)) ?? []
        for inner in wrapped where inner.pathExtension.lowercased() == "app" && !Paths.status(inner).isSymlink {
            if let info = LivingOwners.plist(inner.appending(path: "Info.plist")) { return info }
        }
        return nil
    }
}

/// Reads the Library locations. Shared by the search for an app's parts and for leftovers.
struct LibraryReader {
    let roots: ScanRoots

    /// The real entries directly inside a location. Nothing when the location is missing or
    /// is a link that leads out of the Library. Entries that are links are left out, so
    /// nothing is ever followed out of the scanned folder.
    func entries(in rule: LocationRule) -> [URL] {
        let folder = roots.library.appending(path: rule.directory, directoryHint: .isDirectory)
        guard let library = Paths.real(roots.library), let real = Paths.real(folder),
              real == library + "/" + rule.directory
        else { return [] }
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [])) ?? []
        return found
            .filter { url in
                let status = Paths.status(url)
                return status.exists && !status.isSymlink
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func item(_ url: URL, kind: ItemKind) -> RelatedItem {
        let usage = DiskUsage.measure(url)
        return RelatedItem(url: url, kind: kind, size: usage.bytes, fileCount: usage.files, modified: DiskUsage.modified(url))
    }
}

/// Finds everything that belongs to one app: its bundle and its files in the Library.
public struct RelatedItemFinder: Sendable {
    public let roots: ScanRoots

    public init(roots: ScanRoots) {
        self.roots = roots
    }

    /// The bundle first, then the Library items in the order of `MatchRules.all`.
    ///
    /// Only the bundle is returned when the app has no usable bundle identifier, when it is an
    /// Apple app, or when another copy of the app exists anywhere on this Mac: the files are
    /// then still in use (`SafetyPolicy.offersLibraryItems`).
    public func items(for app: InstalledApp, context: SafetyContext) -> [RelatedItem] {
        let reader = LibraryReader(roots: roots)
        let policy = SafetyPolicy(roots: roots, context: context)
        var items = [reader.item(app.url, kind: .app)]
        guard let id = app.bundleID, policy.offersLibraryItems(for: app) else { return items }
        for rule in MatchRules.all {
            for entry in reader.entries(in: rule) where policy.owns(entry.lastPathComponent, rule: rule, bundleID: id) {
                items.append(reader.item(entry, kind: rule.kind))
            }
        }
        return items
    }
}

/// Finds what apps that were removed with Winnow left behind in the Library.
public struct LeftoverFinder: Sendable {
    public let roots: ScanRoots

    public init(roots: ScanRoots) {
        self.roots = roots
    }

    /// One group per removed app in `context.removedApps`, largest first. Nothing is listed
    /// for an app the history does not have (`Leftovers`).
    public func groups(context: SafetyContext) -> [LeftoverGroup] {
        guard !context.removedApps.isEmpty else { return [] }
        let reader = LibraryReader(roots: roots)
        let policy = SafetyPolicy(roots: roots, context: context.withLivingOwners(roots: roots))
        var found: [String: LeftoverGroup] = [:]
        for rule in MatchRules.all {
            for entry in reader.entries(in: rule) {
                guard let app = Leftovers.owner(of: entry.lastPathComponent, rule: rule, policy: policy),
                      Leftovers.isAbandoned(entry, of: app, rule: rule, policy: policy)
                else { continue }
                let item = reader.item(entry, kind: rule.kind)
                let key = app.bundleID.lowercased()
                found[key, default: LeftoverGroup(ownerID: app.bundleID, name: app.name, items: [])].items.append(item)
            }
        }
        return found.values.sorted { ($0.size, $1.id) > ($1.size, $0.id) }
    }
}
