import AppKit
import SwiftUI
import WinnowKit

extension Color {
    /// A color that follows the window's light or dark appearance.
    static func dynamic(light: UInt32, dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

enum Theme {
    /// The Winnow blue, lighter in dark mode so it keeps its contrast.
    static let accent = Color.dynamic(light: 0x0A5FD9, dark: 0x5AA2FF)
    /// The exact blue, for the fill of the primary button.
    static let brandBlue = Color(nsColor: NSColor(hex: 0x0A5FD9))
    /// Orange-red, for the button that moves things to the Trash and nothing else.
    static let destructive = Color(nsColor: NSColor(hex: 0xC9340A))
    static let success = Color.dynamic(light: 0x1E6B30, dark: 0x58C878)
    static let warning = Color.dynamic(light: 0x9C4A00, dark: 0xF0A050)
    static let failure = Color.dynamic(light: 0xA32A08, dark: 0xFF8A66)

    static let large = Color.dynamic(light: 0x5F3DC4, dark: 0xA990FF)
    static let unused = warning
    static let leftovers = Color.dynamic(light: 0xC9340A, dark: 0xFF8A66)
    static let history = Color.dynamic(light: 0x0B7285, dark: 0x56C6DA)

    // The surfaces, in steps the way System Settings has them: the content is the window's own
    // background (white, or near black in dark mode), a card is one step towards grey on it,
    // and a chip on a card one step further. The fills are the system's translucent ones, so
    // each step works on whatever it lies on and dark mode follows by itself.

    /// The plain content behind every screen.
    static let content = Color(nsColor: .windowBackgroundColor)
    /// A grouped card: the rows of a list, the header of an app, a tile, the loader.
    static let card = Color(nsColor: .tertiarySystemFill)
    /// A chip or a track on a card.
    static let chip = Color(nsColor: .tertiarySystemFill)
    /// The fill behind a row under the pointer.
    static let rowHover = Color(nsColor: .quaternarySystemFill)
    /// The hairline between rows and around a floating bar.
    static let separator = Color(nsColor: .separatorColor)
    /// A bar that floats over the content at the bottom (the drop zone, the footer with Move
    /// to Trash): white on the white content, and one step lighter than the content in dark
    /// mode so it still stands above it. No system color is white in light mode and raised in
    /// dark mode, hence the pair.
    static let bar = Color.dynamic(light: 0xFFFFFF, dark: 0x2C2C2E)
    /// The soft shadow under a floating bar; darker in dark mode, where a light one vanishes.
    static let barShadow = Color.dynamic(light: 0x000000, dark: 0x000000, lightAlpha: 0.06, darkAlpha: 0.35)

    static let cardRadius: CGFloat = 12
    /// The corner radius of every bar that floats at the bottom (the drop zone and the footers).
    static let barRadius: CGFloat = 14

    static let confetti: [Color] = [
        Color(nsColor: NSColor(hex: 0x0A5FD9)), Color(nsColor: NSColor(hex: 0xC9340A)),
        Color(nsColor: NSColor(hex: 0xE8A100)), Color(nsColor: NSColor(hex: 0x1E6B30)),
        Color(nsColor: NSColor(hex: 0x5F3DC4)),
    ]

    /// The curve every entrance and press uses.
    static let curve = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.55)

    /// Where the cards start, from the leading edge of the content, in line with the title in
    /// the toolbar.
    static let edge: CGFloat = 20
    /// The inset of a row's own content inside its card. The column titles and the text in the
    /// rows line up on `edge + rowInset`.
    static let rowInset: CGFloat = 12
    /// The footer with the actions of a screen stands a little wider than the cards, as in the
    /// design.
    static let footerEdge: CGFloat = 16
}

// MARK: - Formatting

enum Format {
    static func bytes(_ value: Int64) -> String {
        value.formatted(.byteCount(style: .file))
    }

    static func count(_ value: Int) -> String {
        value.formatted(.number)
    }

    static func date(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    private static let daysAgo: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.unitsStyle = .full
        formatter.formattingContext = .standalone
        return formatter
    }()

    /// The day of a time, counted in calendar days from today: `Today`, `Yesterday`, `5 days
    /// ago`, `3 weeks ago`, `8 months ago`, `2 years ago`. A time a little ahead of this Mac's
    /// clock is today.
    static func day(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        let apart = calendar.dateComponents(
            [.year, .month, .day],
            from: calendar.startOfDay(for: date),
            to: calendar.startOfDay(for: now)
        )
        let ago: DateComponents
        if let years = apart.year, years > 0 {
            ago = DateComponents(year: -years)
        } else if let months = apart.month, months > 0 {
            ago = DateComponents(month: -months)
        } else {
            let days = max(apart.day ?? 0, 0)
            ago = days < 7 ? DateComponents(day: -days) : DateComponents(weekOfMonth: -(days / 7))
        }
        return daysAgo.localizedString(from: ago)
    }

