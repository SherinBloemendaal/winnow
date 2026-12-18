import AppKit
import SwiftUI
import WinnowKit

struct ContentView: View {
    @Bindable var app: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The sidebar shows with the lists and steps aside for an app's parts and the success screen.
    @State private var columns = NavigationSplitViewVisibility.all

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            List(selection: Binding(get: { app.screen }, set: { if let screen = $0 { app.show(screen) } })) {
                Section(L("Apps")) {
                    row(.allApps)
                    row(.largeApps)
                    row(.unusedApps)
                }
                Section(L("Clean-up")) {
                    row(.leftovers)
                    row(.history)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let disk = app.disk {
                    DiskCard(disk: disk, appsSize: app.appsSize)
                        .padding(10)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.content)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: app.detail?.id)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: app.removed?.id)
        }
        .navigationSplitViewStyle(.balanced)
        .dropDestination(for: URL.self) { urls, _ in
            app.open(urls)
        }
        .onChange(of: app.isFocused, initial: true) {
            columns = app.isFocused ? .detailOnly : .all
        }
        .alert(
            app.notice?.title ?? "",
            isPresented: Binding(get: { app.notice != nil }, set: { if !$0 { app.notice = nil } }),
            presenting: app.notice
        ) { notice in
            if let permission = notice.permission {
                Button(L("Open System Settings")) { permission.openSettings() }
                    .accessibilityLabel(permission.openLabel)
            }
            Button(L("OK")) {}
        } message: { notice in
            Text(notice.message)
        }
        .confirmationDialog(
            app.pending?.title ?? "",
            isPresented: Binding(get: { app.pending != nil }, set: { if !$0 { app.pending = nil } }),
            titleVisibility: .visible,
            presenting: app.pending
        ) { request in
            Button(L("Move to Trash"), role: .destructive) { app.remove(request) }
            Button(L("Cancel"), role: .cancel) {}
        } message: { request in
            Text(request.message)
        }
        .sheet(isPresented: Binding(get: { app.isShowingPermissions }, set: { if !$0 { app.finishPermissions() } })) {
            PermissionsSheet { app.finishPermissions() }
        }
        .task { app.start() }
        .background(WindowKeyReader(isKey: $app.isMainWindowKey))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            app.becameActive()
        }
    }

    /// The tag goes last: a modifier after it hides the tag from the list's selection.
    private func row(_ screen: Screen) -> some View {
        Label(screen.title, systemImage: screen.systemImage)
        .badge(app.badge(for: screen) ?? 0)
        .tag(screen)
    }

    @ViewBuilder
    private var detail: some View {
        if let removed = app.removed {
            RemovedView(app: app, summary: removed)
                .id(removed.id)
                .transition(.opacity)
        } else if let model = app.detail {
            AppDetailView(app: app, model: model)
                .id(model.id)
                .transition(.opacity)
        } else {
            switch app.screen {
            case .allApps, .largeApps, .unusedApps: AppListView(app: app).id(app.screen)
            case .leftovers: LeftoversView(app: app)
            case .history: HistoryView(app: app)
            }
        }
    }
}

/// The disk at the bottom of the sidebar: how much is free, and how much of what is used
/// are apps.
struct DiskCard: View {
    var disk: DiskSpace
    var appsSize: Int64
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isGrown = false

    private var apps: Int64 { min(appsSize, disk.used) }
    private var other: Int64 { disk.used - apps }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(disk.volumeName, systemImage: "internaldrive")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            // The free space on a line of its own, so a long number never breaks over two lines.
            VStack(alignment: .leading, spacing: 1) {
                Text(Format.bytes(disk.available))
                    .font(.system(size: 22, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(L("free of \(Format.bytes(disk.total))"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            GeometryReader { proxy in
                let total = max(Double(disk.total), 1)
                HStack(spacing: 2) {
                    Rectangle().fill(Theme.accent).frame(width: proxy.size.width * Double(apps) / total)
                    Rectangle().fill(Color.secondary.opacity(0.7)).frame(width: proxy.size.width * Double(other) / total)
                    Spacer(minLength: 0)
                }
                .scaleEffect(x: isGrown || reduceMotion ? 1 : 0, anchor: .leading)
            }
            .frame(height: 8)
            .background(Theme.chip)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityElement()
            .accessibilityLabel(L("\(Format.bytes(disk.used)) of \(Format.bytes(disk.total)) in use, of which \(Format.bytes(apps)) apps"))
            // One legend per line: side by side they are cut off in a sidebar of normal width.
            VStack(alignment: .leading, spacing: 3) {
                legend(L("Apps \(Format.bytes(apps))"), color: Theme.accent)
                legend(L("Other \(Format.bytes(other))"), color: Color.secondary.opacity(0.7))
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.separator, lineWidth: 0.5)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.9).delay(0.35)) { isGrown = true }
        }
    }

    private func legend(_ text: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// Tells whether the window this view is in has the keyboard.
private struct WindowKeyReader: NSViewRepresentable {
    @Binding var isKey: Bool

    func makeNSView(context: Context) -> NSView {
        let view = ReportingView()
        view.report = { isKey = $0 }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    private final class ReportingView: NSView {
        var report: ((Bool) -> Void)?
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            observers.forEach(center.removeObserver)
            observers = []
            guard let window else {
                report?(false)
                return
            }
            for (name, value) in [(NSWindow.didBecomeKeyNotification, true), (NSWindow.didResignKeyNotification, false)] {
                observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report?(value) }
                })
            }
            report?(window.isKeyWindow)
        }
    }
}
