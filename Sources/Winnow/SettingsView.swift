import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WinnowKit

/// The Settings window: five tabs.
struct SettingsView: View {
    @Bindable var app: AppModel
    @Bindable var updater: AppUpdater

    var body: some View {
        TabView {
            Tab(L("General"), systemImage: "slider.horizontal.3") {
                GeneralSettings(settings: app.settings)
            }
            Tab(L("Parts"), systemImage: "checklist") {
                PartsSettings(app: app)
            }
            Tab(L("Updates"), systemImage: "arrow.down.circle") {
                UpdateSettings(updater: updater)
            }
            Tab(L("Access"), systemImage: "lock") {
                AccessSettings()
            }
            Tab(L("History"), systemImage: "clock.arrow.circlepath") {
                HistorySettings(app: app)
            }
        }
        .formStyle(.grouped)
        .frame(width: 600)
        .tint(Theme.accent)
    }
}

/// A label with its explanation behind a question mark, for a settings row.
private struct TipLabel: View {
    var title: String
    var tip: String

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            HelpTip(text: tip)
        }
    }
}

private struct GeneralSettings: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section(L("Lists")) {
                Picker(L("Start screen"), selection: $settings.startScreen) {
                    ForEach(Screen.allCases) { Text($0.title).tag($0) }
                }
                Toggle(isOn: $settings.showAppleApps) {
                    TipLabel(
                        title: L("Show apps from Apple"),
                        tip: L("Apps from Apple that you can remove, such as Pages and GarageBand. Apps that are part of macOS, such as Safari, are never listed.")
                    )
                }
                Picker(L("Large from"), selection: $settings.largeThreshold) {
                    ForEach(LargeThreshold.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker(L("Not used for a long time after"), selection: $settings.unusedPeriod) {
                    ForEach(UnusedPeriod.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section(L("Removing")) {
                Toggle(isOn: $settings.confirmBeforeRemoving) {
                    TipLabel(
                        title: L("Ask for confirmation first"),
                        tip: L("Without confirmation you put everything back with Undo (⌘Z) or from the Trash.")
                    )
                }
                Toggle(isOn: $settings.showConfetti) {
                    TipLabel(
                        title: L("Show confetti after removing"),
                        tip: L("When Reduce Motion is on in Accessibility, the confetti always stays away.")
                    )
                }
            }
        }
    }
}

private struct PartsSettings: View {
    @Bindable var app: AppModel
    @State private var selection: ProtectedApp.ID?

    private var settings: AppSettings { app.settings }

    var body: some View {
        Form {
            Section(L("Checked by Default")) {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 10) {
                    ForEach(ItemKind.allCases, id: \.self) { kind in
                        Toggle(kind.title, isOn: Binding(
                            get: { settings.checkedKinds.contains(kind) },
                            set: { isOn in
                                if isOn { settings.checkedKinds.insert(kind) } else { settings.checkedKinds.remove(kind) }
                            }
                        ))
                        .toggleStyle(.checkbox)
                    }
                }
            }
            Section {
                VStack(spacing: 0) {
                    if settings.protectedApps.isEmpty {
                        Text(L("No protected apps"))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 60)
                    } else {
                        List(settings.protectedApps, selection: $selection) { item in
                            HStack(spacing: 10) {
                                FileIcon(url: item.url, size: 28)
                                Text(item.name).fontWeight(.semibold)
                                Spacer()
                                if let size = app.apps.first(where: { $0.url.path == item.url.path })?.size {
                                    Text(Format.bytes(size)).foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                            .frame(height: 34)
                        }
                        .frame(height: min(CGFloat(settings.protectedApps.count) * 44 + 8, 190))
                        .scrollContentBackground(.hidden)
                    }
                    Divider()
                    HStack(spacing: 2) {
                        Button(L("Add an app to the protected apps"), systemImage: "plus") { add() }
                            .help(L("Add App"))
                        Button(L("Take the selected app out of the protected apps"), systemImage: "minus") { remove() }
                            .disabled(selection == nil)
                            .help(L("Take App Off the List"))
                        Spacer()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .padding(.top, 8)
                }
            } header: {
                HStack(spacing: 6) {
                    Text(L("Protected Apps"))
                    HelpTip(text: L("You cannot move these apps to the Trash, not even by accident."))
                }
            }
        }
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.title = L("Protect Apps")
        panel.prompt = L("Protect")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.directoryURL = app.roots.applicationFolders.first
        guard panel.runModal() == .OK else { return }
        let scanner = AppScanner(roots: app.roots)
        for found in panel.urls.compactMap({ scanner.app(at: $0) }) {
            let path = found.url.path(percentEncoded: false)
            guard !settings.protectedApps.contains(where: { $0.path == path }) else { continue }
            settings.protectedApps.append(ProtectedApp(path: path, bundleID: found.bundleID, name: found.name))
        }
    }

    private func remove() {
        settings.protectedApps.removeAll { $0.id == selection }
        selection = nil
    }
}

private struct UpdateSettings: View {
    @Bindable var updater: AppUpdater

    var body: some View {
        Form {
            Section {
                Toggle(L("Check for updates automatically"), isOn: $updater.checksAutomatically)
                Toggle(L("Install updates automatically"), isOn: $updater.downloadsAutomatically)
                    .disabled(!updater.checksAutomatically)
            }
            Section {
                LabeledContent(L("Version"), value: AppInfo.version)
                LabeledContent(L("Last checked")) {
                    HStack {
                        Text(updater.lastCheck.map { Format.date($0) } ?? L("Never"))
                            .foregroundStyle(.secondary)
                        Button(L("Check Now")) { updater.checkForUpdates() }
                            .disabled(!updater.canCheckForUpdates)
                    }
                }
            }
            if !updater.isAvailable {
                NoticeBlock(text: L("This build cannot update itself. Download the app from the Winnow page on GitHub to get updates."))
            }
        }
        .disabled(!updater.isAvailable)
    }
}

/// Whether Winnow may read every folder in the Library.
enum FullDiskAccess {
    /// macOS only lets an app with Full Disk Access list this folder. Reading it changes nothing.
    static var isGranted: Bool {
        let probe = URL.libraryDirectory.appending(path: "Application Support/com.apple.TCC")
        return (try? FileManager.default.contentsOfDirectory(atPath: probe.path(percentEncoded: false))) != nil
    }

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!
}

private struct AccessSettings: View {
    @State private var isGranted = FullDiskAccess.isGranted

    var body: some View {
        Form {
            LabeledContent {
                HStack(spacing: 10) {
                    Pill(
                        text: isGranted ? L("Granted") : L("Not granted"),
                        color: isGranted ? Theme.success : Theme.failure
                    )
                    Button(L("Open System Settings")) { NSWorkspace.shared.open(FullDiskAccess.settingsURL) }
                        .accessibilityLabel(L("Open Full Disk Access in System Settings"))
                }
            } label: {
                TipLabel(
                    title: L("Full Disk Access"),
                    tip: L("Without this access Winnow cannot see every folder in your Library and finds fewer parts.")
                )
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            isGranted = FullDiskAccess.isGranted
        }
    }
}

private struct HistorySettings: View {
    @Bindable var app: AppModel
    @State private var isConfirmingClear = false

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            Section {
                Picker(L("Keep history"), selection: $settings.historyRetention) {
                    ForEach(HistoryRetention.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(!app.canChangeHistory)
                .onChange(of: app.settings.historyRetention) { app.applyRetention() }
                LabeledContent(
                    L("Kept"),
                    value: app.history.count == 1 ? L("1 removal") : L("\(Format.count(app.history.count)) removals")
                )
            }
            Section {
                LabeledContent {
                    Button(L("Clear…")) { isConfirmingClear = true }
                        .tint(Theme.destructive)
                        .disabled(app.history.isEmpty || !app.canChangeHistory)
                        .accessibilityLabel(L("Clear History"))
                } label: {
                    TipLabel(
                        title: L("Clear history"),
                        tip: L("Only the list goes. What is in the Trash stays there.")
                    )
                }
            }
        }
        .clearHistoryDialog(isPresented: $isConfirmingClear, app: app)
    }
}
