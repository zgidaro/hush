import AppKit
import SwiftUI

/// Smooths the microphone's loudness so the bars rise quickly and settle gently.
@MainActor
final class LevelMeter {
    private var target: Double = 0
    private var value: Double = 0
    private var last = Date.distantPast

    func hear(_ level: Float) { target = pow(Double(level), 1.3) }
    func reset() {
        target = 0
        value = 0
    }

    func level(at now: Date) -> Double {
        let dt = min(0.1, max(0, now.timeIntervalSince(last)))
        last = now
        value += (target - value) * (1 - exp(-dt / (target > value ? 0.045 : 0.16)))
        return value
    }
}

/// Bars that stay in place and bounce with your voice. At rest they're a row of dots; while Hush is
/// writing, a soft ripple runs through them.
struct VoiceBars: View {
    enum Mode { case listening, writing }
    let mode: Mode
    let meter: LevelMeter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width = 3.0, gap = 3.5, tallest = 18.0
    // The middle bars move most. Each has its own rhythm, so they never march in step.
    static let reach = [0.42, 0.68, 0.9, 1.0, 0.84, 0.62, 0.38]
    static let speed = [9.1, 11.3, 8.2, 10.4, 12.1, 8.8, 10.9]
    static let phase = [0.0, 2.1, 4.4, 1.2, 3.3, 5.5, 0.8]

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10_000)
            let level = mode == .listening ? meter.level(at: timeline.date) : 0
            HStack(spacing: Self.gap) {
                ForEach(Self.reach.indices, id: \.self) { i in
                    Capsule().fill(.white).opacity(opacity(i, t))
                        .frame(width: Self.width, height: height(i, t, level))
                }
            }
            .frame(height: Self.tallest)
        }
    }

    private func height(_ i: Int, _ t: Double, _ level: Double) -> Double {
        switch mode {
        case .listening:
            let bounce = reduceMotion ? 0.8 : 0.62 + 0.38 * sin(t * Self.speed[i] + Self.phase[i])
            return Self.width + (Self.tallest - Self.width) * level * Self.reach[i] * bounce
        case .writing:
            return reduceMotion ? Self.width : Self.width + 3 * max(0, sin(t * 5 - Double(i) * 0.7))
        }
    }

    private func opacity(_ i: Int, _ t: Double) -> Double {
        mode == .listening ? 1 : 0.45 + 0.45 * max(0, sin(t * 5 - Double(i) * 0.7))
    }
}

struct PillView: View {
    let state: Controller.Pill
    let meter: LevelMeter

    var body: some View {
        HStack(spacing: 9) {
            switch state {
            case .hidden: EmptyView()
            case .listening(let handsFree):
                if handsFree {
                    Circle()
                        .fill(Color(red: 1, green: 0.36, blue: 0.33))
                        .frame(width: 6, height: 6)
                        .transition(.scale.combined(with: .opacity))
                }
                VoiceBars(mode: .listening, meter: meter)
            case .working: VoiceBars(mode: .writing, meter: meter)
            case .message(let text):
                Text(text)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white)
                    .fixedSize()
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 15)
        .frame(height: 32)
        // Without an outline, the pill disappears on dark windows.
        .background {
            Capsule(style: .circular).fill(Color(white: 0.4))
            Capsule(style: .circular).fill(Color(white: 0.07)).padding(1)
        }
        .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var label: String {
        switch state {
        case .hidden: ""
        case .listening(let handsFree): handsFree ? "Listening, hands-free" : "Listening"
        case .working: "Writing"
        case .message(let text): text
        }
    }
}

/// The floating pill. It never takes focus, so your cursor stays where it is.
///
/// Each time the pill appears, it gets a new window. macOS can stop showing an older one in a full-screen Space while
/// still counting it as visible. That seems to start when another full-screen Space is added.
@MainActor
final class PillPanel {
    private static let size = NSSize(width: 360, height: 80)
    private let controller: Controller
    private var panel: NSPanel?
    private var hiding: Task<Void, Never>?

    init(controller: Controller) {
        self.controller = controller
        observe()
    }

    private struct Content: View {
        let controller: Controller
        /// Starts hidden, so the pill also pops in when its window is new.
        @State private var pill = Controller.Pill.hidden
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var pop: AnyTransition {
            .scale(scale: 0.7).combined(with: .opacity).combined(with: .offset(y: 10))
        }

        var body: some View {
            ZStack {
                if pill != .hidden {
                    PillView(state: pill, meter: controller.meter)
                        .transition(reduceMotion ? .opacity : pop)
                }
            }
            .frame(width: PillPanel.size.width, height: PillPanel.size.height)
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.28, bounce: 0.22), value: pill)
            .onChange(of: controller.pill, initial: true) { pill = controller.pill }
        }
    }

    private func observe() {
        let isVisible = withObservationTracking {
            controller.pill != .hidden
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.observe() }
        }
        hiding?.cancel()
        guard isVisible else {
            // Let the closing animation finish first.
            hiding = Task {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                panel?.close()
                panel = nil
            }
            return
        }
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: Content(controller: controller))
        if let visible = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: visible.midX - Self.size.width / 2, y: visible.minY))
        }
        return panel
    }
}
