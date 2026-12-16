#if DEBUG
import AppKit
import HushCore
import SwiftUI

/// Debug builds only: `swift run Hush --render <folder>` saves pictures of every screen with sample data.
@MainActor
enum Preview {
    static func render(to folder: String) async -> Never {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        let controller = Controller()
        controller.history.preview([
            Dictation(
                date: .now, text: "Let's move the launch to Wednesday, and ask Sam for the final numbers.",
                original:
                    "Um, let's move the launch to Tuesday, no wait, Wednesday, and ask Sam for the final numbers.",
                seconds: 6),
            Dictation(
                date: .now.addingTimeInterval(-3600), text: "Sounds good, see you then.",
                original: "Sounds good, see you then.", seconds: 2),
        ])
        controller.settings.addCustomWords("Priya, Kubernetes, PostgreSQL, Nguyen, Figma")
        for (name, tab) in [("history", MainTab.history), ("settings", .settings), ("setup", .setup)] {
            let navigation = Navigation()
            navigation.tab = tab
            await save(
                MainView(navigation: navigation, controller: controller),
                NSSize(width: 560, height: tab == .settings ? 800 : 560), "\(folder)/\(name).png")
        }
        // Each column is one state, caught at several moments while someone talks.
        let states: [Controller.Pill] = [
            .listening(handsFree: false), .listening(handsFree: true), .working,
            .message("Copied. Press ⌘V to paste"),
        ]
        let meter = LevelMeter()
        for (frame, level) in [Float(0), 0.35, 0.9, 1, 0.6].enumerated() {
            meter.hear(level)
            for _ in 0..<10 {
                _ = meter.level(at: .now)
                try? await Task.sleep(for: .milliseconds(30))
            }
            let row = HStack(spacing: 24) {
                ForEach(states.indices, id: \.self) { PillView(state: states[$0], meter: meter) }
            }
            await save(
                row.frame(width: 620, height: 80).background(Color(white: 0.86)), NSSize(width: 620, height: 80),
                "\(folder)/pill\(frame).png")
        }
        exit(0)
    }

    private static func save(_ view: some View, _ size: NSSize, _ path: String) async {
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: size), styleMask: [.titled],
            backing: .buffered, defer: false)
        let host = NSHostingView(rootView: view)
        window.contentView = host
        window.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(1))
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: path))
        window.orderOut(nil)
    }
}
#endif
