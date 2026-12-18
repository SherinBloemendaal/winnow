import AppKit
import SwiftUI

/// A permission of Privacy & Security that Winnow needs. Winnow asks for both in a sheet that
/// stays until both are on, and lists them in Settings.
enum Permission: CaseIterable, Identifiable {
    /// Lets Winnow move other apps. macOS has no way for an app to read it, so the user says
    /// when it is on, and a removal that macOS stops takes that back.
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

    /// The symbol on the icon of the row, as System Settings draws its panes.
    var symbol: String {
        switch self {
        case .appManagement: "app.badge.checkmark.fill"
        case .fullDiskAccess: "folder.fill"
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
}

/// Whether Winnow may read every folder in the Library.
enum FullDiskAccess {
    /// Only a process with Full Disk Access may open the privacy databases of macOS. The one of
    /// the Mac is there on every version; the one in the home folder is not on every version.
    /// Opening them for reading changes nothing.
    static var isGranted: Bool {
        let databases = [
            URL(filePath: "/Library/Application Support/com.apple.TCC/TCC.db"),
            URL.libraryDirectory.appending(path: "Application Support/com.apple.TCC/TCC.db"),
        ]
        return databases.contains { database in
            guard let handle = FileHandle(forReadingAtPath: database.path(percentEncoded: false)) else { return false }
            try? handle.close()
            return true
        }
    }
}

/// The icon of a permission: a white symbol on a blue rounded square, like the panes of
/// Privacy & Security in System Settings.
private struct PermissionIcon: View {
    let permission: Permission

    var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(LinearGradient(colors: [Color(nsColor: NSColor(hex: 0x3D9BFF)), Color(nsColor: NSColor(hex: 0x0A6CF5))], startPoint: .top, endPoint: .bottom))
            .frame(width: 34, height: 34)
            .overlay {
                Image(systemName: permission.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

/// One permission: its icon, name and what it is for, and on the right either a checkmark
/// when it is on or the way to turn it on. App Management cannot be read, so after its page
/// was opened the row asks the user to say it is on.
struct PermissionRow: View {
    @Bindable var app: AppModel
    let permission: Permission

    var body: some View {
        HStack(spacing: 14) {
            PermissionIcon(permission: permission)
            VStack(alignment: .leading, spacing: 3) {
                Text(permission.name)
                    .font(.headline)
                Text(permission.explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            trailing
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var trailing: some View {
        if app.isGranted(permission) {
            Label(L("Granted"), systemImage: "checkmark.circle.fill")
                .labelStyle(.titleAndIcon)
                .font(.callout.weight(.medium))
                .foregroundStyle(Theme.success)
                .fixedSize()
                .transition(.opacity)
        } else {
            HStack(spacing: 8) {
                Button(L("Allow…")) { app.openSettings(for: permission) }
                    .accessibilityLabel(permission.openLabel)
                if permission == .appManagement, app.openedAppManagement {
                    Button(L("I turned it on")) { app.confirmAppManagement() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .controlSize(.regular)
            .fixedSize()
        }
    }
}

/// The sheet on the main window while a permission is missing. It cannot be closed until
/// both are on; Quit is the way out.
struct PermissionsSheet: View {
    @Bindable var app: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 72, height: 72)
                    .accessibilityHidden(true)
                Text(L("Winnow needs two permissions"))
                    .font(.title2.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 28)
            .padding(.bottom, 22)

            VStack(spacing: 0) {
                ForEach(Permission.allCases) { permission in
                    if permission != Permission.allCases.first {
                        Divider().padding(.leading, 62)
                    }
                    PermissionRow(app: app, permission: permission)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .padding(.horizontal, 24)

            HStack {
                Button(L("Quit Winnow")) { NSApp.terminate(nil) }
                Spacer()
                Button(L("Continue")) { app.finishPermissions() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!app.hasAllPermissions)
            }
            .padding(24)
        }
        .frame(width: 560)
        .interactiveDismissDisabled()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: app.hasAllPermissions)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: app.openedAppManagement)
    }
}