    /// A path with the home folder as `~`.
    static func path(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        let trimmedHome = home.hasSuffix("/") ? String(home.dropLast()) : home
        guard path.hasPrefix(trimmedHome + "/") else { return path }
        return "~" + path.dropFirst(trimmedHome.count)
    }

    static func parts(_ count: Int) -> String {
        count == 1 ? L("1 part") : L("\(Format.count(count)) parts")
    }

    static func files(_ count: Int) -> String {
        count == 1 ? L("1 file") : L("\(Format.count(count)) files")
    }
}

extension ItemKind {
    var title: String {
        switch self {
        case .app: L("App")
        case .applicationSupport: L("App data")
        case .caches: L("Cache")
        case .logs: L("Logs")
        case .savedState: L("Window state")
        case .preferences: L("Preferences")
        case .launchAgents: L("Background process")
        case .containers: L("Container")
        case .groupContainers: L("Group container")
        case .httpStorages: L("Web storage")
        case .webKit: L("Web data")
        case .cookies: L("Cookies")
        case .applicationScripts: L("App scripts")
        }
    }
}

extension AppSort {
    var title: String {
        switch self {
        case .size: L("Size")
        case .name: L("Name")
        case .lastUsed: L("Last Used")
        }
    }
}

extension Protection {
    /// Why the app cannot be removed, in a sentence with the app's name.
    func explanation(for name: String) -> String {
        switch self {
        case .notAnApp: L("\(name) is not an app that Winnow can remove.")
        case .systemLocation, .appleProtected: L("\(name) is part of macOS and cannot be removed.")
        case .insideAnotherApp: L("\(name) is a part of another app. Remove that app instead.")
        case .winnowItself: L("Winnow cannot remove itself. Drag it to the Trash in Finder.")
        case .running: L("\(name) is open. Quit it first, then try again.")
        case .servicesStillRunning: L("A program from inside \(name) kept running after Winnow stopped its background services, so nothing was moved.")
        case .servicesRunning: L("\(name) has background services running that use its files. Select \(name) itself too, so Winnow can stop them first.")
        case .unstoppablePrograms(let programs): L("Programs from inside \(name) run that Winnow cannot stop: \(programs.formatted(.list(type: .and))). Quit them first, then try again.")
        case .needsAdministrator: L("\(name) belongs to the system, so only an administrator can move it to the Trash. Winnow left everything as it was.")
        case .userProtected: L("\(name) is in your list of protected apps in Settings.")
        case .lookupFailed: L("Winnow could not check with macOS whether \(name) may be removed. Try again in a moment.")
        }
    }
}

// MARK: - Surfaces and buttons

// Liquid Glass stays on the control layer: the toolbar, whose items the system draws as its
// own glass capsules. Rows, cards and the bars at the bottom are content and use the plain
// surfaces above; the buttons on them are the system's bordered capsules.

extension View {
    /// The main action of a view: a filled capsule in the Winnow blue.
    func primaryActionStyle() -> some View {
        buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(Theme.brandBlue)
    }

    /// Other actions next to it: a grey capsule.
    func secondaryActionStyle() -> some View {
        buttonStyle(.bordered).buttonBorderShape(.capsule)
    }

    /// The one action that moves things to the Trash.
    func destructiveActionStyle() -> some View {
        buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(Theme.destructive)
    }

    /// A grouped card, the way System Settings groups its rows: a light grey fill one step off
    /// the content, rounded, no shadow. What lies in it is clipped to its corners, so a row's
    /// hover fill follows them.
    func groupedCard(cornerRadius: CGFloat = Theme.cardRadius) -> some View {
        background(Theme.card, in: RoundedRectangle(cornerRadius: cornerRadius))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }

