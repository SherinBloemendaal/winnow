import Foundation

/// Runs blocking file system work on a dispatch queue of its own and hands back the result.
/// That work stays off Swift's cooperative pool: the pool is only as wide as the CPU count, so a
/// few calls that block there would stall every other task of the app until they return.
nonisolated enum FileWork {
    private static let queue = DispatchQueue(label: "Winnow.FileWork", qos: .userInitiated, attributes: .concurrent)

    static func run<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }
}
