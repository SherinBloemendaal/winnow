import CoreServices
import Foundation
import Testing
@testable import Winnow
@testable import WinnowKit

/// Stands in for sending an Apple Event: records each event and answers with what the test
/// set. No real event is ever sent.
private nonisolated final class FakeSender: @unchecked Sendable {
    enum Answer {
        case reply(NSAppleEventDescriptor)
        case error(Int)
    }

    private let lock = NSLock()
    private var answers: [Answer]
    private var events: [NSAppleEventDescriptor] = []
    private var timeouts: [TimeInterval] = []

    init(_ answers: [Answer]) {
        self.answers = answers
    }

    var sent: [NSAppleEventDescriptor] { lock.withLock { events } }
    var waited: [TimeInterval] { lock.withLock { timeouts } }

    var send: FinderTrash.Sender {
        { [self] event, timeout in
            let answer = lock.withLock { () -> Answer in
                events.append(event)
                timeouts.append(timeout)
                return answers.removeFirst()
            }
            switch answer {
            case .reply(let reply): return reply
            case .error(let code): throw NSError(domain: NSOSStatusErrorDomain, code: code)
            }
        }
    }
}

/// A reply event, with a direct object and an error number when given.
private func reply(_ result: NSAppleEventDescriptor? = nil, error: Int32? = nil, message: String? = nil) -> NSAppleEventDescriptor {
    let reply = NSAppleEventDescriptor.appleEvent(
        withEventClass: AEEventClass(kCoreEventClass),
        eventID: AEEventID(kAEAnswer),
        targetDescriptor: nil,
        returnID: AEReturnID(kAutoGenerateReturnID),
        transactionID: AETransactionID(kAnyTransactionID)
    )
    if let result { reply.setParam(result, forKeyword: AEKeyword(keyDirectObject)) }
    if let error { reply.setParam(NSAppleEventDescriptor(int32: error), forKeyword: AEKeyword(keyErrorNumber)) }
    if let message { reply.setParam(NSAppleEventDescriptor(string: message), forKeyword: AEKeyword(keyErrorString)) }
    return reply
}

private func fileURL(of event: NSAppleEventDescriptor, _ keyword: AEKeyword) -> URL? {
    event.paramDescriptor(forKeyword: keyword)?.fileURLValue
}

@Suite("Asking Finder to move an app that belongs to the system")
struct FinderTrashTests {
    let app = URL(filePath: "/Applications/Example System App.app")
    let inTrash = URL(filePath: "/Users/someone/.Trash/Example System App.app")

    @Test("delete goes to Finder with the path as a typed file URL, and the reported place comes back")
    func trashSucceeds() throws {
        let sender = FakeSender([.reply(reply(NSAppleEventDescriptor(fileURL: inTrash)))])
        let finder = FinderTrash(send: sender.send)

        let landed = try finder.trash(app)

        #expect(landed == inTrash)
        let event = try #require(sender.sent.first)
        #expect(sender.sent.count == 1)
        #expect(event.eventClass == AEEventClass(kAECoreSuite))
        #expect(event.eventID == AEEventID(kAEDelete))
        #expect(fileURL(of: event, keyDirectObject) == app)
        let target = event.attributeDescriptor(forKeyword: AEKeyword(keyAddressAttr))
        #expect(target?.descriptorType == DescType(typeApplicationBundleID))
        #expect(target?.data == Data(FinderTrash.finderBundleID.utf8))
        // The user may take a while to type the password.
        #expect(sender.waited == [300])
    }

    @Test("when Finder answers with its own reference, it is asked for the item as a file URL")
    func referenceIsResolved() throws {
        let reference = NSAppleEventDescriptor(int32: 7)
        let sender = FakeSender([.reply(reply(reference)), .reply(reply(NSAppleEventDescriptor(fileURL: inTrash)))])

        let landed = try FinderTrash(send: sender.send).trash(app)

        #expect(landed == inTrash)
        #expect(sender.sent.count == 2)
        let get = try #require(sender.sent.last)
        #expect(get.eventID == AEEventID(kAEGetData))
        #expect(get.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.int32Value == 7)
        #expect(get.paramDescriptor(forKeyword: AEKeyword(keyAERequestedType))?.typeCodeValue == DescType(typeFileURL))
    }

    @Test("a reply without a place, or with no file in it, is an error")
    func noPlace() {
        let empty = FakeSender([.reply(reply())])
        #expect(throws: PrivilegedMoveError.failed(L("Finder did not say where it moved the item."))) {
            try FinderTrash(send: empty.send).trash(app)
        }
        let notAFile = FakeSender([.reply(reply(NSAppleEventDescriptor(int32: 7))), .reply(reply(NSAppleEventDescriptor(int32: 8)))])
        #expect(throws: PrivilegedMoveError.failed(L("Finder did not say where it moved the item."))) {
            try FinderTrash(send: notAFile.send).trash(app)
        }
    }

    @Test(
        "what the system reports maps to cancelled, not permitted or another error",
        arguments: [
            (-128, PrivilegedMoveError.cancelled),
            (-1743, .notPermitted),
            (-1712, .failed(L("Finder did not answer in time."))),
        ]
    )
    func errorsAreMapped(code: Int, expected: PrivilegedMoveError) {
        // Thrown by the send.
        let thrown = FakeSender([.error(code)])
        #expect(throws: expected) { try FinderTrash(send: thrown.send).trash(app) }
        // Or in Finder's reply.
        let answered = FakeSender([.reply(reply(error: Int32(code)))])
        #expect(throws: expected) { try FinderTrash(send: answered.send).putBack(inTrash, into: app.deletingLastPathComponent()) }
    }

    @Test("another error keeps Finder's message, or names the number")
    func otherError() {
        let withMessage = FakeSender([.reply(reply(error: -10000, message: "The operation could not be completed."))])
        #expect(throws: PrivilegedMoveError.failed("The operation could not be completed.")) {
            try FinderTrash(send: withMessage.send).trash(app)
        }
        let bare = FakeSender([.reply(reply(error: -10000))])
        #expect(throws: PrivilegedMoveError.failed(L("Finder could not move it (error \("-10000"))."))) {
            try FinderTrash(send: bare.send).trash(app)
        }
        #expect(FinderTrash.mapped(code: -50, message: "Bad parameter.") == .failed("Bad parameter."))
    }

    @Test("put back moves the item from the Trash into the folder asked for")
    func putBack() throws {
        let sender = FakeSender([.reply(reply(NSAppleEventDescriptor(fileURL: app)))])
        let folder = app.deletingLastPathComponent()

        let landed = try FinderTrash(send: sender.send).putBack(inTrash, into: folder)

        #expect(landed == app)
        let event = try #require(sender.sent.first)
        #expect(event.eventClass == AEEventClass(kAECoreSuite))
        #expect(event.eventID == AEEventID(kAEMove))
        #expect(fileURL(of: event, keyDirectObject) == inTrash)
        #expect(fileURL(of: event, keyAEInsertHere)?.standardizedFileURL.path(percentEncoded: false) == folder.path(percentEncoded: false))
    }
}
