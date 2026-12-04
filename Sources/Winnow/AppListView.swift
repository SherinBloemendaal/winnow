import SwiftUI
import WinnowKit

/// The overview: the apps of one sidebar list, with search, sorting and the drop zone.
struct AppListView: View {
    @Bindable var app: AppModel
    @FocusState private var isSearching: Bool
    @State private var entrance = EntranceClock()
    @State private var isDropTargeted = false

    var body: some View {
        content
            .dropDestination(for: URL.self) { urls, _ in
                app.open(urls)
            } isTargeted: {
                isDropTargeted = $0
            }
            .navigationTitle(app.screen.title)
            .toolbar(removing: .title)
            .searchable(text: $app.search, placement: .toolbar, prompt: Text(L("Search apps")))
            .searchFocused($isSearching)
            .onChange(of: app.searchRequests) { isSearching = true }
            .toolbar {
                PageTitle(title: app.screen.title)
                ToolbarItem(placement: .primaryAction) {
                    Picker(L("Sort By"), selection: $app.sort) {
                        ForEach(AppSort.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .help(L("Sort By"))
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
                RefreshButton(app: app)
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    Button(L("Choose App…"), systemImage: "plus.app") { app.chooseApp() }
                        .help(L("Choose an app to see its parts"))
                }
            }
            .task {
                try? await Task.sleep(for: EntranceClock.duration)
                entrance.finish()
            }
    }

    /// The first scan shows the loader in place of everything, column titles included. After
    /// that the list stays while a refresh runs.
    @ViewBuilder
    private var content: some View {
        let apps = app.visibleApps
        if !app.hasScanned {
            CenteredState { LoadingView(text: L("Looking for apps…")) }
        } else if apps.isEmpty {
            CenteredState {
                ContentUnavailableView {
                    Label(emptyTitle, systemImage: app.search.isEmpty ? app.screen.systemImage : "magnifyingglass")
                } description: {
                    if let emptyDescription { Text(emptyDescription) }
                }
            }
            .safeAreaBar(edge: .bottom, spacing: 0) { dropZone }
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(apps.enumerated()), id: \.element.id) { index, item in
                        Button { app.open(item) } label: { AppRow(app: item) }
                            .buttonStyle(RowButtonStyle())
                            .rowSeparator(leading: AppRow.textStart, isShown: index < apps.count - 1)
                            .staggered(index, isActive: entrance.isRunning)
                    }
                }
                .groupedCard()
                .padding(.horizontal, Theme.edge)
            }
            .safeAreaBar(edge: .top, spacing: 0) {
                HStack(spacing: 12) {
                    ColumnTitle(L("App"))
                        .padding(.leading, AppRow.textStart - Theme.rowInset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ColumnTitle(L("Last Used")).frame(width: 150, alignment: .leading)
                    ColumnTitle(L("Size")).frame(width: 90, alignment: .trailing)
                    Color.clear.frame(width: 20, height: 1)
                }
                .columnTitleBar()
            }
            .safeAreaBar(edge: .bottom, spacing: 0) { dropZone }
            .softScrollEdges()
        }
    }

    private var dropZone: some View {
        DropZone(isTargeted: isDropTargeted)
            .padding(.horizontal, Theme.edge)
            .padding(.bottom, 16)
            .padding(.top, 12)
    }

    private var emptyTitle: String {
        if !app.search.isEmpty { return L("No apps match \(app.search)") }
        switch app.screen {
        case .largeApps: return L("No apps of \(app.settings.largeThreshold.title) or more")
        case .unusedApps: return L("Every app was used in the last \(app.settings.unusedPeriod.title)")
        default: return L("No apps found")
        }
    }

    /// Where the bound of the list can be changed, when the list has one.
    private var emptyDescription: String? {
        guard app.search.isEmpty else { return nil }
        switch app.screen {
        case .largeApps: return L("You can change from what size an app counts as large in Settings.")
        case .unusedApps: return L("You can change after how long an app counts as not used in Settings.")
        default: return nil
        }
    }
}

private struct AppRow: View {
    var app: InstalledApp

    /// Where the name starts in the row: after the icon.
    static let textStart = Theme.rowInset + 36 + 12

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                FileIcon(url: app.url, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    if let version = app.version {
                        Text(L("Version \(version)")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(app.lastUsed.map { Format.day($0) } ?? L("Unknown"))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 150, alignment: .leading)
            Group {
                if let size = app.size {
                    Text(Format.bytes(size)).fontWeight(.semibold).monospacedDigit()
                } else {
                    ProgressView().controlSize(.small).accessibilityLabel(L("Measuring"))
                }
            }
            .frame(width: 90, alignment: .trailing)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Theme.rowInset)
        .frame(height: 52)
    }
}

/// Where an app can be dropped. The whole list takes the drop; this shows that it does.
private struct DropZone: View {
    var isTargeted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDown = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.and.arrow.down")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .offset(y: reduceMotion ? 0 : (isDown ? 3 : -2))
                .accessibilityHidden(true)
            Text(L("Drop an app here to remove it")).fontWeight(.semibold)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(isTargeted ? Theme.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        .floatingBar(cornerRadius: Theme.barRadius)
        .scaleEffect(isTargeted && !reduceMotion ? 1.02 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isTargeted)
        .rises(after: 0.5)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { isDown = true }
        }
    }
}
