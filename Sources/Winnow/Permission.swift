import AppKit
import SwiftUI

/// A permission of Privacy & Security that Winnow asks the user for, in the first-launch
/// sheet and in Settings.
enum Permission: CaseIterable, Identifiable {
    /// Lets Winnow move other apps. macOS has no way for an app to read or request it, so
    /// its state is never shown.
    case appManagement
    /// Lets Winnow read every folder in the Library.
    case fullDiskAccess

    var id: Self { self }

    var name: String {
        switch self {
        case .appManagement: L("App Management")
        case .fullDiskAccess: L("Full Disk Access")
        }
    }

    var explanation: String {
        switch self {
        case .appManagement: L("Lets Winnow move apps to the Trash. Without it, macOS stops Winnow when it removes an app.")
        case .fullDiskAccess: L("Without this access Winnow cannot see every folder in your Library and finds fewer parts.")
        }
    }

    /// The page of System Settings where the user turns it on for Winnow.
    var settingsURL: URL {
        switch self {
        case .appManagement: URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AppBundles")!
        case .fullDiskAccess: URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!
        }
    }

    /// What VoiceOver reads for the button that opens `settingsURL`.
    var openLabel: String {
        switch self {
        case .appManagement: L("Open App Management in System Settings")
        case .fullDiskAccess: L("Open Full Disk Access in System Settings")
        }
    }

    /// Whether Winnow can tell if the user turned it on.
    var isStatusReadable: Bool { self == .fullDiskAccess }

    /// Whether it is on, or nil when that cannot be read (`isStatusReadable`).
    var isGranted: Bool? {
        switch self {
        case .appManagement: nil
        case .fullDiskAccess: FullDiskAccess.isGranted
        }
    }

    func openSettings() {
        NSWorkspace.shared.open(settingsURL)
    }
}

/// Whether Winnow may read every folder in the Library.
enum FullDiskAccess {
    /// macOS only lets an app with Full Disk Access list this folder. Reading it changes nothing.
    static var isGranted: Bool {
        let probe = URL.libraryDirectory.appending(path: "Application Support/com.apple.TCC")
        return (try? FileManager.default.contentsOfDirectory(atPath: probe.path(percentEncoded: false))) != nil
    }
}

/// One permission as a row of a form: its name with the explanation behind a question mark,
/// whether it is on when that can be read, and a button to its page in System Settings. The
/// state is read again whenever Winnow becomes active, as the user comes back from there.
struct PermissionRow: View {
    let permission: Permission
    @State private var isGranted: Bool?

    init(_ permission: Permission) {
        self.permission = permission
        _isGranted = State(initialValue: permission.isGranted)
    }

    var body: some View {
        LabeledContent {
            HStack(spacing: 10) {
                if let isGranted {
                    Pill(
                        text: isGranted ? L("Granted") : L("Not granted"),
                        color: isGranted ? Theme.success : Theme.failure
                    )
                }
                Button(L("Open System Settings")) { permission.openSettings() }
                    .accessibilityLabel(permission.openLabel)
            }
        } label: {
            HStack(spacing: 6) {
                Text(permission.name)
                HelpTip(text: permission.explanation)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isGranted = permission.isGranted
        }
    }
}

/// The sheet on the main window at the first launch: the permissions Winnow works with.
struct PermissionsSheet: View {
    let finish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("Permissions"))
                .font(.title2.bold())
                .padding([.horizontal, .top], 20)
            Form {
                ForEach(Permission.allCases) { PermissionRow($0) }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("Continue"), action: finish)
                    .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 520)
    }
}
