import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers
import WinnowKit

/// The screens in the sidebar.
enum Screen: String, Hashable, CaseIterable, Identifiable {
    case allApps
    case largeApps
    case unusedApps
    case leftovers
    case history

    var id: Self { self }

    var title: String {
        switch self {
        case .allApps: L("All apps")
        case .largeApps: L("Large apps")
        case .unusedApps: L("Not used for a long time")
        case .leftovers: L("Leftovers")
        case .history: L("History")
        }
    }

    var systemImage: String {
        switch self {
        case .allApps: "square.grid.2x2"
        case .largeApps: "chart.bar"
        case .unusedApps: "clock"
        case .leftovers: "square.3.layers.3d"
        case .history: "clock.arrow.circlepath"
        }
    }

    var listsApps: Bool {
        self == .allApps || self == .largeApps || self == .unusedApps
    }
}

/// A message for the user when something did not go as asked.
struct Notice: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    /// A permission the message asks for; the notice offers to open its page in System
    /// Settings.
    var permission: Permission?
}

/// One app opened to look at its parts.
@Observable
final class DetailModel: Identifiable {
    let app: InstalledApp
    var items: [RelatedItem] = []
    var selection: Set<URL> = []
    /// Why nothing of this app can be removed, or nil when it can.
    var protection: Protection?
    /// Whether the app's files in the Library are offered, and if not, why.
    var offer = SafetyPolicy.LibraryOffer.offered
    /// Whether the app itself is open, or only its background services run.
    var runState = RunState.notRunning
    /// Whether this very copy is the one that is open, so Quit can ask it to quit.
    var isOpenHere = false
    /// Whether this user may not move the app itself (it belongs to the system), so macOS asks
    /// for an administrator password when it moves to the Trash.
    var needsAdministrator = false
    /// Its parts in the Mac's own Library. Listed only, never offered.
    var adminParts: [AdminPart] = []
    var isLoading = true

    init(app: InstalledApp) {
        self.app = app
    }

    var selectedItems: [RelatedItem] { items.filter { selection.contains($0.url) } }
    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
}

/// What the success screen shows after a removal.
struct RemovalSummary: Identifiable {
    let id = UUID()
    /// The app that was removed, or nil when leftovers were.
    var appName: String?
    var records: [RemovalRecord]
    var diskFree: Int64?

    var freed: Int64 { records.reduce(0) { $0 + $1.size } }
    var parts: Int { records.reduce(0) { $0 + $1.items.count } }
}

/// A removal waiting for the user's yes.
struct PendingRemoval: Identifiable {
    enum Target {
        case app(DetailModel)
        case leftovers([LeftoverGroup])
        /// What Undo put back, to be moved again.
        case redo(RedoRequest)
    }

    let id = UUID()
    var target: Target
    var title: String
    var message: String
}

/// A removal that was put back with Undo and can be done again with Redo.
struct RedoRequest {
    var name: String?
    var bundleID: String?
    var items: [RelatedItem]
    /// A removal of leftovers stays one when it is done again: it is never turned into the
    /// removal of an app that happens to be installed by now.
    var isLeftovers: Bool
    /// What the record of the removal knew of the app's Library items, to record it again.
    var attached: [AttachedName]
}

enum AppInfo {
    static let bundleID = "io.github.sherinbloemendaal.winnow"
    static let repository = URL(string: "https://github.com/SherinBloemendaal/winnow")!

    static var version: String {
        let info = Bundle.main.infoDictionary
        guard let short = info?["CFBundleShortVersionString"] as? String else { return L("Development build") }
        guard let build = info?["CFBundleVersion"] as? String, build != short else { return short }
        return "\(short) (\(build))"
    }
}

/// Everything the app reads from or writes to outside itself. The app runs on `live`; tests
/// pass temporary folders, a fake trash and fake answers, so they never touch the real Mac.
struct AppEnvironment {
    var roots: ScanRoots
    var historyFile: URL
    var storage: any SettingsStorage
    var trash: any Trashing
    /// Moves an app's bundle that this user may not move, after macOS asked for an
    /// administrator password, and puts it back.
    var privilegedTrash: any PrivilegedTrashing
    /// Every app with this identifier anywhere on this Mac; nil when that cannot be told.
    var installedCopies: @Sendable (String) -> [URL]?
    /// What runs right now. Also read off the main thread, right before a bundle moves.
    var running: @Sendable () -> RunningSnapshot
    /// Stops an app's launchd jobs right before its bundle moves.
    var services: any ServiceStopping
    /// The path of the program a process runs, by its id.
    var programOfPID: @Sendable (Int32) -> String?
    /// Asks the running copies of an app to quit, the way Quit in its menu does.
    var quit: (InstalledApp) -> Void
    var lastUsed: @Sendable (URL) -> Date?
    var volume: @Sendable (URL) throws -> DiskSpace.VolumeFacts
    /// The time. Tests pass their own to let history records expire.
    var now: () -> Date = { .now }
    var selfBundleID: String
    var selfURL: URL?
    /// Whether Winnow has Full Disk Access. Tests pass their own answer.
    var hasFullDiskAccess: () -> Bool = { FullDiskAccess.isGranted }
    /// Opens a page of System Settings.
    var openSettings: (URL) -> Void = { NSWorkspace.shared.open($0) }

