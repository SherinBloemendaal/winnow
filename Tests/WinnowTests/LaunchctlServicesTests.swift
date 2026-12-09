import Darwin
import Foundation
import Testing
@testable import Winnow
@testable import WinnowKit

/// What a fake runner was asked, so the stopper's calls can be checked without launchctl.
nonisolated final class RunnerCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [[String]] = []

    func add(_ arguments: [String]) { lock.withLock { calls.append(arguments) } }
    var all: [[String]] { lock.withLock { calls } }
}

/// The stopper the app runs on, with a fake runner: launchctl itself never runs here.
@Suite("Stopping through launchctl")
struct LaunchctlServicesTests {
    nonisolated private static func services(_ outcome: LaunchctlServices.Outcome, calls: RunnerCalls = RunnerCalls()) -> LaunchctlServices {
        LaunchctlServices(run: { arguments, _ in
            calls.add(arguments)
            return outcome
        })
    }

    /// Runs off the main thread, as the removal does.
    private func offMain<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(with: Result { try work() }) }
        }
    }

    @Test("exit codes of bootout: 0 and 36 stopped, 3 and 113 not loaded, others an error")
    func bootoutCodes() async throws {
        let calls = RunnerCalls()
        for code: Int32 in [0, 36] {
            let result = try await offMain { try Self.services(.exited(code, output: ""), calls: calls).stop(label: "com.figma.Desktop.agent") }
            #expect(result == .stopped)
        }
        for code: Int32 in [3, 113] {
            let result = try await offMain { try Self.services(.exited(code, output: "")).stop(label: "com.figma.Desktop.agent") }
            #expect(result == .notLoaded)
        }
        await #expect(throws: LaunchctlServices.Failure.status(5)) {
            try await offMain { try Self.services(.exited(5, output: "")).stop(label: "com.figma.Desktop.agent") }
        }
        await #expect(throws: LaunchctlServices.Failure.timedOut) {
            try await offMain { try Self.services(.timedOut).stop(label: "com.figma.Desktop.agent") }
        }
        #expect(calls.all.first == ["bootout", "gui/\(getuid())/com.figma.Desktop.agent"])
    }

    @Test("a label that is not usable is refused before launchctl is asked")
    func invalidLabel() async throws {
        let calls = RunnerCalls()
        for label in ["gui/501/com.other", "a b", "", ".hidden"] {
            await #expect(throws: LaunchctlServices.Failure.invalidLabel) {
                try await offMain { try Self.services(.exited(0, output: ""), calls: calls).stop(label: label) }
            }
            await #expect(throws: LaunchctlServices.Failure.invalidLabel) {
                try await offMain { try Self.services(.exited(0, output: ""), calls: calls).job(label: label) }
            }
        }
        #expect(calls.all.isEmpty)
    }

    @Test("print gives the program of the job, or nil when it is not loaded")
    func printParsing() async throws {
        let output = """
        gui/501/com.microsoft.teams2.agent = {
        \tactive count = 1
        \tpath = (submitted by smd.8)
        \ttype = LaunchAgent
        \tstate = running

        \tprogram = /Applications/Microsoft Teams.app/Contents/Library/LaunchAgents/com.microsoft.teams2.agent
        \targuments = {
        \t\t/Applications/Microsoft Teams.app/Contents/Library/LaunchAgents/com.microsoft.teams2.agent
        \t}

        \tpid = 812
        \tendpoints = {
        \t\tprogram = /elsewhere/not/the/job
        \t}
        }
        """
        let calls = RunnerCalls()
        let job = try await offMain { try Self.services(.exited(0, output: output), calls: calls).job(label: "com.microsoft.teams2.agent") }
        #expect(job == LoadedJob(pid: 812, program: "/Applications/Microsoft Teams.app/Contents/Library/LaunchAgents/com.microsoft.teams2.agent"))
        #expect(calls.all == [["print", "gui/\(getuid())/com.microsoft.teams2.agent"]])

        let onlyArguments = "gui/501/x = {\n\targuments = {\n\t\t/opt/tool\n\t\t--run\n\t}\n}"
        #expect(LaunchctlServices.loadedJob(in: onlyArguments) == LoadedJob(program: "/opt/tool"))
        #expect(LaunchctlServices.loadedJob(in: "gui/501/x = {\n\tstate = waiting\n}") == nil)

        let missing = try await offMain { try Self.services(.exited(113, output: "")).job(label: "com.figma.Desktop.agent") }
        #expect(missing == nil)
        await #expect(throws: LaunchctlServices.Failure.timedOut) {
            try await offMain { try Self.services(.timedOut).job(label: "com.figma.Desktop.agent") }
        }
    }

    /// What `launchctl print` said of the Teams agent on a real Mac, read only: a job that
    /// Teams registered through ServiceManagement, with no program path. Tabs as printed.
    static let teamsAgent = """
        gui/501/com.microsoft.teams2.agent = {
        \tactive count = 1
        \tpath = (submitted by smd.347)
        \ttype = Submitted
        \tmanaged_by = com.apple.xpc.ServiceManagement
        \tstate = running

        \tprogram identifier = Contents/Library/LaunchAgents/com.microsoft.teams2.agent (mode: 2)
        \tparent bundle identifier = com.microsoft.teams2
        \tparent bundle version = 26304.1206.5384.1209
        \tBTM uuid = 3F56D7ED-BA97-4DA1-8761-64605C1C28CA
        \tinherited environment = {
        \tpid = 14358
        \tjob state = running
        \tproperties = partial import | keepalive | runatload | resolve program | has LWCR | has spawn constraint
        }
        """

    @Test("a job registered through ServiceManagement, as launchd really prints it")
    func serviceManagementRecord() {
        #expect(Self.teamsAgent.contains("\n\tpid = 14358\n"))
        let job = LaunchctlServices.loadedJob(in: Self.teamsAgent)
        #expect(job == LoadedJob(
            pid: 14358,
            programIdentifier: "Contents/Library/LaunchAgents/com.microsoft.teams2.agent",
            parentBundleID: "com.microsoft.teams2"
        ))
        // A nested line is not the job's own.
        #expect(LaunchctlServices.loadedJob(in: "gui/501/x = {\n\tsection = {\n\t\tpid = 9\n\t}\n}") == nil)
    }

    @Test("a program that does not end in time is terminated")
    func runnerTimeout() async throws {
        // /bin/sleep stands in for launchctl: the runner is the same, the program harmless.
        let run = LaunchctlServices.runner(URL(filePath: "/bin/sleep"))
        let started = Date.now
        let outcome = try await offMain { try run(["10"], .milliseconds(200)) }
        #expect(outcome == .timedOut)
        #expect(Date.now.timeIntervalSince(started) < 5)
        // And it is gone: no child of this test process runs /bin/sleep any more.
        var waited = 0
        while sleepingChildren() > 0, waited < 40 {
            try await Task.sleep(for: .milliseconds(50))
            waited += 1
        }
        #expect(sleepingChildren() == 0)
        let echoed = try await offMain { try LaunchctlServices.runner(URL(filePath: "/bin/echo"))(["program = /x"], .seconds(5)) }
        #expect(echoed == .exited(0, output: "program = /x\n"))
    }

    /// Children of this process whose program is /bin/sleep.
    private func sleepingChildren() -> Int {
        var pids = [Int32](repeating: 0, count: 256)
        let count = proc_listchildpids(getpid(), &pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard count > 0 else { return 0 }
        return pids.prefix(Int(count)).filter { ProcessPaths.systemPath($0) == "/bin/sleep" }.count
    }
}
