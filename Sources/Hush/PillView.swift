import AppKit
import SwiftUI

struct PillView: View {
    let state: Controller.Pill
    let levels: [Float]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            switch state {
            case .hidden: EmptyView()
            case .listening(let handsFree):
                if handsFree { Circle().fill(.red).frame(width: 8, height: 8) }
                HStack(spacing: 3) {
                    ForEach(levels.indices, id: \.self) { i in
                        Capsule().fill(.white).frame(width: 3, height: 4 + 18 * CGFloat(levels[i]))
                    }
                }
                .animation(reduceMotion ? nil : .linear(duration: 0.08), value: levels)
            case .working:
                ProgressView().controlSize(.small).tint(.white)
            case .message(let text):
                Text(text).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 36)
        .background(.black.opacity(0.88), in: .capsule)
        .overlay(Capsule().strokeBorder(.white.opacity(0.18)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var label: String {
        switch state {
        case .hidden: ""
        case .listening: "Listening"
        case .working: "Writing"
        case .message(let text): text
        }
    }
}

/// The floating pill. It never takes focus, so your cursor stays where it is.
@MainActor
final class PillPanel {
    private let controller: Controller
    private let panel: NSPanel

    init(controller: Controller) {
        self.controller = controller
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 44), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: Content(controller: controller))
        observe()
    }

    private struct Content: View {
        let controller: Controller
        var body: some View {
            ZStack { if controller.pill != .hidden { PillView(state: controller.pill, levels: controller.levels) } }
                .frame(width: 360, height: 44)
        }
    }

    private func observe() {
        let visible = withObservationTracking { controller.pill != .hidden } onChange: { [weak self] in
            DispatchQueue.main.async { self?.observe() }
        }
        guard visible else { panel.orderOut(nil); return }
        if !panel.isVisible, let screen = NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - 180, y: screen.visibleFrame.minY + 20))
        }
        panel.orderFrontRegardless()
    }
}