    static var live: AppEnvironment {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let userLibrary = home.appending(path: "Library")
        let macLibrary = URL(filePath: "/Library")
        // Places where things that are no apps keep a bundle or a tool with an identifier.
        // System extensions sit one folder deeper; the reader looks there by itself.
        let bundlePlaces = [
            "PreferencePanes", "Internet Plug-Ins", "QuickLook", "Services", "Input Methods", "Screen Savers",
            "Frameworks", "Extensions", "PrivilegedHelperTools", "SystemExtensions", "DriverExtensions",
            "CoreMediaIO/Plug-Ins/DAL", "Audio/Plug-Ins/Components", "Audio/Plug-Ins/VST", "Audio/Plug-Ins/VST3",
            "Audio/Plug-Ins/HAL", "Audio/Plug-Ins/CLAP", "Audio/MIDI Drivers", "Spotlight",
            "Security/SecurityAgentPlugins", "Printers", "ColorPickers", "Mail/Bundles",
        ]
        return AppEnvironment(
            roots: ScanRoots(
                home: home,
                applicationFolders: [URL(filePath: "/Applications"), home.appending(path: "Applications")],
                systemFolders: [URL(filePath: "/System")],
                serviceFolders: [
                    userLibrary.appending(path: "LaunchAgents"),
                    macLibrary.appending(path: "LaunchAgents"),
                    macLibrary.appending(path: "LaunchDaemons"),
                ],
                bundleFolders: bundlePlaces.flatMap { [userLibrary.appending(path: $0), macLibrary.appending(path: $0)] },
                macLibrary: macLibrary
            ),
            historyFile: URL.applicationSupportDirectory.appending(path: "Winnow/history.json"),
            storage: UserDefaults.standard,
            trash: SystemTrash(),
            privilegedTrash: FinderTrash(),
            installedCopies: AppEnvironment.launchServicesCopies,
            running: {
                let running = NSWorkspace.shared.runningApplications
                return RunningSnapshot(
                    bundleIDs: running.compactMap(\.bundleIdentifier),
                    bundleURLs: running.compactMap(\.bundleURL),
                    // Also what launchd started without it being an app: agents and helpers.
                    executablePaths: ProcessPaths.all()
                )
            },
            services: LaunchctlServices(),
            programOfPID: ProcessPaths.systemPath,
            quit: AppEnvironment.terminate,
            lastUsed: AppScanner.spotlightLastUsed,
            volume: DiskSpace.systemVolume,
            selfBundleID: Bundle.main.bundleIdentifier ?? AppInfo.bundleID,
            selfURL: Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.bundleURL : nil
        )
    }
}

extension AppEnvironment {
    /// Asks the running app with this very bundle to quit; a copy elsewhere is left alone.
    /// Never forced: the app may ask to save first, or refuse.
    static func terminate(_ app: InstalledApp) {
        let path = app.url.resolvingSymlinksInPath().path(percentEncoded: false)
        for running in NSWorkspace.shared.runningApplications
        where running.bundleURL?.resolvingSymlinksInPath().path(percentEncoded: false) == path {
            running.terminate()
        }
    }

    /// Launch Services knows every app on this Mac, wherever it is.
    static let launchServicesCopies: @Sendable (String) -> [URL]? = { id in
        var error: Unmanaged<CFError>?
        let found = LSCopyApplicationURLsForBundleIdentifier(id as CFString, &error)?.takeRetainedValue() as? [URL]
        let failure = error?.takeRetainedValue()
        return launchServicesAnswer(
            found: found,
            errorDomain: failure.map { CFErrorGetDomain($0) as String },
            errorCode: failure.map { Int(CFErrorGetCode($0)) }
        )
    }

    /// What an answer of Launch Services means. A list is the apps. Nothing with the error
    /// "application not found" means there is none. Anything else (another error, or nothing
    /// without an error) is no answer: nil, and whoever asked takes the careful side.
    nonisolated static func launchServicesAnswer(found: [URL]?, errorDomain: String?, errorCode: Int?) -> [URL]? {
        if let found { return found }
        guard errorDomain == NSOSStatusErrorDomain, errorCode == Int(kLSApplicationNotFoundErr) else { return nil }
        return []
    }
}

@Observable
final class AppModel {
    let settings: AppSettings
    let roots: ScanRoots
    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let historyStore: HistoryStore

    var screen: Screen
    var detail: DetailModel?
    var removed: RemovalSummary?

    private(set) var apps: [InstalledApp] = []
    /// Folders named like an app that cannot be read as one. Never listed, never removable,
    /// but counted as installed when leftovers are looked for.
    private(set) var unreadableApps: [UnreadableApp] = []
    /// True while a scan reads the apps, the leftovers and the open app's parts again. The
    /// sizes are measured after it, row by row.
    private(set) var isScanning = false
    /// True once the first scan has read the apps. Until then the lists show the loader.
    private(set) var hasScanned = false
    /// True once every app found by a scan has its size, so the large apps can be counted.
    private(set) var hasMeasured = false
    var sort = AppSort.size
    var search = ""
    /// Counts up each time Find is chosen, so the list puts the cursor in the search field.
    var searchRequests = 0

    private(set) var leftovers: [LeftoverGroup] = []
    /// True once the leftovers were looked for. Until then that screen shows the loader.
    private(set) var hasScannedLeftovers = false
    /// The checked groups, by `LeftoverGroup.id`. Nothing is ever checked for the user.
    var leftoverSelection: Set<String> = []

    private(set) var history: [RemovalRecord] = []
    /// True when the history file is damaged and could not be moved aside. Nothing is saved
    /// over it then.
    private(set) var historyIsLocked = false
    /// The removals that still have items in the Trash.
    private(set) var restorable: Set<UUID> = []
    private(set) var redo: RedoRequest?
    /// The removals made since the app started, oldest first. Undo only reaches these.
    private var sessionRemovals: [UUID] = []
    /// Which of those were removals of leftovers.
    private var sessionLeftoverRemovals: Set<UUID> = []

    private(set) var disk: DiskSpace?
    private(set) var isWorking = false
    /// Whether the main window has the keyboard. The menu items that change files only work
    /// then, so a shortcut typed in Settings never removes anything.
    var isMainWindowKey = false
    var notice: Notice?
    var pending: PendingRemoval?
    /// Whether the permissions sheet shows. It shows while a permission is missing, at the
    /// launch and whenever Winnow becomes active, and closes with Continue once both are on.
    private(set) var isShowingPermissions = false
    /// Whether Winnow has Full Disk Access, as read when Winnow last became active.
    private(set) var hasFullDiskAccess = false
    /// Whether the user opened App Management in System Settings since the launch. Only then
    /// can they say it is on.
    private(set) var openedAppManagement = false

