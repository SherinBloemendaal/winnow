import Foundation

/// Bundle identifiers, the only thing files are matched on.
public enum BundleID {
    private static func parts(_ id: String) -> [Substring]? {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, id.utf8.count <= 155 else { return nil }
        let wellFormed = parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        }
        return wellFormed ? parts : nil
    }

    /// At least two dot-separated parts of letters, digits, hyphens and underscores.
    /// Anything else is never used for matching: the app then only offers its own bundle.
    public static func isValid(_ id: String) -> Bool {
        parts(id) != nil
    }

    /// At least three parts (`com.vendor.app`). Only such an identifier may match names that
    /// merely start with it; `com.vendor` followed by a dot would claim a whole vendor.
    public static func isSpecific(_ id: String) -> Bool {
        (parts(id)?.count ?? 0) >= 3
    }

    /// An identifier read from the name of a helper tool rather than from an Info.plist:
    /// specific, and starting with a part of letters only, as reverse-DNS names do.
    public static func looksLikeIdentifier(_ name: String) -> Bool {
        guard let parts = parts(name), parts.count >= 3 else { return false }
        return parts[0].allSatisfy(\.isLetter)
    }

    /// `name` is `id` itself or `id` followed by a dot and more. Both lowercased.
    static func covers(_ id: String, _ name: String) -> Bool {
        name == id || name.hasPrefix(id + ".")
    }

    /// True when the two identifiers are the same or one extends the other with a dot.
    static func related(_ a: String, _ b: String) -> Bool {
        covers(a, b) || covers(b, a)
    }

    /// The first three parts: the apps that share an app group usually share these.
    static func family(_ id: String) -> String {
        id.split(separator: ".").prefix(3).joined(separator: ".")
    }

    /// Ten capital letters or digits and a dot: an Apple developer team id in front of a name.
    private static func hasTeamPrefix(_ name: Substring) -> Bool {
        let prefix = name.prefix(11)
        guard prefix.count == 11, prefix.last == "." else { return false }
        return prefix.dropLast().allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) }
    }

    /// The name without a team id and without `group.` in front, in either order
    /// (`J6S6Q257EK.group.ch.protonvpn.mac`, `group.J6S6Q257EK.ch.protonvpn.mac`). What is left
    /// is the identifier the name was built from.
    static func strippingGroupPrefixes(_ name: String) -> String {
        var rest = Substring(name)
        var strippedTeam = false
        var strippedGroup = false
        while true {
            if !strippedTeam, hasTeamPrefix(rest) {
                rest = rest.dropFirst(11)
                strippedTeam = true
            } else if !strippedGroup, rest.lowercased().hasPrefix("group.") {
                rest = rest.dropFirst(6)
                strippedGroup = true
            } else {
                return String(rest)
            }
        }
    }

    /// True for identifiers that belong to macOS rather than to an app someone installed:
    /// anything with `com.apple` in it, wherever it stands (`group.com.apple.notes`,
    /// `systemgroup.com.apple.icloud.x`, `243LU875E5.groups.com.apple.podcasts`), and names
    /// that start with one of the system's own prefixes. Lowercased input.
    static func isSystemOwned(_ id: String) -> Bool {
        let parts = id.split(separator: ".")
        for index in parts.indices.dropLast() where parts[index] == "com" && parts[index + 1] == "apple" {
            return true
        }
        return systemPrefixes.contains { id == $0 || id.hasPrefix($0 + ".") }
    }

    /// Prefixes macOS uses for its own files: the printing system, the shared containers of
    /// system services, and Shortcuts (which kept the identifier of the app Apple bought).
    static let systemPrefixes = ["org.cups", "systemgroup", "groups", "is.workflow"]
}
