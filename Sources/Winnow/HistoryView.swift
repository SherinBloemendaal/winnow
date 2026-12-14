import SwiftUI
import WinnowKit

/// Past removals, newest first, each with a way back while it is still in the Trash.
struct HistoryView: View {
    @Bindable var app: AppModel
    @State private var isConfirmingClear = false
    @State private var entrance = EntranceClock()

    var body: some View {
        content
            .navigationTitle(Screen.history.title)
            .toolbar {
                RefreshButton(app: app)
                ToolbarSpacer(.fixed, placement: .automatic)
                ToolbarItem(placement: .automatic) {
                    Button(L("Clear History…"), systemImage: "clock.badge.xmark") { isConfirmingClear = true }
                        .disabled(app.history.isEmpty || !app.canChangeHistory)
                        .help(L("Empty this list. What is in the Trash stays there."))
                }
            }
            .clearHistoryDialog(isPresented: $isConfirmingClear, app: app)
            .task {
                try? await Task.sleep(for: EntranceClock.duration)
                entrance.finish()
            }
    }

    /// The history is read from its file at once, so this screen never waits for a scan.
    @ViewBuilder
    private var content: some View {
        if app.history.isEmpty {
            CenteredState {
                ContentUnavailableView {
                    Label(L("Nothing removed yet"), systemImage: Screen.history.systemImage)
                } description: {
                    Text(L("What you move to the Trash with Winnow is listed here, so you can put it back."))
                }
            }
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(app.history.enumerated()), id: \.element.id) { index, record in
                        row(record)
                            .rowSeparator(leading: Theme.rowInset, isShown: index < app.history.count - 1)
                            .staggered(index, isActive: entrance.isRunning)
                    }
                }
                .groupedCard()
                .padding(.horizontal, Theme.edge)
                .padding(.bottom, 16)
            }
            .safeAreaBar(edge: .top, spacing: 0) {
                HStack(spacing: 12) {
                    ColumnTitle(L("Removed")).frame(maxWidth: .infinity, alignment: .leading)
                    ColumnTitle(L("Date")).frame(width: 170, alignment: .leading)
                    ColumnTitle(L("Parts")).frame(width: 80, alignment: .leading)
                    ColumnTitle(L("Size")).frame(width: 80, alignment: .trailing)
                    Color.clear.frame(width: 190, height: 1)
                }
                .columnTitleBar()
            }
            .softScrollEdges()
        }
    }

    private func row(_ record: RemovalRecord) -> some View {
        // An app's own removal shows under its name, what it left behind as leftovers of it.
        let owner = record.name ?? record.bundleID ?? ""
        let title = record.source == .leftovers ? L("Leftovers of \(owner)") : owner
        return VStack(alignment: .leading, spacing: 0) {
            columns(record, title: title)
            if record.movedWithAdministrator || !record.stoppedServices.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    // Put back asks for the password again.
                    if record.movedWithAdministrator {
                        Label(L("Moved to the Trash with an administrator password."), systemImage: "lock.fill")
                            .foregroundStyle(.secondary)
                    }
                    // Put back does not start them again; the app does when it is opened.
                    if !record.stoppedServices.isEmpty {
                        Label(L("Background services stay stopped until you open \(owner) again or log in again."), systemImage: "pause.circle.fill")
                            .foregroundStyle(Theme.warning)
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, Theme.rowInset)
                .padding(.bottom, 12)
            }
        }
        .modifier(RowHover())
    }

    private func columns(_ record: RemovalRecord, title: String) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(Format.date(record.date))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 170, alignment: .leading)
            Text(Format.count(record.items.count))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 80, alignment: .leading)
            Text(Format.bytes(record.size))
                .fontWeight(.semibold)
                .monospacedDigit()
                .frame(width: 80, alignment: .trailing)
            Group {
                if app.restorable.contains(record.id) {
                    Button(L("Put Back"), systemImage: "arrow.uturn.backward") { app.putBack([record]) }
                        .labelStyle(.titleAndIcon)
                        .secondaryActionStyle()
                        .disabled(!app.canPutBack(record))
                        .accessibilityLabel(L("Put \(title) back"))
                } else if record.items.isEmpty {
                    Text(L("Nothing was moved")).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text(L("No longer in the Trash")).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: 190, alignment: .trailing)
        }
        .padding(.horizontal, Theme.rowInset)
        .frame(height: 52)
    }
}

extension View {
    /// The question before the history is emptied, the same from the list and from Settings.
    func clearHistoryDialog(isPresented: Binding<Bool>, app: AppModel) -> some View {
        confirmationDialog(L("Clear the history?"), isPresented: isPresented, titleVisibility: .visible) {
            Button(L("Clear History"), role: .destructive) { app.clearHistory() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Only the list goes. What is in the Trash stays there, but Winnow can no longer put it back for you or list what those apps left behind."))
        }
    }
}