    @ObservationIgnored private var scanGeneration = 0
    @ObservationIgnored private var hasStarted = false
    /// An app opened before the first scan was done; its parts are read once the scan is.
    @ObservationIgnored private var waitingToOpen: InstalledApp?
    @ObservationIgnored private var idleActions: [() -> Void] = []

    init(environment: AppEnvironment = .live) {
        self.environment = environment
        settings = AppSettings(storage: environment.storage)
        roots = environment.roots
        historyStore = HistoryStore(file: environment.historyFile)
        screen = settings.startScreen
        refreshPermissions()
    }

    // MARK: - Permissions

    func isGranted(_ permission: Permission) -> Bool {
        switch permission {
        case .appManagement: settings.confirmedAppManagement
        case .fullDiskAccess: hasFullDiskAccess
        }
    }

    var hasAllPermissions: Bool { Permission.allCases.allSatisfy(isGranted) }

    /// Reads Full Disk Access again and shows the permissions sheet when a permission is
    /// missing. Winnow cannot be used without them.
    func refreshPermissions() {
        hasFullDiskAccess = environment.hasFullDiskAccess()
        if !hasAllPermissions { isShowingPermissions = true }
    }

    func openSettings(for permission: Permission) {
        if permission == .appManagement { openedAppManagement = true }
        environment.openSettings(permission.settingsURL)
    }

    /// The user says App Management is on. Only after its page was opened.
    func confirmAppManagement() {
        guard openedAppManagement else { return }
        settings.confirmedAppManagement = true
    }

    /// Continue in the permissions sheet: it closes once both permissions are on.
    func finishPermissions() {
        guard hasAllPermissions else { return }
        isShowingPermissions = false
    }

    // MARK: - What the lists show

    /// Whether the detail of an app or the success screen covers the lists.
    var isFocused: Bool { detail != nil || removed != nil }

    /// The apps the lists may show. Apps that belong to macOS are never in it; other Apple
    /// apps only when the user asked for them.
    var listedApps: [InstalledApp] {
        apps.filter { app in
            if partsOfMacOS.contains(app.url) { return false }
            return settings.showAppleApps || !app.isApple
        }
    }

    /// Worked out once per scan: the check looks at the disk.
    private var partsOfMacOS: Set<URL> = []

    func apps(in screen: Screen) -> [InstalledApp] {
        switch screen {
        case .largeApps:
            listedApps.filter { AppFilter.isLarge($0, thresholdBytes: Int64(settings.largeThreshold.rawValue)) }
        case .unusedApps:
            listedApps.filter { AppFilter.isLongUnused($0, months: settings.unusedPeriod.rawValue) }
        default:
            listedApps
        }
    }

    /// The apps of the current screen that match the search, in the chosen order.
    var visibleApps: [InstalledApp] {
        sort.sorted(apps(in: screen).filter { AppFilter.matches($0, search: search) })
    }

    /// The count in the sidebar, or nil while it is not known yet: a count is never shown
    /// before the scan it comes from is done, so it does not climb or jump while the app opens.
    func badge(for screen: Screen) -> Int? {
        switch screen {
        case .allApps, .unusedApps: hasScanned ? apps(in: screen).count : nil
        case .largeApps: hasMeasured ? apps(in: screen).count : nil
        case .leftovers: hasScannedLeftovers ? leftovers.count : nil
        case .history: nil
        }
    }

    var appsSize: Int64 { apps.reduce(0) { $0 + ($1.size ?? 0) } }

    var selectedLeftovers: [LeftoverGroup] { leftovers.filter { leftoverSelection.contains($0.id) } }

    // MARK: - Navigation

    func show(_ screen: Screen) {
        detail = nil
        removed = nil
        self.screen = screen
    }

    func closeDetail() {
        detail = nil
    }

    func finishRemoved() {
        removed = nil
    }

    func find() {
        if !screen.listsApps || isFocused { show(.allApps) }
        searchRequests += 1
    }

    // MARK: - Reading

