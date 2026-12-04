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
    /// The exact blue, for the tint of primary glass buttons.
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

    /// The fill behind a row under the pointer.
    static let rowHover = Color.dynamic(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.65, darkAlpha: 0.08)
    /// A quiet fill for pills and secondary surfaces on content.
    static let quietFill = Color.dynamic(light: 0x141828, dark: 0xFFFFFF, lightAlpha: 0.07, darkAlpha: 0.10)

    static let confetti: [Color] = [
        Color(nsColor: NSColor(hex: 0x0A5FD9)), Color(nsColor: NSColor(hex: 0xC9340A)),
        Color(nsColor: NSColor(hex: 0xE8A100)), Color(nsColor: NSColor(hex: 0x1E6B30)),
        Color(nsColor: NSColor(hex: 0x5F3DC4)),
    ]

    /// The curve every entrance and press uses.
    static let curve = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.55)

    /// Where text starts on every screen, from the leading edge of the content: the title in
    /// the toolbar, the column titles and the text in the rows all line up on it.
    static let edge: CGFloat = 20
    /// The inset of a row's own content; the list around the rows takes the rest of `edge`.
    static let rowInset: CGFloat = 12
}

/// The window's background. Light: a soft blue glow top left and a warm one bottom right, as
/// in the design. Dark: an even graphite with only a faint cool glow, so text keeps its
/// contrast and the two glows never mix into a muddy brown.
struct Backdrop: View {
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Color.dynamic(light: 0xEEF0F4, dark: 0x1C1D21)
                RadialGradient(
                    colors: [Color.dynamic(light: 0xC7D9F9, dark: 0x3A5C9E, darkAlpha: 0.16), .clear],
                    center: UnitPoint(x: 0.12, y: 0.18),
                    startRadius: 0,
                    endRadius: max(size.width, size.height) * 0.6
                )
                RadialGradient(
                    colors: [Color.dynamic(light: 0xF7DCCB, dark: 0x1C1D21, darkAlpha: 0), .clear],
                    center: UnitPoint(x: 0.92, y: 0.92),
                    startRadius: 0,
                    endRadius: max(size.width, size.height) * 0.55
                )
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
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
        case .userProtected: L("\(name) is in your list of protected apps in Settings.")
        case .lookupFailed: L("Winnow could not check with macOS whether \(name) may be removed. Try again in a moment.")
        }
    }
}

// MARK: - Glass and buttons

extension View {
    /// Liquid Glass for the control and floating layer (bars, tiles, the drop zone). Never for
    /// content rows.
    func winnowGlass(in shape: some Shape, tint: Color? = nil) -> some View {
        glassEffect(Glass.regular.tint(tint), in: shape)
    }

    /// The main action of a view: prominent glass in the Winnow blue.
    func primaryActionStyle() -> some View {
        buttonStyle(.glassProminent).tint(Theme.brandBlue)
    }

    /// Other actions next to it: plain glass.
    func secondaryActionStyle() -> some View {
        buttonStyle(.glass)
    }

    /// The one action that moves things to the Trash.
    func destructiveActionStyle() -> some View {
        buttonStyle(.glassProminent).tint(Theme.destructive)
    }
}

/// A content row that works as a button: a quiet highlight under the pointer, a small give
/// when pressed. No glass, rows are content.
struct RowButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(RoundedRectangle(cornerRadius: 14))
            .background(isHovered ? Theme.rowHover : .clear, in: RoundedRectangle(cornerRadius: 14))
            .scaleEffect(reduceMotion || !configuration.isPressed ? 1 : 0.985)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isHovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

/// The hover highlight for rows that are not buttons themselves (rows with a checkbox).
struct RowHover: ViewModifier {
    var cornerRadius: CGFloat = 12
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(isHovered ? Theme.rowHover : .clear, in: RoundedRectangle(cornerRadius: cornerRadius))
            .onHover { isHovered = $0 }
    }
}

/// A small rounded label on content.
struct Pill: View {
    var text: String
    var color: Color?

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: color == nil ? .regular : .semibold))
            .foregroundStyle(color ?? Color.primary.opacity(0.8))
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(color.map { $0.opacity(0.13) } ?? Theme.quietFill, in: Capsule())
            .fixedSize()
    }
}

/// The title of a screen, at the leading edge of the toolbar where the design puts it, in
/// line with the toolbar's controls. A help button goes right after it, and a total, when
/// the screen has one, after that: never a line under it. The window keeps the title too,
/// for the Window menu.
struct PageTitle: ToolbarContent {
    var title: String
    var help: String?
    var total: String?

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.system(size: 20, weight: .bold))
                    .kerning(-0.3)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                if let help {
                    HelpTip(text: help)
                }
                if let total {
                    Text(total)
                        .font(.system(size: 20, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.leading, 4)
                }
            }
            .fixedSize()
        }
        .sharedBackgroundVisibility(.hidden)
    }
}

/// The Refresh button, the same on every screen and the same call as View > Refresh. While a
/// scan of a screen that already shows its content runs, a small spinner stands next to it
/// and the list stays as it is.
struct RefreshButton: ToolbarContent {
    var app: AppModel

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if app.isRefreshing {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(L("Refreshing"))
            }
            Button(L("Refresh List"), systemImage: "arrow.clockwise") { app.refresh() }
                .disabled(!app.canRefresh)
                .help(L("Look for apps and leftovers again (⌘R)"))
        }
    }
}

/// Shown while a screen reads what it shows for the first time: a calm glass panel in the
/// middle with a spinner and what is being read. It comes in after a short moment, so a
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
        .padding(.horizontal, 32)
        .padding(.vertical, 24)
        .winnowGlass(in: RoundedRectangle(cornerRadius: 22))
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

/// A screen with nothing to list (yet): its loader or empty state in the middle. It sits in a
/// scroll view like the lists do, so the toolbar looks the same over every state of a screen.
struct CenteredState<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            content.containerRelativeFrame([.horizontal, .vertical])
        }
        .scrollDisabled(true)
        .softScrollEdges()
    }
}

extension View {
    /// Content that scrolls under the toolbar, the column titles or a floating bar fades out
    /// softly there, instead of being cut off by a line.
    func softScrollEdges() -> some View {
        scrollEdgeEffectStyle(.soft, for: .all)
    }

    /// The row of column titles above a list, on the same edge as the title and the rows.
    func columnTitleBar() -> some View {
        padding(.horizontal, Theme.edge)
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

/// An orange block for something the user has to know before going on.
struct NoticeBlock: View {
    var text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(Theme.warning)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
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