    /// A bar that floats over the bottom of the content: white with a hairline and a soft
    /// shadow.
    func floatingBar(cornerRadius: CGFloat) -> some View {
        background(Theme.bar, in: RoundedRectangle(cornerRadius: cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(Theme.separator, lineWidth: 0.5)
            }
            .shadow(color: Theme.barShadow, radius: 7, y: 4)
    }

    /// The hairline under a row in a card, from `leading` (where the row's text starts) to the
    /// trailing edge. The last row of a card has none.
    func rowSeparator(leading: CGFloat, isShown: Bool) -> some View {
        modifier(RowSeparator(leading: leading, isShown: isShown))
    }
}

private struct RowSeparator: ViewModifier {
    var leading: CGFloat
    var isShown: Bool
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if isShown {
                Theme.separator
                    .frame(height: 1 / displayScale)
                    .padding(.leading, leading)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// A row in a card that works as a button: a quiet fill under the pointer across the width of
/// the card, a small give when pressed.
struct RowButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background(isHovered ? Theme.rowHover : .clear)
            .scaleEffect(reduceMotion || !configuration.isPressed ? 1 : 0.985)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isHovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

/// The hover fill for rows in a card that are not buttons themselves (rows with a checkbox).
struct RowHover: ViewModifier {
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(isHovered ? Theme.rowHover : .clear)
            .onHover { isHovered = $0 }
    }
}

/// A small rounded label on a card. With a color it is a status: a dot in that color before
/// the text.
struct Pill: View {
    var text: String
    var color: Color?

    var body: some View {
        HStack(spacing: 6) {
            if let color {
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
            }
            Text(text)
        }
        .font(.system(size: 12, weight: color == nil ? .regular : .medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(Theme.chip, in: Capsule())
        .fixedSize()
    }
}

/// The Refresh button, the same on every screen and the same call as View > Refresh. While a
/// scan of a screen that already shows its content runs, the button shows a spinner in place
/// of its arrow and the list stays as it is.
struct RefreshButton: ToolbarContent {
    var app: AppModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .automatic) {
            Button { app.refresh() } label: {
                Label {
                    Text(app.isRefreshing ? L("Refreshing") : L("Refresh List"))
                } icon: {
                    // The spinner takes the arrow's place, in the arrow's own frame, so the button
                    // keeps its size while a refresh runs.
                    ZStack {
                        Image(systemName: "arrow.clockwise").opacity(app.isRefreshing ? 0 : 1)
                        if app.isRefreshing {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
            }
            .disabled(!app.canRefresh)
            .help(L("Look for apps and leftovers again (⌘R)"))
        }
    }
}

/// Shown while a screen reads what it shows for the first time: a grey card in the middle
/// with a spinner and what is being read. It comes in after a short moment, so a
/// quick read never flashes it; with Reduce Motion it simply appears.
struct LoadingView: View {
    var text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 24)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        .opacity(isShown ? 1 : 0)
        .scaleEffect(isShown || reduceMotion ? 1 : 0.97)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .task {
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { isShown = true }
        }
    }
}

/// A screen with nothing to list (yet): its loader or empty state in the middle. Not in a
/// scroll view: content sized to its own scroll view, under the toolbar, makes the window lay
/// out again and again on macOS 27 until AppKit stops the app.
struct CenteredState<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    /// Content that scrolls under the toolbar, the column titles or a floating bar fades out
    /// softly there, instead of being cut off by a line.
    func softScrollEdges() -> some View {
        scrollEdgeEffectStyle(.soft, for: .all)
    }

    /// The row of column titles above a list's card, on the same edge as the text in its rows.
    func columnTitleBar() -> some View {
        padding(.horizontal, Theme.edge + Theme.rowInset)
            .padding(.top, 4)
            .padding(.bottom, 8)
    }
}

/// The small capitals above a list's columns.
struct ColumnTitle: View {
    var text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .kerning(0.4)
            .foregroundStyle(.secondary)
    }
}

/// An orange block for something the user has to know before going on, with what the user
/// can do about it at its end when there is something.
struct NoticeBlock<Action: View>: View {
    var text: String
    @ViewBuilder var action: Action

    var body: some View {
        HStack(spacing: 12) {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warning)
                .frame(maxWidth: .infinity, alignment: .leading)
            action
        }
        .padding(12)
        .background(Theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: Theme.cardRadius))
    }
}

extension NoticeBlock where Action == EmptyView {
    init(text: String) {
        self.init(text: text) { EmptyView() }
    }
}

/// The icon of a file, as Finder shows it.
struct FileIcon: View {
    var url: URL
    var size: CGFloat

    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path(percentEncoded: false)))
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

enum Reveal {
    /// Selects the files in Finder. Files that are gone are left out; with none left the
    /// folder of the first one opens.
    static func inFinder(_ urls: [URL]) {
        let existing = urls.filter { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
        if !existing.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(existing)
        } else if let first = urls.first {
            NSWorkspace.shared.activateFileViewerSelecting([first.deletingLastPathComponent()])
        }
    }
}