    /// Called when the window opens.
    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        loadHistory()
        refresh()
    }

    /// Whether a refresh may start now. Not while a scan runs, and not while a removal or a
    /// put back runs or waits for the user's yes: those read everything again themselves when
    /// they are done, and a scan halfway would change what they act on.
    var canRefresh: Bool { !isScanning && !isWorking && pending == nil }

    /// A refresh of a screen that already shows what it found: the toolbar shows it runs,
    /// the list stays.
    var isRefreshing: Bool { isScanning && hasScanned }

    /// The Refresh button and View > Refresh: reads the apps, the disk, the leftovers and the
    /// open app's parts again, then measures the apps. What the user chose stays: the screen,
    /// the search, and the checked leftovers and parts that are still there.
    @discardableResult
    func refresh() -> Task<Void, Never>? {
        guard canRefresh else { return nil }
        // Set here and not only in the task, so the button is off before the task starts.
        isScanning = true
        return Task { await reload() }
    }

    func reload() async {
        scanGeneration += 1
        let generation = scanGeneration
        isScanning = true
        refreshDisk()
        // A newer scan took over: it ends the scanning state when it is done.
        guard let found = await rescanApps(generation: generation) else { return }
        hasScanned = true
        if let app = waitingToOpen {
            waitingToOpen = nil
            await showDetail(of: app)
        } else {
            await rereadDetail(generation: generation)
        }
        guard generation == scanGeneration else { return }
        await scanLeftovers(generation: generation)
        guard generation == scanGeneration else { return }
        isScanning = false
        Task { await measureSizes(of: found, generation: generation) }
    }

    /// Reads the apps and the folders that only look like apps from disk. Nil when a newer
    /// scan started meanwhile.
    private func rescanApps(generation: Int) async -> [InstalledApp]? {
        let scanner = AppScanner(roots: roots, lastUsed: environment.lastUsed)
        var (found, unreadable) = await FileWork.run { (scanner.scan(), scanner.unreadableApps()) }
        guard generation == scanGeneration else { return nil }
        unreadableApps = unreadable
        // Sizes that were measured before stay until the new measurement comes in.
        let known = Dictionary(apps.map { ($0.url, $0.size) }, uniquingKeysWith: { first, _ in first })
        for index in found.indices {
            found[index].size = known[found[index].url] ?? nil
        }
        // Without an answer about what macOS itself carries, nothing is taken off the list
        // here; such an app shows as not removable when it is opened.
        let policy = SafetyPolicy(roots: roots, context: SafetyContext(installedCopies: environment.installedCopies))
        partsOfMacOS = Set(found.filter { app in
            let protection = policy.protection(of: app)
            return protection == .systemLocation || protection == .appleProtected
        }.map(\.url))
        apps = found
        return found
    }

    private func measureSizes(of found: [InstalledApp], generation: Int) async {
        for app in found {
            let size = await FileWork.run { DiskUsage.measure(app.url).bytes }
            guard generation == scanGeneration else { return }
            if let index = apps.firstIndex(where: { $0.url == app.url }) {
                apps[index].size = size
            }
        }
        hasMeasured = true
    }

    /// Reads the parts of the open app again. The parts the user checked stay checked when
    /// they are still there; a part that is new is checked as when the app was opened. An app
    /// that is gone from the disk closes.
    private func rereadDetail(generation: Int) async {
        guard let model = detail, !model.isLoading else { return }
        guard FileManager.default.fileExists(atPath: model.app.url.path(percentEncoded: false)) else {
            detail = nil
            return
        }
        let app = model.app
        let context = safetyContext(including: app)
        let policy = SafetyPolicy(roots: roots, context: context)
        let protection = policy.protection(of: app)
        let offer = policy.libraryOffer(for: app)
        let runState = policy.runState(of: app)
        let isOpenHere = policy.isOpenFromThisCopy(app)
        let finder = RelatedItemFinder(roots: roots)
        let adminFinder = AdminPartFinder(roots: roots)
        let checked = settings.checkedKinds
        let (items, adminParts) = await FileWork.run { (finder.items(for: app, context: context), adminFinder.parts(for: app, context: context)) }
        // The user may have closed the app or opened another one meanwhile. And what a
        // removal asks about or carries out never changes under it: the parts stay as they
        // were when it was asked for.
        guard generation == scanGeneration, detail === model, !isWorking, pending == nil else { return }
        let before = Set(model.items.map(\.url))
        let found = Set(items.map(\.url))
        let added = items.filter { !before.contains($0.url) && checked.contains($0.kind) }.map(\.url)
        // An app that could not be removed before (it was open, say) starts as when it was
        // opened: nothing could be checked then.
        let wasLocked = model.protection != nil
        model.protection = protection
        model.offer = offer
        model.runState = runState
        model.isOpenHere = isOpenHere
        model.needsAdministrator = !environment.trash.canMove(app.url)
        model.adminParts = adminParts
        model.items = items
        if protection != nil {
            model.selection = []
        } else if wasLocked {
            model.selection = Set(items.filter { checked.contains($0.kind) }.map(\.url))
        } else {
            model.selection = model.selection.intersection(found).union(added)
        }
    }

    private func scanLeftovers(generation: Int) async {
        let finder = LeftoverFinder(roots: roots)
        let context = safetyContext()
        let groups = await FileWork.run { finder.groups(context: context) }
        guard generation == scanGeneration else { return }
        // The history may have been cleared or shortened while the scan ran: only groups of
        // apps it still has are listed.
        let remembered = rememberedApps
        leftovers = groups.filter { remembered.contains($0.id) }
        // Every group starts unchecked: the user may have kept that part on purpose. Only
        // choices the user made stay.
        leftoverSelection.formIntersection(groups.map(\.id))
        hasScannedLeftovers = true
    }

    private func refreshDisk() {
        do {
            disk = try DiskSpace.read(at: roots.home, using: environment.volume)
        } catch {
            disk = nil
            notice = Notice(title: L("The disk could not be read"), message: error.localizedDescription)
        }
    }

    /// Reads the history file. A damaged file is never overwritten: the store moves it aside
    /// first, and when even that fails the history is locked for this session.
    func loadHistory() {
        do {
            let load = try historyStore.load()
            history = HistoryStore.pruned(load.records, retentionDays: settings.historyRetention.days, now: environment.now())
            if history.count != load.records.count { saveHistory() }
            if let aside = load.movedAside {
                notice = Notice(
                    title: L("The history was damaged"),
                    message: L("Winnow kept what it could still read and moved the damaged file to \(Format.path(aside)). Nothing was deleted.")
                )
            }
        } catch {
            historyIsLocked = true
            notice = Notice(
                title: L("The history could not be read"),
                message: L("\(Format.path(error.file)) is damaged and could not be moved aside (\(error.reason)). Winnow leaves the file as it is and does not save removals until this is solved.")
            )
        }
        refreshRestorable()
    }

    /// The app came to the front: apps are installed and removed and the Trash is emptied
    /// while it was not, so everything is read again, the same way as Refresh. Not while a
    /// removal runs, since that ends with a fresh read of its own, and not while a scan runs.
    @discardableResult
    func becameActive() -> Task<Void, Never>? {
        refreshPermissions()
        refreshRestorable()
        guard hasScanned else { return nil }
        return refresh()
    }

    /// Looks again which removals are still in the Trash. The Trash changes outside the app.
    func refreshRestorable() {
        restorable = Set(history.filter { !$0.itemsInTrash.isEmpty }.map(\.id))
    }

    private func saveHistory() {
        history = HistoryStore.pruned(history.sorted { $0.date > $1.date }, retentionDays: settings.historyRetention.days, now: environment.now())
        refreshRestorable()
        // Leftovers are only listed for apps the history still has. A record that was cleared
        // or expired takes its leftovers off the list at once.
        let remembered = rememberedApps
        leftovers.removeAll { !remembered.contains($0.id) }
        leftoverSelection.formIntersection(leftovers.map(\.id))
        guard !historyIsLocked else { return }
        do {
            try historyStore.save(history)
        } catch {
            notice = Notice(title: L("The history could not be saved"), message: error.localizedDescription)
        }
    }

    /// Whether the history may be cleared or shortened now. Not while a removal or a put back
    /// runs: that work writes the history itself and would bring back what was just cleared.
    var canChangeHistory: Bool { !isWorking }

    /// The history as far as the retention setting keeps it at this moment. A record expires
    /// by the clock, also while the app stays open.
    private var currentHistory: [RemovalRecord] {
        HistoryStore.pruned(history, retentionDays: settings.historyRetention.days, now: environment.now())
    }

    /// The lowercased identifiers of the apps the history still shows as removed with Winnow.
    private var rememberedApps: Set<String> {
        Set(HistoryStore.removedApps(in: currentHistory).map { $0.bundleID.lowercased() })
    }

    /// Applies a new retention from Settings. While work runs nothing happens here; the
    /// history is saved with the retention of that moment when the work ends.
    func applyRetention() {
        guard canChangeHistory else { return }
        saveHistory()
    }

    /// Empties the list. What is in the Trash stays there.
    func clearHistory() {
        guard canChangeHistory else { return }
        history = []
        sessionRemovals = []
        sessionLeftoverRemovals = []
        redo = nil
        saveHistory()
    }

    /// The facts outside the file system that the safety rules need, read now.
    private func safetyContext(including extra: InstalledApp? = nil) -> SafetyContext {
        var known = apps
        if let extra, !known.contains(where: { $0.url == extra.url }) { known.append(extra) }
        return SafetyContext(
            apps: known,
            unreadableApps: unreadableApps,
            running: environment.running(),
            protectedURLs: settings.protectedApps.map(\.url),
            protectedBundleIDs: settings.protectedApps.compactMap(\.bundleID),
            selfBundleID: environment.selfBundleID,
            selfURL: environment.selfURL,
            removedApps: HistoryStore.removedApps(in: currentHistory),
            installedCopies: environment.installedCopies
        )
    }

    // MARK: - Opening an app

    /// Dropped files: the first app among them opens.
    @discardableResult
    func open(_ urls: [URL]) -> Bool {
        let scanner = AppScanner(roots: roots, lastUsed: environment.lastUsed)
        guard let app = urls.lazy.compactMap({ scanner.app(at: $0) }).first else {
            notice = Notice(title: L("That is not an app"), message: L("Drop an app from Finder to see its parts."))
            return false
        }
        open(app)
        return true
    }

    func chooseApp() {
        let panel = NSOpenPanel()
        panel.title = L("Choose app")
        panel.prompt = L("Choose")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = roots.applicationFolders.first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open([url])
    }

    /// Opens an app's parts. Before the first scan is done the app waits: which files are
    /// its own can only be told once every installed app is known.
    func open(_ app: InstalledApp) {
        guard hasScanned else {
            waitingToOpen = app
            return
        }
        Task { await showDetail(of: app) }
    }

    func showDetail(of opened: InstalledApp) async {
        // The size measured for the list is reused until the parts are read.
        var known = opened
        if known.size == nil { known.size = apps.first { $0.url == opened.url }?.size }
        let app = known
        let model = DetailModel(app: app)
        let context = safetyContext(including: app)
        let policy = SafetyPolicy(roots: roots, context: context)
        model.protection = policy.protection(of: app)
        model.offer = policy.libraryOffer(for: app)
        model.runState = policy.runState(of: app)
        model.isOpenHere = policy.isOpenFromThisCopy(app)
        model.needsAdministrator = !environment.trash.canMove(app.url)
        removed = nil
        detail = model
        let finder = RelatedItemFinder(roots: roots)
        let adminFinder = AdminPartFinder(roots: roots)
        let checked = settings.checkedKinds
        let (items, adminParts) = await FileWork.run { (finder.items(for: app, context: context), adminFinder.parts(for: app, context: context)) }
        model.items = items
        model.adminParts = adminParts
        model.selection = model.protection == nil
            ? Set(items.filter { checked.contains($0.kind) }.map(\.url))
            : []
        model.isLoading = false
    }

    /// The Quit button in the notice of an app that is open from this very copy: asks it to
    /// quit, then reads its state again once it has, or after a few seconds when it has not
    /// (it may be asking to save, or refuse).
    @discardableResult
    func quitOpenApp() -> Task<Void, Never>? {
        guard let model = detail, model.protection == .running, model.isOpenHere else { return nil }
        let app = model.app
        environment.quit(app)
        let running = environment.running
        return Task {
            for _ in 0..<20 {
                let snapshot = running()
                let policy = SafetyPolicy(roots: roots, context: SafetyContext(running: snapshot))
                if !policy.isOpenFromThisCopy(app) { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard detail === model else { return }
            await refresh()?.value
        }
    }

    // MARK: - What the menus and buttons act on

    var canShowInFinder: Bool {
        if removed != nil { return false }
        if detail != nil { return true }
        return screen == .leftovers && !selectedLeftovers.isEmpty
    }

    func showInFinder() {
        if let detail {
            Reveal.inFinder([detail.app.url])
        } else if screen == .leftovers {
            Reveal.inFinder(selectedLeftovers.flatMap { $0.items.map(\.url) })
        }
    }

    var canSelect: Bool {
        if removed != nil { return false }
        if let detail { return detail.protection == nil && !detail.items.isEmpty }
        return screen == .leftovers && !leftovers.isEmpty
    }

    func selectAll() {
        if let detail {
            guard detail.protection == nil else { return }
            detail.selection = Set(detail.items.map(\.url))
        } else if screen == .leftovers {
            leftoverSelection = Set(leftovers.map(\.id))
        }
    }

    func deselectAll() {
        if let detail {
            detail.selection = []
        } else if screen == .leftovers {
            leftoverSelection = []
        }
    }

    var canMoveToTrash: Bool {
        if removed != nil || isWorking { return false }
        if let detail { return detail.protection == nil && !detail.selection.isEmpty }
        return screen == .leftovers && !selectedLeftovers.isEmpty
    }

    // MARK: - The menu bar

    /// The menu items that change files or the selection only work while the main window has
    /// the keyboard. The check is here, in what the menu calls, and not only in whether an
    /// item is greyed out: a shortcut can arrive before the menu has caught up.
    var menuCanMoveToTrash: Bool { isMainWindowKey && canMoveToTrash }
    var menuCanUndo: Bool { isMainWindowKey && canUndo }
    var menuCanRedo: Bool { isMainWindowKey && canRedo }
    var menuCanSelect: Bool { isMainWindowKey && canSelect }

    @discardableResult
    func menuMoveToTrash() -> Task<Void, Never>? {
        isMainWindowKey ? moveToTrash() : nil
    }

    @discardableResult
    func menuUndo() -> Task<Void, Never>? {
        isMainWindowKey ? undo() : nil
    }

    @discardableResult
    func menuRedo() -> Task<Void, Never>? {
        isMainWindowKey ? redoRemoval() : nil
    }

    func menuSelectAll() {
        if isMainWindowKey { selectAll() }
    }

    func menuDeselectAll() {
        if isMainWindowKey { deselectAll() }
    }

    // MARK: - Removing

    /// The Move to Trash button and menu item.
    @discardableResult
    func moveToTrash() -> Task<Void, Never>? {
        guard canMoveToTrash else { return nil }
        if let detail {
            return submit(.app(detail), name: detail.app.name, count: detail.selection.count, size: detail.selectedSize)
        }
        let groups = selectedLeftovers
        return submit(
            .leftovers(groups),
            name: nil,
            count: groups.reduce(0) { $0 + $1.items.count },
            size: groups.reduce(0) { $0 + $1.size }
        )
    }

    /// The one way into a removal, for the button, the menu item and Redo alike: asks first
    /// when the user wants that, and always when the history cannot be saved, because the
    /// removal will then not be in History later.
    private func submit(_ target: PendingRemoval.Target, name: String?, count: Int, size: Int64) -> Task<Void, Never>? {
        let facts = L("\(Format.parts(count)), \(Format.bytes(size)). You can put everything back from History or from the Trash.")
        let unrecorded = L("\(Format.parts(count)), \(Format.bytes(size)). The history cannot be saved right now, so this removal will not be recorded. After you quit Winnow you can only put it back from the Trash yourself.")
        var message = historyIsLocked ? unrecorded : facts
        if let app = bundleToMove(target) {
            if freshRunState(of: app) == .backgroundOnly {
                message += " " + L("Winnow first stops the background services of \(app.name). They stay stopped until you open \(app.name) again or log in again.")
            }
            if !environment.trash.canMove(app.url) {
                message += " " + L("macOS asks for an administrator password to move \(app.name) to the Trash.")
            }
        }
        let request = PendingRemoval(
            target: target,
            title: name.map { L("Move \($0) to the Trash?") } ?? L("Move these leftovers to the Trash?"),
            message: message
        )
        guard !settings.confirmBeforeRemoving, !historyIsLocked else {
            pending = request
            return nil
        }
        return remove(request)
    }

    /// The app whose bundle the removal would move, read from disk, or nil for none.
    private func bundleToMove(_ target: PendingRemoval.Target) -> InstalledApp? {
        switch target {
        case .app(let model):
            return model.selectedItems.contains { $0.kind == .app } ? model.app : nil
        case .leftovers:
            return nil
        case .redo(let redo):
            guard !redo.isLeftovers, let bundle = redo.items.first(where: { $0.kind == .app }) else { return nil }
            return AppScanner(roots: roots, lastUsed: environment.lastUsed).app(at: bundle.url)
        }
    }

    /// What of the app runs right now, read when a removal is asked for: services may have
    /// started since its detail was opened. The open detail shows it too.
    private func freshRunState(of app: InstalledApp) -> RunState {
        let state = SafetyPolicy(roots: roots, context: SafetyContext(running: environment.running())).runState(of: app)
        if let detail, detail.app.url == app.url { detail.runState = state }
        return state
    }

    /// Carries out a removal the user agreed to.
    @discardableResult
    func remove(_ request: PendingRemoval) -> Task<Void, Never> {
        pending = nil
        return Task { await perform(request) }
    }

    /// One call of the removal engine.
    private struct Job: Sendable {
        var items: [RelatedItem]
        var app: InstalledApp?
        var name: String?
        var bundleID: String?
        var attached: [AttachedName] = []
    }

    private func perform(_ request: PendingRemoval) async {
        guard !isWorking else { return }
        isWorking = true
        // Leftovers are judged by what is installed now, not by the list of apps as it was
        // when the leftovers were found: an app may have come back since.
        var removesLeftovers = false
        switch request.target {
        case .app: break
        case .leftovers: removesLeftovers = true
        case .redo(let redo): removesLeftovers = redo.isLeftovers
        }
        if removesLeftovers {
            scanGeneration += 1
            _ = await rescanApps(generation: scanGeneration)
        }
        let jobs: [Job]
        let context: SafetyContext
        let appName: String?
        switch request.target {
        case .app(let model):
            let app = model.app
            // Every Library item found for the app goes into the record, also what stays:
            // that is how a part the user kept is recognised as a leftover later.
            let attached = model.items.filter { $0.kind != .app }.map { AttachedName(kind: $0.kind, name: $0.url.lastPathComponent) }
            jobs = [Job(items: model.selectedItems, app: app, name: app.name, bundleID: app.bundleID, attached: attached)]
            context = safetyContext(including: app)
            appName = app.name
        case .leftovers(let groups):
            jobs = groups.map { Job(items: $0.items, app: nil, name: $0.name, bundleID: $0.ownerID) }
            context = safetyContext()
            appName = nil
        case .redo(let redo):
            var app: InstalledApp?
            if !redo.isLeftovers {
                let scanner = AppScanner(roots: roots, lastUsed: environment.lastUsed)
                let bundle = redo.items.first { $0.kind == .app }.flatMap { scanner.app(at: $0.url) }
                app = bundle ?? apps.first { $0.bundleID != nil && $0.bundleID?.lowercased() == redo.bundleID?.lowercased() }
            }
            jobs = [Job(items: redo.items, app: app, name: redo.name, bundleID: redo.bundleID, attached: redo.attached)]
            context = safetyContext(including: app)
            appName = redo.isLeftovers ? nil : redo.name
        }
        let isLeftovers = jobs.contains { $0.app == nil }

        let engine = RemovalEngine(
            roots: roots, trash: environment.trash, privileged: environment.privilegedTrash,
            services: environment.services, running: environment.running, programOfPID: environment.programOfPID
        )
        // The history file is written after every item that moves, so a quit or crash halfway
        // still leaves a record to put things back with. A write that fails here shows up
        // when the whole history is saved below.
        let journal = historyIsLocked ? nil : historyStore
        let earlier = history
        let roots = roots
        let outcomes = await FileWork.run {
            // Leftovers: what is still alive on this Mac is read once for all groups.
            let context = isLeftovers ? context.withLivingOwners(roots: roots) : context
            var finished: [RemovalRecord] = []
            var outcomes: [RemovalOutcome] = []
            for job in jobs {
                let outcome = engine.remove(job.items, of: job.app, name: job.name, bundleID: job.bundleID, context: context, attached: job.attached) { partial in
                    try? journal?.save([partial] + finished + earlier)
                }
                if let record = outcome.record { finished.insert(record, at: 0) }
                outcomes.append(outcome)
            }
            return outcomes
        }

        redo = nil
        let records = outcomes.compactMap(\.record)
        history.insert(contentsOf: records, at: 0)
        // Services that were stopped although nothing moved get a record of their own, with
        // no items: History then still says they stay stopped.
        let notes = zip(jobs, outcomes).compactMap { job, outcome -> RemovalRecord? in
            guard outcome.record == nil, !outcome.stoppedServices.isEmpty else { return nil }
            return RemovalRecord(date: environment.now(), name: job.name, bundleID: job.bundleID, items: [], stoppedServices: outcome.stoppedServices)
        }
        history.insert(contentsOf: notes, at: 0)
        sessionRemovals.append(contentsOf: records.map(\.id))
        if isLeftovers { sessionLeftoverRemovals.formUnion(records.map(\.id)) }
        saveHistory()
        report(outcomes.flatMap(\.failures), appName: appName, stoppedWithoutRecord: outcomes.contains { $0.record == nil && !$0.stoppedServices.isEmpty } ? appName : nil)
        if !records.isEmpty {
            leftoverSelection.subtract(records.compactMap { $0.bundleID?.lowercased() })
            refreshDisk()
            detail = nil
            removed = RemovalSummary(appName: appName, records: records, diskFree: disk?.available)
        }
        finishWork()
        // After a try at leftovers the lists are read again even when nothing moved: the
        // refusal means they were out of date.
        if !records.isEmpty || removesLeftovers { await reload() }
    }

    private func finishWork() {
        isWorking = false
        let actions = idleActions
        idleActions = []
        actions.forEach { $0() }
    }

    /// For quitting: true when nothing is being moved right now. Otherwise false, and
    /// `action` runs as soon as the work is done, so the app never quits halfway a removal.
    func whenIdle(_ action: @escaping () -> Void) -> Bool {
        guard isWorking else { return true }
        idleActions.append(action)
        return false
    }

    /// `stoppedWithoutRecord` is the name of an app whose background services were stopped
    /// although nothing of it moved: no record in History says so, so the notice does. What
    /// macOS answered when an administrator had to move the app is said in a sentence of its
    /// own, with the app's name, and so is a bundle macOS did not let Winnow move, with a way to
    /// App Management in System Settings.
    private func report(_ failures: [RemovalFailure], appName: String?, stoppedWithoutRecord: String?) {
        guard !failures.isEmpty else { return }
        let lines = failures.prefix(8).map { failure in
            let name = appName ?? failure.item.url.deletingPathExtension().lastPathComponent
            let text = Self.explain(failure.reason, name: name)
            switch failure.reason {
            case .administratorMove, .permissionDenied: return text
            default: break
            }
            return "\(Format.path(failure.item.url)): \(text)"
        }
        let more = failures.count > 8 ? ["\n" + L("And \(Format.count(failures.count - 8)) more.")] : []
        let stopped = stoppedWithoutRecord.map { ["\n" + L("Background services stay stopped until you open \($0) again or log in again.")] } ?? []
        let denied = failures.contains { $0.reason == .permissionDenied }
        if denied {
            // App Management is off after all: the sheet asks for it again once the user
            // comes back to Winnow.
            settings.confirmedAppManagement = false
            openedAppManagement = false
        }
        notice = Notice(
            title: failures.count == 1 ? L("1 part was not moved") : L("\(Format.count(failures.count)) parts were not moved"),
            message: (lines + more + stopped).joined(separator: "\n"),
            permission: denied ? .appManagement : nil
        )
    }

    /// `name` is the name of the app the item belongs to.
    private static func explain(_ reason: RemovalFailure.Reason, name: String) -> String {
        switch reason {
        case .trashFailed(let message): message
        case .permissionDenied: L("macOS did not let Winnow move \(name). Allow Winnow under App Management in System Settings, Privacy & Security.")
        case .administratorMove(.cancelled): L("macOS did not move \(name): the administrator prompt was cancelled.")
        case .administratorMove(.notPermitted): L("macOS did not move \(name): Winnow may not ask Finder. Allow it in System Settings, Privacy & Security, Automation.")
        case .administratorMove(.unexpectedLocation(let place)): L("macOS moved \(name) to \(Format.path(place)), which is not in your Trash.")
        case .administratorMove(.failed(let message)): L("macOS did not move \(name): \(message)")
        case .administratorMove(.movedButNotFound): L("macOS moved \(name), but Winnow could not find it in the Trash.")
        case .skipped: L("Left alone, because the app itself could not be moved.")
        case .refused(.appIsProtected(.servicesStillRunning)): L("A program from inside the app kept running after Winnow stopped its background services.")
        case .refused(.appIsProtected(.servicesRunning)): L("The app's background services still run and use this. Select the app itself too, so Winnow can stop them first.")
        case .refused(.appIsProtected(.unstoppablePrograms(let programs))): L("Programs from inside the app run that Winnow cannot stop: \(programs.formatted(.list(type: .and))). Quit them first. Nothing was stopped.")
        case .refused(.appIsProtected): L("The app is protected or open.")
        case .refused(.outsideAllowedLocations): L("Not in a place Winnow may remove from.")
        case .refused(.symbolicLink): L("A link to somewhere else, which Winnow never follows.")
        case .refused(.missing): L("No longer there.")
        case .refused(.notOwnedByApp): L("Not clearly part of this app.")
        case .refused(.ownedByAnotherApp): L("Belongs to something that is still on this Mac.")
        }
    }

    // MARK: - Putting back

    func canPutBack(_ record: RemovalRecord) -> Bool {
        !isWorking && restorable.contains(record.id)
    }

    /// The Put Back buttons: moves the removals out of the Trash to where they were.
    @discardableResult
    func putBack(_ records: [RemovalRecord], keepForRedo: Bool = false) -> Task<Void, Never>? {
        guard !isWorking, !records.isEmpty else { return nil }
        return Task { await restore(records, keepForRedo: keepForRedo) }
    }

    private func restore(_ records: [RemovalRecord], keepForRedo: Bool) async {
        guard !isWorking else { return }
        isWorking = true
        let engine = RemovalEngine(
            roots: roots, trash: environment.trash, privileged: environment.privilegedTrash,
            services: environment.services, running: environment.running, programOfPID: environment.programOfPID
        )
        let outcomes = await FileWork.run { records.map { engine.putBack($0) } }
        for (record, outcome) in zip(records, outcomes) {
            history.removeAll { $0.id == record.id }
            if let remaining = outcome.remaining {
                history.append(remaining)
            } else {
                sessionRemovals.removeAll { $0 == record.id }
            }
        }
        saveHistory()
        let failures = outcomes.flatMap(\.failures)
        if !failures.isEmpty {
            let lines = failures.prefix(8).map { failure in
                "\(Format.path(failure.item.original)): \(Self.explain(failure.reason))"
            }
            notice = Notice(
                title: failures.count == 1 ? L("1 part was not put back") : L("\(Format.count(failures.count)) parts were not put back"),
                message: lines.joined(separator: "\n")
            )
        }
        if keepForRedo, let record = records.first, let outcome = outcomes.first, !outcome.restored.isEmpty {
            redo = RedoRequest(
                name: record.name,
                bundleID: record.bundleID,
                items: outcome.restored.map { RelatedItem(url: $0.original, kind: $0.kind, size: $0.size) },
                isLeftovers: sessionLeftoverRemovals.contains(record.id),
                attached: record.attached
            )
        } else {
            redo = nil
        }
        removed = nil
        finishWork()
        await reload()
    }

    private static func explain(_ reason: PutBackFailure.Reason) -> String {
        switch reason {
        case .noLongerInTrash: L("No longer in the Trash.")
        case .notInTrash: L("The place Winnow recorded for it is not in the Trash, so it was left alone.")
        case .notTheSameItem: L("Another item is in its place in the Trash now, so it was left alone.")
        case .originalPlaceNotAllowed: L("The place it came from is not one Winnow puts things back to, so it was left alone.")
        case .originalPlaceTaken: L("Something else is in its place now. It is still in the Trash.")
        case .renamedInTrash: L("It has another name in the Trash, so Winnow cannot put it back under its own name. Put it back from the Trash in Finder.")
        case .administratorMove(.cancelled): L("macOS did not put it back: the administrator prompt was cancelled. It is still in the Trash.")
        case .administratorMove(.notPermitted): L("macOS did not put it back: Winnow may not ask Finder. Allow it in System Settings, Privacy & Security, Automation.")
        case .administratorMove(.unexpectedLocation(let place)): L("macOS moved it to \(Format.path(place)) instead of its own place.")
        case .administratorMove(.movedButNotFound): L("macOS moved it out of the Trash, but Winnow could not find it at its own place.")
        case .administratorMove(.failed(let message)): message
        case .moveFailed(let message): message
        }
    }

    /// The newest removal of this session that is still in the Trash. Removals from before
    /// the app started are in History, where each has its own Put Back; Undo never reaches
    /// back to them.
    private var lastUndoable: RemovalRecord? {
        for id in sessionRemovals.reversed() where restorable.contains(id) {
            if let record = history.first(where: { $0.id == id }) { return record }
        }
        return nil
    }

    var canUndo: Bool { !isWorking && lastUndoable != nil }
    var canRedo: Bool { !isWorking && redo != nil }

    /// Edit > Undo: puts the last removal of this session back.
    @discardableResult
    func undo() -> Task<Void, Never>? {
        guard let record = lastUndoable else { return nil }
        return putBack([record], keepForRedo: true)
    }

    /// Edit > Redo: moves what Undo put back to the Trash again, the same way the button
    /// does, with the same question first when that is on and the same checks.
    @discardableResult
    func redoRemoval() -> Task<Void, Never>? {
        guard let redo, !isWorking else { return nil }
        return submit(
            .redo(redo),
            name: redo.isLeftovers ? nil : redo.name,
            count: redo.items.count,
            size: redo.items.reduce(0) { $0 + $1.size }
        )
    }
}
