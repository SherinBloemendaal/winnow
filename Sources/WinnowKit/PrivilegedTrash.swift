import Foundation

/// Why a move that needed an administrator did not happen as asked.
public enum PrivilegedMoveError: Error, Equatable, Sendable {
    /// The user cancelled the administrator prompt of macOS.
    case cancelled
    /// The user does not allow Winnow to ask Finder (Privacy & Security, Automation).
    case notPermitted
    /// The item moved, but not to where it should be: for a move to the Trash a place outside
    /// a Trash folder of this user, for a put back another place than its own.
    case unexpectedLocation(URL)
    /// The item is gone from where it was, but not at the place it should have gone to: not
    /// in a Trash folder of this user, or for a put back not at its own place.
    case movedButNotFound
    /// Anything else; the system's message.
    case failed(String)
}

/// Moves an item that this user may not move, such as an app that a package installed as the
/// system's, to the Trash and back. macOS asks for an administrator password; Winnow never sees
/// it. Every call blocks until the move is done or refused, which may take as long as the user
/// takes to answer the prompt, so it is never called on the main thread. The app runs on one
/// that asks Finder; tests pass a fake, so they never send a real Apple Event.
public protocol PrivilegedTrashing: Sendable {
    /// Moves the item to the Trash and returns where it is in the Trash now.
    func trash(_ url: URL) throws(PrivilegedMoveError) -> URL
    /// Moves an item out of the Trash into `folder`, keeping its name, and returns where it is
    /// now.
    func putBack(_ trashed: URL, into folder: URL) throws(PrivilegedMoveError) -> URL
}
