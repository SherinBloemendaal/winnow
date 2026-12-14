import Foundation

/// What a part of an app is: the bundle itself, or one of the places in the user's Library
/// where apps keep their files.
public enum ItemKind: String, Codable, CaseIterable, Sendable {
    case app
    case applicationSupport
    case caches
    case logs
    case savedState
    case preferences
    case launchAgents
    case containers
    case groupContainers
    case httpStorages
    case webKit
    case cookies
    case applicationScripts
}

/// An app bundle found on disk.
public struct InstalledApp: Identifiable, Hashable, Sendable {
    public var url: URL
    public var name: String
    public var bundleID: String?
    public var version: String?
    public var lastUsed: Date?
    /// Bytes on disk, or nil while it is still being measured.
    public var size: Int64?

    public var id: URL { url }

    public init(url: URL, name: String, bundleID: String?, version: String?, lastUsed: Date?, size: Int64? = nil) {
        self.url = url
        self.name = name
        self.bundleID = bundleID
        self.version = version
        self.lastUsed = lastUsed
        self.size = size
    }

    /// Made by Apple, going by the bundle identifier.
    public var isApple: Bool {
        bundleID?.lowercased().hasPrefix("com.apple.") ?? false
    }
}

/// A folder in an application folder that is named like an app but cannot be read as one.
/// It is never removable, yet it may well be an app: what could be read of its identifier
/// keeps its files out of the leftovers.
public struct UnreadableApp: Hashable, Sendable {
    public var url: URL
    /// The identifier, when the damaged Info.plist still shows it.
    public var bundleID: String?

    public init(url: URL, bundleID: String?) {
        self.url = url
        self.bundleID = bundleID
    }
}

/// One file or folder that belongs to an app and can go to the Trash.
public struct RelatedItem: Identifiable, Hashable, Sendable {
    public var url: URL
    public var kind: ItemKind
    public var size: Int64
    public var fileCount: Int
    public var modified: Date?

    public var id: URL { url }

    public init(url: URL, kind: ItemKind, size: Int64, fileCount: Int = 1, modified: Date? = nil) {
        self.url = url
        self.kind = kind
        self.size = size
        self.fileCount = fileCount
        self.modified = modified
    }
}

/// The name of a Library item the match rules tied to an app, with the kind of place it is in.
public struct AttachedName: Codable, Hashable, Sendable {
    public var kind: ItemKind
    public var name: String

    public init(kind: ItemKind, name: String) {
        self.kind = kind
        self.name = name
    }
}

/// An app that was removed with Winnow, as the history remembers it. Only what such an app
/// left behind is ever listed as leftovers.
public struct RemovedApp: Hashable, Sendable {
    public var bundleID: String
    public var name: String
    /// The Library items the rules tied to the app when it was removed, whether they went to
    /// the Trash or not.
    public var attached: Set<AttachedName>

    public init(bundleID: String, name: String, attached: Set<AttachedName> = []) {
        self.bundleID = bundleID
        self.name = name
        self.attached = attached
    }
}

/// What an app that was removed with Winnow left behind in the Library.
public struct LeftoverGroup: Identifiable, Hashable, Sendable {
    /// The app's bundle identifier, as the history has it.
    public var ownerID: String
    public var name: String
    public var items: [RelatedItem]

    public var id: String { ownerID.lowercased() }
    public var size: Int64 { items.reduce(0) { $0 + $1.size } }
    public var fileCount: Int { items.reduce(0) { $0 + $1.fileCount } }
    public var modified: Date? { items.compactMap(\.modified).max() }

    public init(ownerID: String, name: String, items: [RelatedItem]) {
        self.ownerID = ownerID
        self.name = name
        self.items = items
    }
}

/// The folders everything is read from. Injected, so tests run on temporary folders and the
/// scanners never reach for the real home folder themselves.
public struct ScanRoots: Sendable, Hashable {
    public var home: URL
    /// Folders that hold apps; each is read one level of subfolders deep.
    public var applicationFolders: [URL]
    /// Folders that belong to the system. An app inside one is never removable.
    public var systemFolders: [URL]
    /// Folders with launch agents and daemons (property lists), of the user and of the Mac.
    /// A service that carries a removed app's identifier and whose program is still there
    /// keeps that app's files out of the leftovers.
    public var serviceFolders: [URL]
    /// Folders with bundles that are no apps: preference panes, plug-ins, drivers, helper
    /// tools. One that carries a removed app's identifier does the same.
    public var bundleFolders: [URL]

    /// Where other volumes are mounted. A volume's own Trash is below it, and a program on a
    /// volume that is not mounted right now is not gone.
    public var volumesFolder: URL

    /// The top of the volume macOS started from (`/`). Its Trash for items from outside the
    /// home folder's volume is `.Trashes/<user id>` there.
    public var bootVolume: URL

    /// The Library of the Mac itself (`/Library`). What an app put there needs an
    /// administrator to remove; Winnow only lists it (`AdminPartFinder`). Nil lists nothing.
    public var macLibrary: URL?

    public var library: URL { home.appending(path: "Library", directoryHint: .isDirectory) }

    public init(
        home: URL,
        applicationFolders: [URL],
        systemFolders: [URL],
        serviceFolders: [URL] = [],
        bundleFolders: [URL] = [],
        volumesFolder: URL = URL(filePath: "/Volumes"),
        bootVolume: URL = URL(filePath: "/"),
        macLibrary: URL? = nil
    ) {
        self.volumesFolder = volumesFolder.standardizedFileURL
        self.bootVolume = bootVolume.standardizedFileURL
        self.macLibrary = macLibrary?.standardizedFileURL
        self.home = home.standardizedFileURL
        self.applicationFolders = applicationFolders.map(\.standardizedFileURL)
        self.systemFolders = systemFolders.map(\.standardizedFileURL)
        self.serviceFolders = serviceFolders.map(\.standardizedFileURL)
        self.bundleFolders = bundleFolders.map(\.standardizedFileURL)
    }
}
