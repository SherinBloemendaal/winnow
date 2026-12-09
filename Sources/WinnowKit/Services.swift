import Foundation

/// What stopping one launchd job did.
public enum ServiceStop: Equatable, Sendable {
    case stopped
    /// The job was not loaded: there was nothing to stop. Not an error.
    case notLoaded
}

/// A job as launchd has it loaded right now, by what launchd reports of it.
public struct LoadedJob: Equatable, Sendable {
    /// The process of the job, while it runs.
    public var pid: Int32?
    /// The program by its path: its `program`, or else the first of its arguments. A job an
    /// app registered through ServiceManagement has none.
    public var program: String?
    /// For such a job: its program by its path inside the bundle that registered it.
    public var programIdentifier: String?
    /// For such a job: the identifier of the bundle that registered it.
    public var parentBundleID: String?

    public init(pid: Int32? = nil, program: String? = nil, programIdentifier: String? = nil, parentBundleID: String? = nil) {
        self.pid = pid
        self.program = program
        self.programIdentifier = programIdentifier
        self.parentBundleID = parentBundleID
    }
}

/// Asks launchd about the jobs of this user and stops them. The app runs on one that asks
/// launchd itself; tests pass a fake, so they never ask or stop a real job.
public protocol ServiceStopping: Sendable {
    /// The job with this label in the user's own (gui) domain, or nil when none is loaded.
    func job(label: String) throws -> LoadedJob?
    /// Stops the job with this label in the user's own (gui) domain. Throws when launchd
    /// could not be asked or refused for another reason than the job not being loaded.
    func stop(label: String) throws -> ServiceStop
}

/// The launchd jobs of an app that run its programs from inside its bundle, by label. Only
/// these are ever stopped, and only right before the bundle moves.
public enum ServiceLabels {
    /// Whether a label may be passed to launchd: letters, digits, dots, hyphens and
    /// underscores, not starting with a dot. Nothing that could name another domain or path.
    public static func isValid(_ label: String) -> Bool {
        guard !label.isEmpty, !label.hasPrefix("."), label.utf8.count <= 255 else { return false }
        return label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }
    }

    /// The labels the app's own files name, in this order without repeats:
    /// - the `Label` of each property list in the bundle's `Contents/Library/LaunchAgents`;
    /// - the identifier of each helper app in the bundle's `Contents/Library/LoginItems`;
    /// - the `Label` of each of `agents` (the app's launch agents in the user's Library that
    ///   are being removed with it).
    ///
    /// A property list only counts when every program it names (`Program`, the first of
    /// `ProgramArguments`, `BundleProgram`) exists and, with every link resolved, lies inside
    /// this bundle. Launch daemons are system jobs and never taken. Left out whatever their
    /// program: labels of macOS, of Winnow, of protected apps, and labels tied to the
    /// identifier of another installed or running app that is not tied to this app's.
    ///
    /// What a file claims is not trusted on its own: `StopPlan` asks launchd what each label
    /// really runs before anything is stopped.
    static func labels(of app: InstalledApp, agents: [URL], policy: SafetyPolicy) -> [String] {
        guard let bundle = Paths.real(app.url) else { return [] }
        let contents = app.url.appending(path: "Contents/Library")
        var found: [String] = []
        for plist in entries(of: contents.appending(path: "LaunchAgents"), inside: bundle)
        where plist.pathExtension.lowercased() == "plist" {
            if let label = label(of: plist, bundle: bundle) { found.append(label) }
        }
        for helper in entries(of: contents.appending(path: "LoginItems"), inside: bundle)
        where helper.pathExtension.lowercased() == "app" && Paths.status(helper).isDirectory {
            if let id = LivingOwners.plist(helper.appending(path: "Contents/Info.plist"))?["CFBundleIdentifier"] as? String {
                found.append(id)
            }
        }
        for agent in agents where !Paths.status(agent).isSymlink {
            if let label = label(of: agent, bundle: bundle) { found.append(label) }
        }
        let own = app.bundleID?.lowercased()
        var seen: Set<String> = []
        return found.filter { label in
            isValid(label) && !isExcluded(label.lowercased(), own: own, context: policy.context) && seen.insert(label).inserted
        }
    }

    private static func isExcluded(_ label: String, own: String?, context: SafetyContext) -> Bool {
        if BundleID.isSystemOwned(label) { return true }
        if let selfID = context.selfBundleID, BundleID.related(selfID, label) { return true }
        if context.protectedBundleIDs.contains(where: { BundleID.related($0, label) }) { return true }
        // Another app's label, unless that app's identifier is tied to this one's (a helper
        // `com.vendor.app.helper` of `com.vendor.app` is the app's own).
        let others = context.installedBundleIDs.union(context.running.bundleIDs)
        return others.contains { other in
            BundleID.related(other, label) && !(own.map { BundleID.related($0, other) } ?? false)
        }
    }

    /// The label of a launch agent's property list, when every program it names lies inside
    /// the bundle at the real path `bundle`.
    static func label(of plist: URL, bundle: String) -> String? {
        guard let root = LivingOwners.plist(plist), let label = root["Label"] as? String else { return nil }
        var programs: [URL] = []
        if let program = root["Program"] as? String { programs.append(URL(filePath: program)) }
        if let arguments = root["ProgramArguments"] as? [String], let first = arguments.first {
            programs.append(URL(filePath: first))
        }
        if let program = root["BundleProgram"] as? String {
            // Relative to the bundle, as launchd reads it for an agent an app registers.
            programs.append(program.hasPrefix("/") ? URL(filePath: program) : URL(filePath: bundle).appending(path: program))
        }
        guard !programs.isEmpty else { return nil }
        return programs.allSatisfy { isInside($0, bundle: bundle) } ? label : nil
    }

    /// True when the path is absolute and, with every link resolved, lies inside the bundle.
    static func isInside(_ program: URL, bundle: String) -> Bool {
        guard program.path(percentEncoded: false).hasPrefix("/"), let real = Paths.real(program) else { return false }
        return Paths.isInside(real, bundle)
    }

    /// What is directly in a folder of the bundle, when that folder really lies inside it.
    /// Links are left out.
    private static func entries(of folder: URL, inside bundle: String) -> [URL] {
        guard let real = Paths.real(folder), Paths.isInside(real, bundle) else { return [] }
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [])) ?? []
        return found
            .filter { !Paths.status($0).isSymlink }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

