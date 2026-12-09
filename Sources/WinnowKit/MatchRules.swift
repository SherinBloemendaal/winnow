import Foundation

/// One place in the user's Library and how a name there is tied to a bundle identifier.
public struct LocationRule: Sendable, Hashable {
    public let kind: ItemKind
    /// Folder below `~/Library`.
    public let directory: String
    /// What follows the identifier in a name here. An empty string means the whole name.
    let suffixes: [String]
    /// Whether a name may also be the identifier followed by a dot and more.
    let allowsPrefixed: Bool
    /// Group Containers: the identifier follows a ten character team id, `group.`, or both.
    let groupPrefixed: Bool
    /// Whether a name here only counts as a leftover of a removed app when the history shows
    /// it was tied to that app at the time of removal. True where names stand for app
    /// groups, which several apps can share: the name alone proves too little afterwards.
    let leftoverNeedsRecord: Bool
}

/// The matching rules. A name belongs to an app only when it is built from the app's bundle
/// identifier in the way its location prescribes. The app's display name is never used, and a
/// name is never matched on a part of it.
///
/// Per location, with `ID` the bundle identifier (compared without regard to case):
///
/// - Application Support: folder `ID`.
/// - Caches: folder `ID`, or `ID.<more>` (for example `ID.ShipIt`).
/// - Logs: folder `ID`.
/// - Saved Application State: `ID.savedState`.
/// - Preferences: `ID.plist`, or `ID.<more>.plist`.
/// - Preferences/ByHost: `ID.plist`, or `ID.<more>.plist` (the host id sits in between).
/// - LaunchAgents: `ID.plist`, or `ID.<more>.plist`.
/// - Containers: folder `ID`, or `ID.<more>` (the app's extensions).
/// - Group Containers: `group.ID`, `<TEAMID>.ID`, `<TEAMID>.group.ID`, `group.<TEAMID>.ID`
///   or `ID`, each also with `.<more>`.
/// - HTTPStorages: folder `ID`, or file `ID.binarycookies`.
/// - WebKit: folder `ID`.
/// - Cookies: `ID.binarycookies`.
/// - Application Scripts: folder `ID`, or `ID.<more>`.
///
/// The `ID.<more>` forms apply only when `ID` has three or more parts, and never when another
/// installed app has a longer identifier that fits the name better (`com.google.Chrome` does
/// not take what belongs to `com.google.Chrome.canary`); `SafetyPolicy.owns` decides that.
///
/// The same rules decide what a removed app left behind (`Leftovers`).
public enum MatchRules {
    public static let all: [LocationRule] = [
        rule(.applicationSupport, "Application Support"),
        rule(.caches, "Caches", prefixed: true),
        rule(.logs, "Logs"),
        rule(.savedState, "Saved Application State", suffixes: [".savedState"]),
        rule(.preferences, "Preferences", suffixes: [".plist"], prefixed: true),
        rule(.preferences, "Preferences/ByHost", suffixes: [".plist"], prefixed: true),
        rule(.launchAgents, "LaunchAgents", suffixes: [".plist"], prefixed: true),
        rule(.containers, "Containers", prefixed: true),
        rule(.groupContainers, "Group Containers", prefixed: true, group: true, needsRecord: true),
        rule(.httpStorages, "HTTPStorages", suffixes: [".binarycookies", ""]),
        rule(.webKit, "WebKit"),
        rule(.cookies, "Cookies", suffixes: [".binarycookies"]),
        rule(.applicationScripts, "Application Scripts", prefixed: true, needsRecord: true),
    ]

    private static func rule(
        _ kind: ItemKind,
        _ directory: String,
        suffixes: [String] = [""],
        prefixed: Bool = false,
        group: Bool = false,
        needsRecord: Bool = false
    ) -> LocationRule {
        LocationRule(
            kind: kind,
            directory: directory,
            suffixes: suffixes,
            allowsPrefixed: prefixed,
            groupPrefixed: group,
            leftoverNeedsRecord: needsRecord
        )
    }

    /// The name without what the location adds around the identifier, in the case it is
    /// written in. More than one when the location knows several forms.
    static func stems(of name: String, rule: LocationRule) -> [String] {
        let lower = name.lowercased()
        var stems: [String] = []
        for suffix in rule.suffixes {
            if suffix.isEmpty {
                stems.append(name)
            } else if lower.hasSuffix(suffix.lowercased()), name.count > suffix.count {
                stems.append(String(name.dropLast(suffix.count)))
            }
        }
        guard rule.groupPrefixed else { return stems }
        return stems.map(BundleID.strippingGroupPrefixes)
    }

    /// How a name fits an identifier.
    enum Match: Equatable {
        /// The name is the identifier in the form of its location.
        case exact
        /// The name is the identifier followed by a dot and more; `stem` is the whole of it,
        /// in the case it is written in.
        case prefixed(stem: String)
    }

    /// Whether a name in a location is built from this bundle identifier, and how. Nil when
    /// it is not, or when the identifier is not usable for matching at all.
    static func match(name: String, bundleID: String, rule: LocationRule) -> Match? {
        match(stems: stems(of: name, rule: rule), bundleID: bundleID, allowsPrefixed: rule.allowsPrefixed)
    }

    /// The same for a name outside the user's Library: `suffix` is what follows the
    /// identifier in it (`.plist`, or nothing), and the `ID.<more>` form is always allowed for
    /// a specific identifier.
    static func match(name: String, bundleID: String, suffix: String) -> Match? {
        let stem: String
        if suffix.isEmpty {
            stem = name
        } else {
            guard name.lowercased().hasSuffix(suffix.lowercased()), name.count > suffix.count else { return nil }
            stem = String(name.dropLast(suffix.count))
        }
        return match(stems: [stem], bundleID: bundleID, allowsPrefixed: true)
    }

    private static func match(stems: [String], bundleID: String, allowsPrefixed: Bool) -> Match? {
        guard BundleID.isValid(bundleID) else { return nil }
        let id = bundleID.lowercased()
        if stems.contains(where: { $0.lowercased() == id }) { return .exact }
        guard allowsPrefixed, BundleID.isSpecific(id) else { return nil }
        return stems.first { $0.lowercased().hasPrefix(id + ".") }.map { .prefixed(stem: $0) }
    }
}
