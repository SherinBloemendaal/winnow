import Foundation

/// What is running, read once at the moment of a check.
public struct RunningSnapshot: Sendable {
    var bundleIDs: Set<String>
    /// Real paths of the bundles of running apps.
    var applicationPaths: Set<String>
    /// Real paths of the executables of all processes.
    var programPaths: Set<String>

    /// `executablePaths` are the programs of every process (`ProcessPaths.all()`), so that a
    /// helper that launchd started from inside a bundle is seen too.
    public init(
        bundleIDs: some Sequence<String> = [String](),
        bundleURLs: some Sequence<URL> = [URL](),
        executablePaths: some Sequence<String> = [String]()
    ) {
        self.bundleIDs = Set(bundleIDs.map { $0.lowercased() })
        applicationPaths = Set(bundleURLs.map { Paths.real($0) ?? $0.standardizedFileURL.path(percentEncoded: false) })
        programPaths = Set(executablePaths.map { Paths.real(URL(filePath: $0)) ?? $0 })
    }

    /// What of the app with the bundle at this real path runs. `bundleID` is lowercased.
    ///
    /// The app is open when a running app has this bundle or this identifier. Anything else
    /// that runs from inside the bundle (a launch agent, a login item, a helper) is a
    /// background service: the app itself is not open.
    func state(ofBundleAt path: String, bundleID: String?) -> RunState {
        if applicationPaths.contains(path) { return .open }
        if let bundleID, bundleIDs.contains(bundleID) { return .open }
        let inside = applicationPaths.union(programPaths).contains { Paths.isInside($0, path) }
        return inside ? .backgroundOnly : .notRunning
    }
}

/// What of an app runs at the moment of a check.
public enum RunState: Equatable, Sendable {
    case notRunning
    /// The app itself is open. Nothing of it can be removed until it quits.
    case open
    /// The app is not open, but programs from inside its bundle run: launch agents, login
    /// items, helpers. The removal stops them right before the bundle moves.
    case backgroundOnly
}

/// Everything outside the file system that decides what may be removed.
public struct SafetyContext: Sendable {
    /// Lowercased identifiers of every installed app in the scanned folders, and of folders
    /// there that look like an app but cannot be read as one.
    public var installedBundleIDs: Set<String>
    /// Where the scanned apps are, by lowercased identifier. More than one place means two
    /// copies of one app.
    public var copies: [String: [URL]]
    public var running: RunningSnapshot
    /// Apps the user marked as never removable, by path and by identifier.
    public var protectedPaths: Set<String>
    public var protectedBundleIDs: Set<String>
    /// Winnow itself.
    public var selfBundleID: String?
    public var selfURL: URL?
    /// Every app with this identifier anywhere on this Mac, also outside the scanned folders
    /// (Launch Services in the app, a fake in tests). The identifier is passed in the case it
    /// was found in. An empty list means there is none; nil means the question could not be
    /// answered, and everything that depends on it then takes the careful side: not a
    /// leftover, no Library files offered. For leftovers the lookup says whether the removed
    /// app is back somewhere the scan does not look.
    public var installedCopies: @Sendable (String) -> [URL]?
    /// Lowercased identifiers of launch agents, daemons and bundles that are no apps. The
    /// finder and the removal add what they read from `ScanRoots` themselves.
    public var livingBundleIDs: Set<String>
    var livingIsComplete = false
    /// The apps the history shows were removed with Winnow. Only their files can be leftovers.
    public var removedApps: [RemovedApp]
    /// Reads the services and bundles on disk. Only tests replace it.
    var livingReader: @Sendable (ScanRoots) -> Set<String> = LivingOwners.identifiers

