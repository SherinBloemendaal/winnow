import Foundation
import Observation
import WinnowKit

/// An app the user never wants to remove by accident.
struct ProtectedApp: Codable, Hashable, Identifiable {
    var path: String
    var bundleID: String?
    var name: String

    var id: String { path }
    var url: URL { URL(filePath: path) }
}

enum LargeThreshold: Int, CaseIterable, Identifiable {
    case mb500 = 500_000_000
    case gb1 = 1_000_000_000
    case gb2 = 2_000_000_000
    case gb5 = 5_000_000_000

    var id: Int { rawValue }
    var title: String { Format.bytes(Int64(rawValue)) }
}

enum UnusedPeriod: Int, CaseIterable, Identifiable {
    case months3 = 3
    case months6 = 6
    case year1 = 12
    case years2 = 24

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .months3: L("3 months")
        case .months6: L("6 months")
        case .year1: L("1 year")
        case .years2: L("2 years")
        }
    }
}

enum HistoryRetention: Int, CaseIterable, Identifiable {
    case days30 = 30
    case days90 = 90
    case year1 = 365
    case forever = 0

    var id: Int { rawValue }
    var days: Int? { self == .forever ? nil : rawValue }
    var title: String {
        switch self {
        case .days30: L("30 days")
        case .days90: L("90 days")
        case .year1: L("1 year")
        case .forever: L("Forever")
        }
    }
}

/// Where the settings are kept: the user defaults in the app, memory in tests.
protocol SettingsStorage: AnyObject {
    func stored(_ key: String) -> Any?
    func store(_ value: Any?, _ key: String)
}

extension UserDefaults: SettingsStorage {
    func stored(_ key: String) -> Any? { object(forKey: key) }
    func store(_ value: Any?, _ key: String) { set(value, forKey: key) }
}

/// The choices in the Settings window.
@Observable
final class AppSettings {
    @ObservationIgnored private let storage: any SettingsStorage

    /// What a switch is before the user ever touched it. Every switch is listed, also the
    /// ones that start off, so a default never depends on what a missing value happens to
    /// read as.
    static let registeredDefaults: [String: Bool] = [
        "showAppleApps": false,
        "confirmBeforeRemoving": false,
        "showConfetti": true,
        "confirmedAppManagement": false,
    ]

    var startScreen: Screen { didSet { storage.store(startScreen.rawValue, "startScreen") } }
    var showAppleApps: Bool { didSet { storage.store(showAppleApps, "showAppleApps") } }
    var largeThreshold: LargeThreshold { didSet { storage.store(largeThreshold.rawValue, "largeThreshold") } }
    var unusedPeriod: UnusedPeriod { didSet { storage.store(unusedPeriod.rawValue, "unusedPeriod") } }
    var confirmBeforeRemoving: Bool { didSet { storage.store(confirmBeforeRemoving, "confirmBeforeRemoving") } }
    var showConfetti: Bool { didSet { storage.store(showConfetti, "showConfetti") } }
    /// The kinds of parts that start out checked when an app opens.
    var checkedKinds: Set<ItemKind> { didSet { storage.store(checkedKinds.map(\.rawValue).sorted(), "checkedKinds") } }
    var protectedApps: [ProtectedApp] {
        didSet {
            // Encoding a list of plain strings cannot fail.
            storage.store(try? JSONEncoder().encode(protectedApps), "protectedApps")
        }
    }
    var historyRetention: HistoryRetention { didSet { storage.store(historyRetention.rawValue, "historyRetention") } }
    /// Whether the user said App Management is on for Winnow. macOS has no way to read it; a
    /// removal that macOS stops sets it back.
    var confirmedAppManagement: Bool { didSet { storage.store(confirmedAppManagement, "confirmedAppManagement") } }

    init(storage: any SettingsStorage = UserDefaults.standard) {
        self.storage = storage
        func flag(_ key: String) -> Bool {
            storage.stored(key) as? Bool ?? Self.registeredDefaults[key] ?? false
        }
        startScreen = (storage.stored("startScreen") as? String).flatMap(Screen.init(rawValue:)) ?? .allApps
        showAppleApps = flag("showAppleApps")
        largeThreshold = (storage.stored("largeThreshold") as? Int).flatMap(LargeThreshold.init(rawValue:)) ?? .gb1
        unusedPeriod = (storage.stored("unusedPeriod") as? Int).flatMap(UnusedPeriod.init(rawValue:)) ?? .months6
        confirmBeforeRemoving = flag("confirmBeforeRemoving")
        showConfetti = flag("showConfetti")
        checkedKinds = (storage.stored("checkedKinds") as? [String])
            .map { Set($0.compactMap(ItemKind.init(rawValue:))) } ?? Set(ItemKind.allCases)
        protectedApps = (storage.stored("protectedApps") as? Data)
            .flatMap { try? JSONDecoder().decode([ProtectedApp].self, from: $0) } ?? []
        historyRetention = (storage.stored("historyRetention") as? Int)
            .flatMap(HistoryRetention.init(rawValue:)) ?? .year1
        confirmedAppManagement = flag("confirmedAppManagement")
    }
}
