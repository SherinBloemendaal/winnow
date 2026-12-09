import Foundation
import WinnowKit

/// Asks launchd about the jobs of this user and stops them, through `launchctl`.
///
/// This is the only place the app starts another program. launchd has no public interface to
/// read or stop a job that an app registered, and a job with KeepAlive starts its program
/// again whenever it ends, so only launchd itself can stop it. The program and its arguments
/// are fixed, no shell runs, and every label is checked before it is passed on.
nonisolated struct LaunchctlServices: ServiceStopping {
    /// How a run of launchctl ended.
    enum Outcome: Equatable, Sendable {
        case exited(Int32, output: String)
        /// It did not end in time and was terminated.
        case timedOut
    }

    enum Failure: Error, Equatable {
        case invalidLabel
        case status(Int32)
        case timedOut
    }

    /// Runs launchctl with these arguments and waits at most the timeout. Tests pass their
    /// own, so they never start launchctl.
    typealias Runner = @Sendable (_ arguments: [String], _ timeout: DispatchTimeInterval) throws -> Outcome

    private let run: Runner
    /// The longest one call may take. launchd gives a job up to 20 seconds to end by default.
    private let timeout: DispatchTimeInterval

    init(run: @escaping Runner = LaunchctlServices.runner(URL(filePath: "/bin/launchctl")), timeout: DispatchTimeInterval = .seconds(30)) {
        self.run = run
        self.timeout = timeout
    }

    func job(label: String) throws -> LoadedJob? {
        switch try call(["print", target(label)]) {
        case .exited(0, let output): return Self.loadedJob(in: output)
        case .exited(let status, _) where Self.notLoaded.contains(status): return nil
        case .exited(let status, _): throw Failure.status(status)
        case .timedOut: throw Failure.timedOut
        }
    }

    func stop(label: String) throws -> ServiceStop {
        switch try call(["bootout", target(label)]) {
        // 36: launchd is still taking the job down. The removal checks afterwards whether its
        // program still runs.
        case .exited(0, _), .exited(EINPROGRESS, _): return .stopped
        case .exited(let status, _) where Self.notLoaded.contains(status): return .notLoaded
        case .exited(let status, _): throw Failure.status(status)
        case .timedOut: throw Failure.timedOut
        }
    }

    /// 3: no such process; 113: no such service. The job is not loaded.
    private static let notLoaded: Set<Int32> = [ESRCH, 113]

    private func target(_ label: String) throws -> String {
        guard ServiceLabels.isValid(label) else { throw Failure.invalidLabel }
        return "gui/\(getuid())/\(label)"
    }

    private func call(_ arguments: [String]) throws -> Outcome {
        // The removal runs on the FileWork queue; waiting for launchctl must never block the UI.
        dispatchPrecondition(condition: .notOnQueue(.main))
        return try run(arguments, timeout)
    }

    /// What `launchctl print` says of the job: its `pid`, its `program` (or else the first of
    /// its `arguments`), and for a job registered through ServiceManagement its
    /// `program identifier` (without the mode after it) and `parent bundle identifier`. Only
    /// the job's own lines count, those with one tab in front, not those of nested sections.
    /// Nil when it says none of these.
    static func loadedJob(in output: String) -> LoadedJob? {
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        func value(_ key: String) -> String? {
            let prefix = "\t\(key) = "
            return lines.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        }
        var job = LoadedJob()
        job.pid = value("pid").flatMap { Int32($0) }
        if let program = value("program") {
            job.program = program
        } else if let start = lines.firstIndex(of: "\targuments = {"), start + 1 < lines.count {
            let first = lines[start + 1].trimmingCharacters(in: .whitespaces)
            if first.hasPrefix("/") { job.program = first }
        }
        job.programIdentifier = value("program identifier").map { identifier in
            identifier.replacing(/\s\(mode: \d+\)$/, with: "")
        }
        job.parentBundleID = value("parent bundle identifier")
        return job == LoadedJob() ? nil : job
    }

    /// Runs the executable at a fixed path with an argument array, collecting what it writes.
    /// One that does not end in time is terminated.
    static func runner(_ executable: URL) -> Runner {
        { arguments, timeout in
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            let output = Pipe()
            process.standardOutput = output
            let ended = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in ended.signal() }
            try process.run()
            // Read while it runs, so a long output never fills the pipe and holds it up.
            let collected = Collected()
            let read = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInitiated).async {
                collected.data = output.fileHandleForReading.readDataToEndOfFile()
                read.signal()
            }
            guard ended.wait(timeout: .now() + timeout) == .success else {
                process.terminate()
                return .timedOut
            }
            read.wait()
            return .exited(process.terminationStatus, output: String(decoding: collected.data, as: UTF8.self))
        }
    }

    /// What the reader collected; written once before `read` is signalled, read after.
    private final class Collected: @unchecked Sendable {
        var data = Data()
    }
}