    public init(
        apps: [InstalledApp] = [],
        unreadableApps: [UnreadableApp] = [],
        running: RunningSnapshot = RunningSnapshot(),
        protectedURLs: some Sequence<URL> = [URL](),
        protectedBundleIDs: some Sequence<String> = [String](),
        selfBundleID: String? = nil,
        selfURL: URL? = nil,
        livingBundleIDs: some Sequence<String> = [String](),
        removedApps: [RemovedApp] = [],
        installedCopies: @escaping @Sendable (String) -> [URL]? = { _ in [] }
    ) {
        self.removedApps = removedApps
        var copies: [String: [URL]] = [:]
        // One bundle listed twice (once from the scan, once as the app being opened, perhaps
        // spelled differently) is one copy, not two.
        var places: Set<String> = []
        for app in apps {
            let place = Paths.real(app.url) ?? app.url.standardizedFileURL.path(percentEncoded: false)
            guard places.insert(place).inserted, let id = app.bundleID?.lowercased() else { continue }
            copies[id, default: []].append(app.url)
        }
        self.copies = copies
        installedBundleIDs = Set(copies.keys).union(unreadableApps.compactMap { $0.bundleID?.lowercased() })
        self.running = running
        protectedPaths = Set(protectedURLs.map { Paths.real($0) ?? $0.standardizedFileURL.path(percentEncoded: false) })
        self.protectedBundleIDs = Set(protectedBundleIDs.map { $0.lowercased() })
        self.selfBundleID = selfBundleID?.lowercased()
        self.selfURL = selfURL
        self.livingBundleIDs = Set(livingBundleIDs.map { $0.lowercased() })
        self.installedCopies = installedCopies
    }

    /// The same context with the services and bundles on disk read in. A removal of several
    /// groups of leftovers does this once and passes the result to every group.
    public func withLivingOwners(roots: ScanRoots) -> SafetyContext {
        var complete = self
        complete.completeLiving(roots: roots)
        return complete
    }

    mutating func completeLiving(roots: ScanRoots) {
        guard !livingIsComplete else { return }
        livingBundleIDs.formUnion(livingReader(roots))
        livingIsComplete = true
    }
}

/// Why an app cannot be removed. For such an app nothing destructive is offered at all,
/// neither its bundle nor its files in the Library.
public enum Protection: Error, Equatable, Sendable {
    case notAnApp
    case systemLocation
    case insideAnotherApp
    case appleProtected
    case winnowItself
    /// The app itself is open.
    case running
    /// Programs from inside the bundle still ran after the removal stopped the app's
    /// background services. Only the removal itself refuses for this, as for the cases below.
    case servicesStillRunning
    /// The app's background services run, and the removal does not take the bundle: they
    /// are not stopped then, and still use the app's files.
    case servicesRunning
    /// Programs run from inside the bundle that no launchd job of the app starts, so they
    /// cannot be stopped. Their paths inside the bundle.
    case unstoppablePrograms([String])
    case userProtected
    /// Whether macOS itself carries an app with this identifier could not be found out.
    case lookupFailed
}

/// Why one item was refused.
public enum SafetyViolation: Error, Equatable, Sendable {
    case appIsProtected(Protection)
    /// The item is not the app's bundle and not directly inside a known Library location.
    case outsideAllowedLocations
    case symbolicLink
    case missing
    /// The name is not built from the app's bundle identifier, or the app shares its files
    /// with another copy, or it is an Apple app whose Library files are never offered.
    case notOwnedByApp
    /// A leftover whose app is on this Mac again, or that something else still uses.
    case ownedByAnotherApp
}

/// The rules for what may go to the Trash. `RemovalEngine.remove` applies them right before
/// an item moves, on the item as it is on disk at that moment.
public struct SafetyPolicy: Sendable {
    public let roots: ScanRoots
    public let context: SafetyContext

    /// Apps that are part of macOS. Most live under /System and are refused for that already;
    /// this list also covers the ones that show up in /Applications.
    public static let appleProtectedBundleIDs: Set<String> = [
        "com.apple.safari", "com.apple.finder", "com.apple.appstore", "com.apple.systempreferences",
        "com.apple.mail", "com.apple.launchpad.launcher", "com.apple.dock", "com.apple.terminal",
        "com.apple.activitymonitor", "com.apple.diskutility", "com.apple.migrateassistant",
        "com.apple.keychainaccess", "com.apple.console", "com.apple.systemevents",
        "com.apple.loginwindow", "com.apple.siri.launcher", "com.apple.exposelauncher",
        "com.apple.timemachine", "com.apple.facetime", "com.apple.mobilesms", "com.apple.ical",
        "com.apple.addressbook", "com.apple.notes", "com.apple.reminders", "com.apple.photos",
        "com.apple.preview", "com.apple.textedit", "com.apple.quicktimeplayerx", "com.apple.music",
        "com.apple.tv", "com.apple.podcasts", "com.apple.maps", "com.apple.findmy",
        "com.apple.passwords", "com.apple.shortcuts", "com.apple.screensharing",
        "com.apple.apps.launcher", "com.apple.phone", "com.apple.games", "com.apple.journal",
    ]

    public init(roots: ScanRoots, context: SafetyContext) {
        self.roots = roots
        self.context = context
    }

