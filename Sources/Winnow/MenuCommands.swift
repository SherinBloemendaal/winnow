import AppKit
import SwiftUI
import WinnowKit

/// The menu bar: every action of the app, in the menu of the thing it works on. An item that
/// cannot work right now is greyed out rather than hidden, and each one runs the same code as
/// its button in the window.
struct MenuCommands: Commands {
    let app: AppModel

    var body: some Commands {
        fileMenu
        undoMenu
        editMenu
        viewMenu
        SidebarCommands()
        helpMenu
    }

    // MARK: - File

    private var fileMenu: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(L("Choose App…")) { app.chooseApp() }
                .keyboardShortcut("o")
            Divider()
            Button(L("Show in Finder")) { app.showInFinder() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!app.canShowInFinder)
            Divider()
            Button(L("Move to Trash")) { app.menuMoveToTrash() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!app.menuCanMoveToTrash)
        }
    }

    // MARK: - Edit

    /// Undo puts the last removal of this session back, Redo moves it to the Trash again.
    /// Both, and Move to Trash, only work while the main window has the keyboard. While the
    /// cursor is in a text field Undo and Redo go to that field, as everywhere on the Mac.
    private var undoMenu: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button(L("Undo Move to Trash")) {
                if !Self.sendToText(Selector(("undo:"))) { app.menuUndo() }
            }
            .keyboardShortcut("z")
            .disabled(!app.menuCanUndo && !Self.isEditingText)
            Button(L("Redo Move to Trash")) {
                if !Self.sendToText(Selector(("redo:"))) { app.menuRedo() }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!app.menuCanRedo && !Self.isEditingText)
        }
    }

    private var editMenu: some Commands {
        CommandGroup(replacing: .pasteboard) {
            Button(L("Cut")) { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }
                .keyboardShortcut("x")
            Button(L("Copy")) { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }
                .keyboardShortcut("c")
            Button(L("Paste")) { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }
                .keyboardShortcut("v")
            Button(L("Select All")) {
                if !Self.sendToText(#selector(NSText.selectAll(_:))) { app.menuSelectAll() }
            }
            .keyboardShortcut("a")
            .disabled(!app.menuCanSelect && !Self.isEditingText)
            Button(L("Deselect All")) { app.menuDeselectAll() }
                .keyboardShortcut("a", modifiers: [.command, .option])
                .disabled(!app.menuCanSelect)
            Divider()
            Button(L("Find…")) { app.find() }
                .keyboardShortcut("f")
        }
    }

    /// Whether the cursor is in a text field (the search field): the Edit items then act on
    /// the text, not on the list.
    private static var isEditingText: Bool {
        NSApp.keyWindow?.firstResponder is NSText
    }

    private static func sendToText(_ action: Selector) -> Bool {
        guard isEditingText else { return false }
        return NSApp.sendAction(action, to: nil, from: nil)
    }

    // MARK: - View

    private var viewMenu: some Commands {
        CommandGroup(before: .sidebar) {
            ForEach(Array(Screen.allCases.enumerated()), id: \.element) { index, screen in
                Toggle(screen.title, isOn: Binding(
                    get: { app.screen == screen && !app.isFocused },
                    set: { _ in app.show(screen) }
                ))
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            }
            Divider()
            Picker(L("Sort By"), selection: Binding(get: { app.sort }, set: { app.sort = $0 })) {
                ForEach(AppSort.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            // The same call as the Refresh button in the toolbar, off while it is.
            Button(L("Refresh List")) { app.refresh() }
                .keyboardShortcut("r")
                .disabled(!app.canRefresh)
            Divider()
        }
    }

    // MARK: - Help

    private var helpMenu: some Commands {
        CommandGroup(replacing: .help) {
            Button(L("Winnow Help")) { open(AppInfo.repository.appending(path: "blob/main/README.md")) }
                .keyboardShortcut("?")
            Divider()
            Button(L("What’s New in Winnow")) { open(AppInfo.repository.appending(path: "releases")) }
            Button(L("Report a Problem…")) { open(AppInfo.repository.appending(path: "issues/new")) }
        }
    }

    private func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }
}
