import AppKit
import SwiftUI

if CommandLine.arguments.contains("--check") { await SelfCheck.run() }
#if DEBUG
if let i = CommandLine.arguments.firstIndex(of: "--render") {
    await Preview.render(to: CommandLine.arguments[i + 1])
}
#endif

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let controller = Controller()
    private let navigation = Navigation()
    private var pill: PillPanel?
    private var window: NSWindow?
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.mainMenu = Self.mainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Hush")
        statusItem.menu = NSMenu()
        statusItem.menu?.delegate = self
        pill = PillPanel(controller: controller)
        controller.needsSetup = { [weak self] in self?.open(.setup) }
        controller.launch()
        if controller.micStatus != .authorized || !controller.canType { open(.setup) }
    }

    func applicationWillTerminate(_: Notification) { OtherAudio.unmute() }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows: Bool) -> Bool {
        open(.history)
        return false
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, key: String = "", enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: key)
            item.target = self
            // macOS adds a gear to "Settings…" by itself. No other item here has an icon.
            if #available(macOS 27, *) { item.preferredImageVisibility = .hidden }
            menu.addItem(item)
        }
        add(controller.isRecording ? "Stop Dictation" : "Start Dictation", #selector(toggle))
        add("Copy Last Dictation", #selector(copyLast), enabled: controller.lastText != nil)
        menu.addItem(.separator())
        add("History…", #selector(openHistory))
        add("Settings…", #selector(openSettings), key: ",")
        add("Setup…", #selector(openSetup))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Hush", action: #selector(NSApplication.terminate), keyEquivalent: "q"))
    }

    @objc private func toggle() { controller.toggleFromMenu() }
    @objc private func copyLast() { if let text = controller.lastText { Typist.copy(text) } }
    @objc private func openHistory() { open(.history) }
    @objc private func openSettings() { open(.settings) }
    @objc private func openSetup() { open(.setup) }

    private func open(_ tab: MainTab) {
        navigation.tab = tab
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 720),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Hush"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: MainView(navigation: navigation, controller: controller))
            w.center()
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// Menu bar apps get no Edit menu by default, and without one ⌘C and ⌘V don't work in their windows.
    private static func mainMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: "Quit Hush", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        for menu in [app, edit, windowMenu] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        return main
    }
}

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