    func isInSystemFolder(_ path: String) -> Bool {
        roots.systemFolders.contains { folder in
            let root = Paths.real(folder) ?? folder.path(percentEncoded: false)
            return path == root || Paths.isInside(path, root)
        }
    }

    private func realOrPlain(_ url: URL) -> String {
        Paths.real(url) ?? url.standardizedFileURL.path(percentEncoded: false)
    }

    /// Why this app may not be removed, or nil when it may.
    public func protection(of app: InstalledApp) -> Protection? {
        let status = Paths.status(app.url)
        guard status.exists, status.isDirectory, !status.isSymlink,
              app.url.pathExtension.lowercased() == "app",
              let path = Paths.real(app.url)
        else { return .notAnApp }

        if isInSystemFolder(path) { return .systemLocation }
        // A helper inside another app's bundle is part of that app.
        let parents = URL(filePath: path).deletingLastPathComponent().pathComponents
        if parents.contains(where: { $0.lowercased().hasSuffix(".app") }) { return .insideAnotherApp }

        let id = app.bundleID?.lowercased()
        if let id, Self.appleProtectedBundleIDs.contains(id) { return .appleProtected }
        // A copy of an app that macOS itself carries under a system folder. When that cannot
        // be found out, the app stays.
        if let bundleID = app.bundleID {
            guard let copies = context.installedCopies(bundleID) else { return .lookupFailed }
            if copies.contains(where: { isInSystemFolder(realOrPlain($0)) }) { return .systemLocation }
        }
        if let id, id == context.selfBundleID { return .winnowItself }
        if let own = context.selfURL, Paths.real(own) == path { return .winnowItself }
        // Only the app itself being open refuses here. Its background services do not: the
        // removal stops them right before the bundle moves.
        if context.running.state(ofBundleAt: path, bundleID: id) == .open { return .running }
        if context.protectedPaths.contains(path) { return .userProtected }
        if let id, context.protectedBundleIDs.contains(id) { return .userProtected }
        return nil
    }

    /// What of the app runs, by the snapshot in the context.
    public func runState(of app: InstalledApp) -> RunState {
        guard let path = Paths.real(app.url) else { return .notRunning }
        return context.running.state(ofBundleAt: path, bundleID: app.bundleID?.lowercased())
    }

    /// Whether a running app has this very bundle, not another copy with the same identifier.
    public func isOpenFromThisCopy(_ app: InstalledApp) -> Bool {
        guard let path = Paths.real(app.url) else { return false }
        return context.running.applicationPaths.contains(path)
    }

    /// Whether the app's files in the Library may be offered, and if not, why.
    public enum LibraryOffer: Equatable, Sendable {
        case offered
        /// The app has no identifier that files could be matched on.
        case noUsableIdentifier
        /// An Apple app: its files in the Library are woven into macOS.
        case appleApp
        /// Other copies of the app exist at these places; the files are still in use.
        case otherCopies([URL])
        /// Whether another copy exists could not be found out.
        case unknown
    }

    /// Decided on the app as it is on disk now. The removal asks this once, before the bundle
    /// moves: afterwards the bundle in the Trash would look like another copy.
    ///
    /// A copy counts when it is another scanned app with the same identifier, or a place the
    /// lookup names that exists, is not this app and is not inside a Trash folder (a copy
    /// thrown away earlier does not use the files any more).
    public func libraryOffer(for app: InstalledApp) -> LibraryOffer {
        guard let id = app.bundleID, BundleID.isValid(id) else { return .noUsableIdentifier }
        guard !app.isApple else { return .appleApp }
        guard let found = presentCopies(of: id) else { return .unknown }
        let own = realOrPlain(app.url)
        var seen: Set<String> = [own]
        let others = found.filter { seen.insert(realOrPlain($0)).inserted }
        return others.isEmpty ? .offered : .otherCopies(others)
    }

    /// The places where an app with this identifier is right now: the scanned apps and what
    /// the lookup names, except what is gone and what lies in this user's Trash (an app that
    /// was thrown away is not installed). Nil when the lookup could not answer.
    func presentCopies(of id: String) -> [URL]? {
        guard let found = context.installedCopies(id) else { return nil }
        return ((context.copies[id.lowercased()] ?? []) + found).filter { isPresent($0) && !isInUserTrash($0) }
    }

