import SwiftUI
import WinnowKit

/// Files of apps that are no longer on this Mac, one row per former app.
struct LeftoversView: View {
    @Bindable var app: AppModel
    @State private var expanded: Set<String> = []
    @State private var entrance = EntranceClock()

    private var totalSize: Int64 { app.leftovers.reduce(0) { $0 + $1.size } }
    private var selectedSize: Int64 { app.selectedLeftovers.reduce(0) { $0 + $1.size } }

    var body: some View {
        content
            .navigationTitle(Screen.leftovers.title)
            .toolbar(removing: .title)
            .toolbar {
                PageTitle(
                    title: Screen.leftovers.title,
                    help: L("What is left of apps you removed with Winnow. Nothing is checked until you check it."),
                    total: app.leftovers.isEmpty ? nil : Format.bytes(totalSize)
                )
                RefreshButton(app: app)
            }
            .task {
                try? await Task.sleep(for: EntranceClock.duration)
                entrance.finish()
            }
    }

    /// The first search shows the loader in place of everything. After that the list stays
    /// while a refresh runs.
    @ViewBuilder
    private var content: some View {
        if !app.hasScannedLeftovers {
            CenteredState { LoadingView(text: L("Looking for leftovers…")) }
        } else if app.leftovers.isEmpty {
            CenteredState {
                ContentUnavailableView {
                    Label(L("Nothing left of apps you removed with Winnow"), systemImage: "checkmark.circle")
                } description: {
                    Text(L("When you remove an app with Winnow and keep some of its parts, they are listed here."))
                }
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(app.leftovers.enumerated()), id: \.element.id) { index, group in
                        LeftoverRow(
                            group: group,
                            title: group.name,
                            isOn: binding(for: group),
                            isExpanded: expandedBinding(for: group)
                        )
                        .rowSeparator(leading: LeftoverRow.textStart, isShown: index < app.leftovers.count - 1)
                        .staggered(index, isActive: entrance.isRunning)
                    }
                }
                .groupedCard()
                .padding(.horizontal, Theme.edge)
            }
            .safeAreaBar(edge: .top, spacing: 0) {
                HStack(spacing: 12) {
                    Color.clear.frame(width: 28, height: 1)
                    ColumnTitle(L("From App"))
                        .padding(.leading, LeftoverRow.textStart - LeftoverRow.checkboxEnd)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ColumnTitle(L("Files")).frame(width: 130, alignment: .leading)
                    ColumnTitle(L("Last Changed")).frame(width: 170, alignment: .leading)
                    ColumnTitle(L("Size")).frame(width: 80, alignment: .trailing)
                    Color.clear.frame(width: 28, height: 1)
                }
                .columnTitleBar()
            }
            .safeAreaBar(edge: .bottom, spacing: 0) { footer }
            .softScrollEdges()
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text(L("\(Format.count(app.selectedLeftovers.count)) of \(Format.count(app.leftovers.count)) selected, \(Format.bytes(selectedSize))"))
                .fontWeight(.semibold)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(L("Show in Finder")) { app.showInFinder() }
                .secondaryActionStyle()
                .disabled(!app.canShowInFinder)
            Button(L("Move to Trash"), systemImage: "trash") { app.moveToTrash() }
                .labelStyle(.titleAndIcon)
                .destructiveActionStyle()
                .disabled(!app.canMoveToTrash)
        }
        .controlSize(.large)
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .frame(height: 60)
        .floatingBar(cornerRadius: Theme.barRadius)
        .padding(.horizontal, Theme.footerEdge)
        .padding(.bottom, 16)
        .padding(.top, 12)
        .rises(after: 0.45)
    }

    private func binding(for group: LeftoverGroup) -> Binding<Bool> {
        Binding(
            get: { app.leftoverSelection.contains(group.id) },
            set: { isOn in
                if isOn { app.leftoverSelection.insert(group.id) } else { app.leftoverSelection.remove(group.id) }
            }
        )
    }

    private func expandedBinding(for group: LeftoverGroup) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(group.id) },
            set: { isOn in
                if isOn { expanded.insert(group.id) } else { expanded.remove(group.id) }
            }
        )
    }
}

private struct LeftoverRow: View {
    var group: LeftoverGroup
    var title: String
    @Binding var isOn: Bool
    @Binding var isExpanded: Bool

    /// Where the checkbox column ends, and where the name starts: after the checkbox and the
    /// letter tile.
    static let checkboxEnd = Theme.rowInset + 28 + 12
    static let textStart = checkboxEnd + 36 + 12

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Toggle(L("Remove leftovers of \(title)"), isOn: $isOn)
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .frame(width: 28)
                HStack(spacing: 12) {
                    Text(String(title.prefix(1)).uppercased())
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 36, height: 36)
                        .overlay {
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        }
                        .accessibilityHidden(true)
                    Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(Format.files(group.fileCount))
                    .foregroundStyle(.secondary)
                    .frame(width: 130, alignment: .leading)
                Text(group.modified.map { Format.day($0) } ?? L("Unknown"))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: 170, alignment: .leading)
                Text(Format.bytes(group.size))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .frame(width: 80, alignment: .trailing)
                Button(
                    isExpanded ? L("Hide the files of \(title)") : L("Show the files of \(title)"),
                    systemImage: "chevron.right"
                ) { isExpanded.toggle() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 28)
                    .help(isExpanded ? L("Hide the files") : L("Show the files"))
            }
            .padding(.horizontal, Theme.rowInset)
            .frame(height: 52)
            .contentShape(Rectangle())
            .onTapGesture { isOn.toggle() }

            if isExpanded {
                VStack(spacing: 0) {
                    ForEach(group.items) { item in
                        HStack(spacing: 12) {
                            Text(item.kind.title).frame(width: 150, alignment: .leading)
                            Text(Format.path(item.url))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .help(Format.path(item.url))
                            Text(Format.bytes(item.size)).monospacedDigit().foregroundStyle(.secondary)
                            Button(L("Show \(item.kind.title) in Finder"), systemImage: "folder") { Reveal.inFinder([item.url]) }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.borderless)
                                .help(L("Show in Finder"))
                        }
                        .frame(height: 30)
                    }
                }
                .padding(.leading, Self.textStart)
                .padding(.trailing, Theme.rowInset)
                .padding(.bottom, 8)
            }
        }
        .modifier(RowHover())
    }
}