/// What the removal will stop, worked out before anything is stopped.
struct StopPlan: Equatable {
    /// The labels whose loaded job, as launchd reports it, starts a program inside the
    /// bundle being removed. Only these are ever stopped.
    var labels: [String]
    /// What runs from inside the bundle that none of those jobs starts, by its path inside
    /// the bundle. Anything here refuses the removal before anything is stopped.
    var uncovered: [String]

    /// `candidates` are the labels the app's files name (`ServiceLabels.labels`). Each is
    /// asked of launchd; a label that is not loaded, cannot be asked about, or whose program
    /// lies elsewhere (another copy of the app, another app, macOS) is dropped.
    init(
        candidates: [String],
        app: InstalledApp,
        bundle: String,
        running: RunningSnapshot,
        services: any ServiceStopping,
        policy: SafetyPolicy,
        programOfPID: (Int32) -> String?
    ) {
        var labels: [String] = []
        var programs: [String] = []
        for label in candidates {
            guard let job = try? services.job(label: label),
                  let program = Self.program(of: job, app: app, bundle: bundle, policy: policy, programOfPID: programOfPID),
                  ServiceLabels.isInside(program, bundle: bundle), let real = Paths.real(program)
            else { continue }
            labels.append(label)
            programs.append(real)
        }
        self.labels = labels
        // A running app inside the bundle (a login item helper) is covered when a stopped job
        // starts its program; a process when it is such a program itself.
        let apps = running.applicationPaths.filter { Paths.isInside($0, bundle) }
            .filter { app in !programs.contains { $0 == app || Paths.isInside($0, app) } }
        let processes = running.programPaths.filter { Paths.isInside($0, bundle) && !programs.contains($0) }
        uncovered = (apps.union(processes)).map { String($0.dropFirst(bundle.count + 1)) }.sorted()
    }

    /// The program of a loaded job, by the best evidence launchd gives:
    /// 1. its process, while it runs: the path of the program that process runs, which also
    ///    tells which copy of the app it comes from;
    /// 2. else the path it names as its program;
    /// 3. else, for a job registered through ServiceManagement, its path inside the bundle
    ///    that registered it: only when that bundle has this app's identifier, the path exists
    ///    inside this bundle, and no other copy of the app is known (an unknown answer counts
    ///    as one), since the job does not say which copy it belongs to.
    static func program(
        of job: LoadedJob,
        app: InstalledApp,
        bundle: String,
        policy: SafetyPolicy,
        programOfPID: (Int32) -> String?
    ) -> URL? {
        if let pid = job.pid {
            return programOfPID(pid).map { URL(filePath: $0) }
        }
        if let program = job.program { return URL(filePath: program) }
        guard let relative = job.programIdentifier, let parent = job.parentBundleID,
              let id = app.bundleID, parent.lowercased() == id.lowercased(),
              !relative.hasPrefix("/"),
              let copies = policy.presentCopies(of: id)
        else { return nil }
        let others = copies.filter { (Paths.real($0) ?? $0.standardizedFileURL.path(percentEncoded: false)) != bundle }
        guard others.isEmpty else { return nil }
        let program = URL(filePath: bundle).appending(path: relative)
        return Paths.status(program).exists ? program : nil
    }
}