    /// False only when it is certain that nothing is at the path: looking fails because
    /// there is nothing there, and the volume it would be on is mounted. A path that may not
    /// be looked at, or one on a volume that is not mounted right now, counts as present.
    func isPresent(_ url: URL) -> Bool {
        let error = Paths.lookError(url)
        guard error == ENOENT || error == ENOTDIR else { return true }
        let path = Paths.resolved(url)
        let volumes = Paths.resolved(roots.volumesFolder)
        if Paths.isInside(path, volumes), let volume = path.dropFirst(volumes.count).split(separator: "/").first {
            return !Paths.status(URL(filePath: volumes).appending(path: String(volume))).isDirectory
        }
        return false
    }

    /// True when the path lies inside a Trash folder of this user: `.Trash` in the home
    /// folder, or `.Trashes/<user id>` at the top of the boot volume or of another volume. A
    /// folder that is merely named like one somewhere else does not count.
    func isInUserTrash(_ url: URL) -> Bool {
        let path = Paths.resolved(url)
        if Paths.isInside(path, Paths.resolved(roots.home) + "/.Trash") { return true }
        if Paths.isInside(path, Paths.resolved(bootTrash)) { return true }
        let volumes = Paths.resolved(roots.volumesFolder)
        guard Paths.isInside(path, volumes) else { return false }
        let parts = path.dropFirst(volumes.count).split(separator: "/")
        return parts.count >= 4 && parts[1] == ".Trashes" && parts[2] == String(getuid())
    }

    /// The boot volume's Trash folder of this user.
    private var bootTrash: URL { roots.bootVolume.appending(path: ".Trashes/\(getuid())") }

    /// The item with this identity at the top level of one of this user's Trash folders: the
    /// home folder's, the boot volume's and those of the mounted volumes. Nil when none has it.
    func findInUserTrash(_ identity: FileIdentity) -> URL? {
        let files = FileManager.default
        let volumes = (try? files.contentsOfDirectory(at: roots.volumesFolder, includingPropertiesForKeys: nil, options: [])) ?? []
        let folders = [roots.home.appending(path: ".Trash"), bootTrash]
            + volumes.map { $0.appending(path: ".Trashes/\(getuid())") }
        for folder in folders {
            let entries = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [])) ?? []
            if let entry = entries.first(where: { FileIdentity(of: $0) == identity }) {
                let found = folder.appending(path: entry.lastPathComponent)
                if isInUserTrash(found) { return found }
            }
        }
        return nil
    }

    public func offersLibraryItems(for app: InstalledApp) -> Bool {
        libraryOffer(for: app) == .offered
    }

    /// Whether a name in a location is built from this identifier and no app with a longer
    /// identifier has a better claim to it.
    func owns(_ name: String, rule: LocationRule, bundleID: String) -> Bool {
        claims(MatchRules.match(name: name, bundleID: bundleID, rule: rule), bundleID: bundleID)
    }

    /// Whether a name that fits this identifier in the way `match` says belongs to it: no app
    /// with a longer identifier has a better claim to it.
    func claims(_ match: MatchRules.Match?, bundleID: String) -> Bool {
        switch match {
        case nil:
            return false
        case .exact:
            return true
        case .prefixed(let stem):
            let id = bundleID.lowercased()
            let lower = stem.lowercased()
            if context.installedBundleIDs.contains(where: { $0.count > id.count && BundleID.covers($0, lower) }) {
                return false
            }
            // Apps the scan did not see: ask for every longer identifier the name could stand
            // for. No answer counts as taken.
            let parts = stem.split(separator: ".")
            let own = id.split(separator: ".").count
            guard parts.count > own else { return true }
            for length in (own + 1)...parts.count {
                guard let copies = context.installedCopies(parts.prefix(length).joined(separator: ".")), copies.isEmpty else {
                    return false
                }
            }
            return true
        }
    }

    /// The Library location an item sits directly in, when it sits in one. The folder that
    /// holds the item must really be that location: a link that leads elsewhere does not count.
    func location(of item: RelatedItem) -> LocationRule? {
        guard let library = Paths.real(roots.library),
              let parent = Paths.real(item.url.deletingLastPathComponent())
        else { return nil }
        return MatchRules.all.first { rule in
            rule.kind == item.kind && parent == library + "/" + rule.directory
        }
    }

    /// Throws unless this item may go to the Trash. `app` is the app it is removed with, or nil
    /// for a leftover of an app that is gone.
    ///
    /// These are the checks on the item itself. Whether the app is protected and whether its
    /// Library files may be offered is answered by the removal, once, before the bundle
    /// moves: afterwards the bundle is in the Trash and can no longer be looked at.
    func checkItem(_ item: RelatedItem, of app: InstalledApp?, offersLibraryItems: Bool) throws(SafetyViolation) {
        let status = Paths.status(item.url)
        guard status.exists else { throw .missing }
        guard !status.isSymlink else { throw .symbolicLink }

        if item.kind == .app {
            guard let app, let path = Paths.real(item.url), path == Paths.real(app.url) else {
                throw .outsideAllowedLocations
            }
            return
        }

        let name = item.url.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", let rule = location(of: item) else {
            throw .outsideAllowedLocations
        }
        if let app {
            guard let id = app.bundleID, offersLibraryItems, owns(name, rule: rule, bundleID: id) else {
                throw .notOwnedByApp
            }
        } else {
            // A leftover: it must be tied, by the same rules, to an app the history shows
            // was removed with Winnow, and that app must really be gone.
            guard let owner = Leftovers.owner(of: name, rule: rule, policy: self) else { throw .notOwnedByApp }
            let complete = SafetyPolicy(roots: roots, context: context.withLivingOwners(roots: roots))
            guard Leftovers.isAbandoned(item.url, of: owner, rule: rule, policy: complete) else {
                throw .ownedByAnotherApp
            }
        }
    }

    /// Whether a place something was removed from is a place this app removes from: an app
    /// bundle outside the system folders and outside other bundles, or directly inside the
    /// Library location of its kind. Put back checks the recorded place with this before it
    /// moves anything there.
    func isRemovalPlace(_ url: URL, kind: ItemKind) -> Bool {
        guard !url.pathComponents.contains("..") else { return false }
        let path = Paths.resolved(url)
        if kind == .app {
            let parents = URL(filePath: path).deletingLastPathComponent().pathComponents
            return url.pathExtension.lowercased() == "app" && !isInSystemFolder(path)
                && !parents.contains { $0.lowercased().hasSuffix(".app") }
        }
        let library = Paths.resolved(roots.library)
        let parent = Paths.resolved(url.deletingLastPathComponent())
        return MatchRules.all.contains { $0.kind == kind && parent == library + "/" + $0.directory }
    }
}

