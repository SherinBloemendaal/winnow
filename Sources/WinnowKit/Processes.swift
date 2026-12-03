import Darwin
import Foundation

/// The programs that are running, by the path of their executable. Covers what the list of
/// running apps misses: helpers and agents that launchd started from inside an app bundle.
public enum ProcessPaths {
    /// The executable paths of all processes. The two readers are injected so tests can pass
    /// a fake process list.
    public static func all(
        pids: () -> [Int32] = ProcessPaths.systemPIDs,
        path: (Int32) -> String? = ProcessPaths.systemPath
    ) -> [String] {
        var seen: Set<String> = []
        return pids().compactMap(path).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public static let systemPIDs: @Sendable () -> [Int32] = {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        // Room for processes that start between the two calls.
        var pids = [Int32](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard filled > 0 else { return [] }
        return pids.prefix(Int(filled)).filter { $0 > 0 }
    }

    public static let systemPath: @Sendable (Int32) -> String? = { pid in
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
