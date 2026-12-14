import CoreServices
import Foundation
import WinnowKit

/// Moves an app that belongs to the system to the Trash, and back, by asking Finder with the
/// standard Apple Events `delete` and `move`. Finder shows the administrator prompt of macOS;
/// Winnow never sees the password. Each path goes into the event as a typed file URL, never into
/// script source.
///
/// Finder holds its reply until the user has answered the prompt, so every call blocks for as
/// long as that takes, up to `timeout`. The removal engine runs on `FileWork`, never on the main
/// thread; the sender checks that.
nonisolated struct FinderTrash: PrivilegedTrashing {
    /// Sends an Apple Event and waits up to the given number of seconds for its reply. Throws the
    /// error the system reports when the event could not be sent or was not answered.
    typealias Sender = @Sendable (NSAppleEventDescriptor, TimeInterval) throws -> NSAppleEventDescriptor

    static let finderBundleID = "com.apple.finder"

    /// Generous: the user may take a while to type the password. When the reply comes later
    /// still, the removal finds the item in the Trash by its identity.
    let timeout: TimeInterval
    private let send: Sender

    /// `send` sends the event for real unless a test passes its own.
    init(timeout: TimeInterval = 300, send: @escaping Sender = FinderTrash.sendToFinder) {
        self.timeout = timeout
        self.send = send
    }

    /// Sends the event, waiting for the reply and letting Finder interact with the user.
    static let sendToFinder: Sender = { event, timeout in
        dispatchPrecondition(condition: .notOnQueue(.main))
        return try event.sendEvent(options: [.waitForReply, .canInteract], timeout: timeout)
    }

    func trash(_ url: URL) throws(PrivilegedMoveError) -> URL {
        let event = Self.event(AEEventID(kAEDelete))
        event.setParam(NSAppleEventDescriptor(fileURL: url), forKeyword: AEKeyword(keyDirectObject))
        return try location(answering: event)
    }

    func putBack(_ trashed: URL, into folder: URL) throws(PrivilegedMoveError) -> URL {
        let event = Self.event(AEEventID(kAEMove))
        event.setParam(NSAppleEventDescriptor(fileURL: trashed), forKeyword: AEKeyword(keyDirectObject))
        event.setParam(NSAppleEventDescriptor(fileURL: folder), forKeyword: AEKeyword(keyAEInsertHere))
        return try location(answering: event)
    }

    /// An event of Finder's core suite, addressed to Finder by its identifier.
    private static func event(_ id: AEEventID) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor.appleEvent(
            withEventClass: AEEventClass(kAECoreSuite),
            eventID: id,
            targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: finderBundleID),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
    }

    /// Sends the event and returns where the item is now, as a file URL. Finder answers with
    /// its own reference to the item; when that is not a file already, Finder is asked for the
    /// item as a file URL, which needs no password.
    private func location(answering event: NSAppleEventDescriptor) throws(PrivilegedMoveError) -> URL {
        let reply = try perform(event)
        guard let result = reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else {
            throw .failed(L("Finder did not say where it moved the item."))
        }
        if let url = Self.fileURL(of: result) { return url }
        let get = Self.event(AEEventID(kAEGetData))
        get.setParam(result, forKeyword: AEKeyword(keyDirectObject))
        get.setParam(NSAppleEventDescriptor(typeCode: DescType(typeFileURL)), forKeyword: AEKeyword(keyAERequestedType))
        let answer = try perform(get)
        guard let described = answer.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)),
              let url = Self.fileURL(of: described)
        else { throw .failed(L("Finder did not say where it moved the item.")) }
        return url
    }

    /// The descriptor as an absolute file URL, or nil when it is not one.
    static func fileURL(of descriptor: NSAppleEventDescriptor) -> URL? {
        guard let coerced = descriptor.coerce(toDescriptorType: DescType(typeFileURL)),
              let url = coerced.fileURLValue, url.isFileURL, url.path(percentEncoded: false).hasPrefix("/")
        else { return nil }
        return url.standardizedFileURL
    }

    /// Sends the event and returns the reply, or the error the system or Finder reports.
    private func perform(_ event: NSAppleEventDescriptor) throws(PrivilegedMoveError) -> NSAppleEventDescriptor {
        let reply: NSAppleEventDescriptor
        do {
            reply = try send(event, timeout)
        } catch {
            let failure = error as NSError
            guard failure.domain == NSOSStatusErrorDomain else { throw .failed(failure.localizedDescription) }
            throw Self.mapped(code: failure.code, message: failure.localizedDescription)
        }
        if let number = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, number != 0 {
            throw Self.mapped(code: Int(number), message: reply.paramDescriptor(forKeyword: AEKeyword(keyErrorString))?.stringValue)
        }
        return reply
    }

    /// What an error number of the Apple Event Manager or Finder means for the user.
    static func mapped(code: Int, message: String?) -> PrivilegedMoveError {
        switch code {
        case Int(userCanceledErr): .cancelled
        case Int(errAEEventNotPermitted): .notPermitted
        case Int(errAETimeout): .failed(L("Finder did not answer in time."))
        default: .failed(message ?? L("Finder could not move it (error \(String(code)))."))
        }
    }
}