/// What an app that was removed with Winnow left behind.
///
/// Winnow does not go looking for leftovers of apps it knows nothing about: a file is only a
/// candidate when the history has the removal of an app and the match rules tie the file to
/// that app's bundle identifier, exactly as they would if the app were still installed.
/// Typical are a part the user kept when removing, and a file the app's helper wrote after.
enum Leftovers {
    /// The removed app a name in a location belongs to, or nil. When the name fits several
    /// removed apps (`com.vendor.app` and `com.vendor.app.helper`), the longest identifier
    /// is the one it is listed under.
    ///
    /// In places whose names stand for app groups (Group Containers, Application Scripts)
    /// the name must also be among the items the history recorded for that app when it was
    /// removed: a group can be shared with apps that are still there.
    static func owner(of name: String, rule: LocationRule, policy: SafetyPolicy) -> RemovedApp? {
        let fitting = policy.context.removedApps.filter { app in
            guard policy.owns(name, rule: rule, bundleID: app.bundleID) else { return false }
            guard rule.leftoverNeedsRecord else { return true }
            return app.attached.contains { $0.kind == rule.kind && $0.name.lowercased() == name.lowercased() }
        }
        return fitting.max { $0.bundleID.count < $1.bundleID.count }
    }

    /// True only when the removed app is really gone and nothing else can still use the
    /// file. Offering a file that something still uses is the dangerous mistake and hiding a
    /// real leftover the harmless one, so every doubt ends in no.
    ///
    /// Not a leftover when the app's identifier:
    /// - belongs to macOS (`BundleID.isSystemOwned`) or is related to Winnow's own;
    /// - equals, extends or is extended by the identifier of an installed, running or
    ///   protected app, of a launch agent or daemon whose program is still there, or of a
    ///   bundle that is no app (preference pane, plug-in, driver, helper tool);
    /// - is that of an app somewhere on this Mac again, also when shortened part by part
    ///   (`com.vendor.app.helper` is also asked as `com.vendor.app`), or that could not be
    ///   found out.
    ///
    /// A group container is shared by a family of apps: it is no leftover either while any
    /// such identifier has the same first three parts as the group's name.
    ///
    /// A launch agent itself is only a leftover when the program it starts is gone.
    static func isAbandoned(_ url: URL, of app: RemovedApp, rule: LocationRule, policy: SafetyPolicy) -> Bool {
        let context = policy.context
        let id = app.bundleID.lowercased()
        guard BundleID.isValid(id), !BundleID.isSystemOwned(id) else { return false }
        if let own = context.selfBundleID, BundleID.related(own, id) { return false }
        var alive = context.installedBundleIDs
        alive.formUnion(context.running.bundleIDs)
        alive.formUnion(context.protectedBundleIDs)
        alive.formUnion(context.livingBundleIDs)
        if alive.contains(where: { BundleID.related($0, id) }) { return false }
        if rule.groupPrefixed {
            let family = BundleID.family(BundleID.strippingGroupPrefixes(url.lastPathComponent).lowercased())
            if alive.contains(where: { BundleID.family($0) == family }) { return false }
        }
        // Asked in the case the history has it in: Launch Services does not fold case.
        var parts = app.bundleID.split(separator: ".")
        while parts.count >= 3 {
            guard let copies = policy.presentCopies(of: parts.joined(separator: ".")), copies.isEmpty else { return false }
            parts.removeLast()
        }
        if rule.kind == .launchAgents, !LivingOwners.programIsMissing(url, volumes: policy.roots.volumesFolder) { return false }
        return true
    }
}

