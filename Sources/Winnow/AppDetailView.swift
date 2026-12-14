import SwiftUI
import WinnowKit

/// One app and everything that belongs to it, with a checkbox per part.
struct AppDetailView: View {
    @Bindable var app: AppModel
    @Bindable var model: DetailModel

    var body: some View {
        content
            .navigationTitle(model.app.name)
            .toolbar(removing: .title)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button(app.screen.title, systemImage: "chevron.left") { app.closeDetail() }
                        .labelStyle(.titleAndIcon)
                        .help(L("Back to the list"))
                }
                RefreshButton(app: app)
                ToolbarSpacer(.fixed, placement: .automatic)
                ToolbarItem(placement: .automatic) {
                    Button(L("Show in Finder"), systemImage: "folder") { app.showInFinder() }
                        .help(L("Show \(model.app.name) in Finder"))
                }
            }
    }

    /// The app itself is known at once; its parts show the loader until they are read. One
    /// scroll view for both, so the header stays in place when the parts come in. A refresh
    /// reads the parts again with the list in place. The loader has a fixed height, never one
    /// taken from the scroll view: that makes the window lay out without end on macOS 27.
    private var content: some View {
        ScrollView {
            if model.isLoading {
                LoadingView(text: L("Looking for parts…"))
                    .frame(maxWidth: .infinity, minHeight: 320)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        PartRow(item: item, isOn: binding(for: item), isLocked: model.protection != nil)
                            .rowSeparator(leading: PartRow.textStart, isShown: index < model.items.count - 1)
                            .staggered(index)
                    }
                }
                .groupedCard()
                .padding(.horizontal, Theme.edge)
                if !model.adminParts.isEmpty {
                    AdminPartsSection(parts: model.adminParts)
                        .padding(.horizontal, Theme.edge)
                        .padding(.top, 20)
                }
            }
        }
        .scrollDisabled(model.isLoading)
        .safeAreaBar(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                header
                if !model.isLoading {
                    if model.protection == .running, model.isOpenHere {
                        NoticeBlock(text: Protection.running.explanation(for: model.app.name)) {
                            Button(L("Quit \(model.app.name)")) { app.quitOpenApp() }
                                .secondaryActionStyle()
                        }
                        .padding(.horizontal, Theme.edge)
                        .padding(.bottom, 12)
                    } else if let notice {
                        NoticeBlock(text: notice)
                            .padding(.horizontal, Theme.edge)
                            .padding(.bottom, 12)
                    }
                    if model.protection == nil, model.runState == .backgroundOnly {
                        NoticeBlock(text: L("\(model.app.name) has background services running. Winnow stops them before it moves the app to the Trash."))
                            .padding(.horizontal, Theme.edge)
                            .padding(.bottom, 12)
                    }
                    if model.protection == nil, model.needsAdministrator {
                        NoticeBlock(text: L("\(model.app.name) belongs to the system. When you move it to the Trash, macOS asks for an administrator password."))
                            .padding(.horizontal, Theme.edge)
                            .padding(.bottom, 12)
                    }
                    HStack(spacing: 12) {
                        Color.clear.frame(width: 28, height: 1)
                        ColumnTitle(L("Kind")).frame(width: 170, alignment: .leading)
                        ColumnTitle(L("Location")).frame(maxWidth: .infinity, alignment: .leading)
                        ColumnTitle(L("Size")).frame(width: 80, alignment: .trailing)
                        Color.clear.frame(width: 28, height: 1)
                    }
                    .columnTitleBar()
                }
            }
        }
        .safeAreaBar(edge: .bottom, spacing: 0) { footer }
        .softScrollEdges()
    }

    /// Why nothing can be removed, or why only the app itself is offered.
    private var notice: String? {
        let name = model.app.name
        if let protection = model.protection { return protection.explanation(for: name) }
        switch model.offer {
        case .offered:
            return nil
        case .otherCopies(let copies):
            let places = copies.map { Format.path($0) }.formatted(.list(type: .and))
            return L("Another copy of \(name) is at \(places). Both use the same files in the Library, so only the app itself is offered.")
        case .unknown:
            return L("Winnow could not find out whether another copy of \(name) is on this Mac, so only the app itself is offered.")
        case .appleApp:
            return L("\(name) is an app from Apple. Its files in the Library are part of macOS, so only the app itself is offered.")
        case .noUsableIdentifier:
            return L("\(name) has no identifier that Winnow can match files on, so only the app itself is offered.")
        }
    }

    /// The app in a grey header card: icon, name, chips and the total.
    private var header: some View {
        HStack(spacing: 16) {
            FileIcon(url: model.app.url, size: 60)
                .rises(after: 0)
            VStack(alignment: .leading, spacing: 6) {
                Text(model.app.name)
                    .font(.system(size: 24, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    if let version = model.app.version {
                        Pill(text: L("Version \(version)"))
                    }
                    Pill(text: model.app.lastUsed.map { L("Last used \(Format.day($0).lowercased())") } ?? L("Last use unknown"))
                }
            }
            .rises(after: 0.05)
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 2) {
                if !model.isLoading {
                    CountUp(value: Double(model.totalSize)) { Format.bytes(Int64($0)) }
                        .font(.system(size: 28, weight: .bold))
                    Text(model.items.count == 1 ? L("1 part found") : L("\(Format.count(model.items.count)) parts found"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .groupedCard()
        .padding(.horizontal, Theme.edge)
        .padding(.top, 4)
        .padding(.bottom, 14)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text(L("\(Format.count(model.selection.count)) of \(Format.count(model.items.count)) selected, \(Format.bytes(model.selectedSize))"))
                .fontWeight(.semibold)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(L("Cancel")) { app.closeDetail() }
                .secondaryActionStyle()
                .keyboardShortcut(.cancelAction)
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

    private func binding(for item: RelatedItem) -> Binding<Bool> {
        Binding(
            get: { model.selection.contains(item.url) },
            set: { isOn in
                if isOn { model.selection.insert(item.url) } else { model.selection.remove(item.url) }
            }
        )
    }
}

private struct PartRow: View {
    var item: RelatedItem
    @Binding var isOn: Bool
    var isLocked: Bool

    /// Where the text starts in the row: after the checkbox.
    static let textStart = Theme.rowInset + 28 + 12

    var body: some View {
        HStack(spacing: 12) {
            Toggle(L("Remove \(item.kind.title)"), isOn: $isOn)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(isLocked)
                .frame(width: 28)
            Text(item.kind.title)
                .fontWeight(.semibold)
                .lineLimit(1)
                .frame(width: 170, alignment: .leading)
            Text(Format.path(item.url))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(Format.path(item.url))
            Text(Format.bytes(item.size))
                .monospacedDigit()
                .frame(width: 80, alignment: .trailing)
            Button(L("Show \(item.kind.title) in Finder"), systemImage: "folder") { Reveal.inFinder([item.url]) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .frame(width: 28)
                .help(L("Show in Finder"))
        }
        .padding(.horizontal, Theme.rowInset)
        .frame(height: 44)
        .contentShape(Rectangle())
        .onTapGesture { if !isLocked { isOn.toggle() } }
        .modifier(RowHover())
    }
}

/// The app's parts in the Mac's own Library: listed so the user knows of them, never offered.
private struct AdminPartsSection: View {
    var parts: [AdminPart]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(L("Needs an administrator"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                HelpTip(text: L("These parts are in the Library of this Mac, not in yours. Removing them needs an administrator, so Winnow does not touch them. The app's own uninstaller can remove them, or you can in Finder."))
            }
            .padding(.horizontal, Theme.rowInset)
            VStack(spacing: 0) {
                ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                    HStack(spacing: 12) {
                        Text(part.url.lastPathComponent)
                            .fontWeight(.semibold)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(width: 260, alignment: .leading)
                        Text(Format.path(part.url))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .help(Format.path(part.url))
                        Button(L("Show \(part.url.lastPathComponent) in Finder"), systemImage: "folder") { Reveal.inFinder([part.url]) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .frame(width: 28)
                            .help(L("Show in Finder"))
                    }
                    .padding(.horizontal, Theme.rowInset)
                    .frame(height: 44)
                    .rowSeparator(leading: Theme.rowInset, isShown: index < parts.count - 1)
                }
            }
            .groupedCard()
        }
    }
}
