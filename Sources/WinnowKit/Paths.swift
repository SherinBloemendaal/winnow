import Foundation

/// Path checks that do not trust symbolic links.
enum Paths {
    /// The real path with every symbolic link resolved, or nil when the path does not exist.
    static func real(_ url: URL) -> String? {
        url.withUnsafeFileSystemRepresentation { pointer -> String? in
            guard let pointer, let resolved = realpath(pointer, nil) else { return nil }
            defer { free(resolved) }
            return String(cString: resolved)
        }
    }

    /// What the path itself is, without following a link at its end.
    static func status(_ url: URL) -> (exists: Bool, isSymlink: Bool, isDirectory: Bool) {
        var info = stat()
        let found = url.withUnsafeFileSystemRepresentation { pointer -> Bool in
            guard let pointer else { return false }
            return lstat(pointer, &info) == 0
        }
        guard found else { return (false, false, false) }
        let type = info.st_mode & S_IFMT
        return (true, type == S_IFLNK, type == S_IFDIR)
    }

    /// Why the path itself cannot be looked at: 0 when it can, otherwise the system's error
    /// number (`ENOENT` when nothing is there, `EACCES` when looking is not allowed).
    static func lookError(_ url: URL) -> Int32 {
        var info = stat()
        return url.withUnsafeFileSystemRepresentation { pointer -> Int32 in
            guard let pointer else { return EINVAL }
            return lstat(pointer, &info) == 0 ? 0 : errno
        }
    }

    /// The real path of something that may not exist (any more): the real path of the deepest
    /// folder that does exist, followed by the rest as written. Dots are resolved first.
    static func resolved(_ url: URL) -> String {
        var existing = url.standardizedFileURL
        var rest: [String] = []
        while existing.pathComponents.count > 1 {
            if let real = real(existing) {
                return rest.isEmpty ? real : (real == "/" ? "" : real) + "/" + rest.reversed().joined(separator: "/")
            }
            rest.append(existing.lastPathComponent)
            existing = existing.deletingLastPathComponent()
        }
        return "/" + rest.reversed().joined(separator: "/")
    }

    /// True when `path` lies somewhere below `root`. Both must be real paths.
    static func isInside(_ path: String, _ root: String) -> Bool {
        path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }
}