/// Things on this Mac that are no apps but still own files: launch agents and daemons, and
/// bundles such as preference panes, plug-ins, drivers, system extensions and helper tools.
enum LivingOwners {
    /// Their identifiers, lowercased.
    static let identifiers: @Sendable (ScanRoots) -> Set<String> = { roots in
        var ids: Set<String> = []
        for folder in roots.serviceFolders {
            for entry in entries(of: folder) where entry.pathExtension.lowercased() == "plist" {
                // A service whose program is gone is a leftover itself and keeps nothing alive.
                guard !programIsMissing(entry, volumes: roots.volumesFolder) else { continue }
                ids.insert(entry.deletingPathExtension().lastPathComponent.lowercased())
                if let label = plist(entry)?["Label"] as? String { ids.insert(label.lowercased()) }
            }
        }
        for folder in roots.bundleFolders {
            for entry in entries(of: folder) where !read(entry, into: &ids) {
                // No bundle itself: a folder that holds them, such as the numbered folders
                // system extensions sit in. One level, no deeper.
                for inner in entries(of: entry) { _ = read(inner, into: &ids) }
            }
        }
        return ids
    }

    /// Adds what a bundle or tool says about itself. False when it has no Info.plist.
    private static func read(_ entry: URL, into ids: inout Set<String>) -> Bool {
        // A helper tool is a plain file named after its identifier.
        let name = entry.deletingPathExtension().lastPathComponent
        if BundleID.looksLikeIdentifier(name) { ids.insert(name.lowercased()) }
        if BundleID.looksLikeIdentifier(entry.lastPathComponent) { ids.insert(entry.lastPathComponent.lowercased()) }
        var found = false
        for path in ["Contents/Info.plist", "Info.plist", "Resources/Info.plist"] {
            guard let info = plist(entry.appending(path: path)) else { continue }
            found = true
            if let id = info["CFBundleIdentifier"] as? String, !id.isEmpty { ids.insert(id.lowercased()) }
        }
        return found
    }

    private static func entries(of folder: URL) -> [URL] {
        guard Paths.status(folder).isDirectory else { return [] }
        return (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [])) ?? []
    }

    static func plist(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    /// True only when the property list names a program by its full path and nothing is at
    /// that path. An unreadable list or a program that cannot be located counts as present,
    /// and so does a program on a volume that is not mounted right now: it is away, not gone.
    static func programIsMissing(_ service: URL, volumes: URL) -> Bool {
        guard let root = plist(service) else { return false }
        let program = root["Program"] as? String ?? (root["ProgramArguments"] as? [String])?.first
        guard let program, program.hasPrefix("/") else { return false }
        if FileManager.default.fileExists(atPath: program) { return false }
        let mounts = Paths.resolved(volumes)
        let path = Paths.resolved(URL(filePath: program))
        if Paths.isInside(path, mounts), let volume = path.dropFirst(mounts.count).split(separator: "/").first {
            let mounted = Paths.status(URL(filePath: mounts).appending(path: String(volume))).isDirectory
            if !mounted { return false }
        }
        return true
    }
}
