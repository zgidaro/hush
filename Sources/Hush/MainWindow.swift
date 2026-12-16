import AppKit
import AVFoundation
import HushCore
import SwiftUI

enum MainTab: Hashable { case history, settings, setup }

@MainActor @Observable
final class Navigation { var tab = MainTab.history }

struct MainView: View {
    @Bindable var navigation: Navigation
    let controller: Controller

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $navigation.tab) {
                Text("History").tag(MainTab.history)
                Text("Settings").tag(MainTab.settings)
                Text("Setup").tag(MainTab.setup)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.vertical, 12)
            Divider()
            switch navigation.tab {
            case .history: HistoryView(controller: controller)
            case .settings: SettingsView(controller: controller, settings: controller.settings)
            case .setup: SetupView(controller: controller)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 520, minHeight: 460)
        // Permissions are granted in System Settings, so keep checking while this window is open.
        .task {
            while !Task.isCancelled {
                controller.refreshPermissions()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

// MARK: Setup

struct SetupView: View {
    let controller: Controller
    @State private var practice = ""

    private var key: String { controller.settings.trigger.short }

    var body: some View {
        Form {
            Section {
                step(
                    "Microphone", "So Hush can hear you while you hold \(key). Audio is never saved.",
                    done: controller.micStatus == .authorized
                ) {
                    Button(controller.micStatus == .notDetermined ? "Allow" : "Open Settings") {
                        if controller.micStatus == .notDetermined {
                            Task {
                                _ = await AVCaptureDevice.requestAccess(for: .audio)
                                controller.refreshPermissions()
                            }
                        } else {
                            openSettings("com.apple.preference.security?Privacy_Microphone")
                        }
                    }
                }
                step(
                    "Accessibility", "So Hush can type at your cursor. Without it, text is copied and you press ⌘V.",
                    done: controller.canType
                ) {
                    Button("Allow") {
                        if !CGRequestPostEventAccess() {
                            openSettings("com.apple.preference.security?Privacy_Accessibility")
                        }
                    }
                }
                step(
                    "\(key) key",
                    controller.triggerWasSeen
                        ? "Hush can see when \(key) is held."
                        : "Press \(key) now to check that it works. If your keyboard doesn't have it, pick another key in Settings.",
                    done: controller.triggerWasSeen
                ) { EmptyView() }
            } footer: {
                if controller.settings.trigger == .fn {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("If Fn opens emoji or Apple's dictation, set “Press 🌐 key to” to “Do Nothing”.")
                        Button("Open Keyboard Settings") { openSettings("com.apple.Keyboard-Settings.extension") }
                            .buttonStyle(.link)
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
            }
            Section("Try it") {
                Text(
                    "Click in the box, hold \(key), say something, then let go. Or double-tap \(key) to talk hands-free, and press it once to stop. Esc cancels."
                )
                .foregroundStyle(.secondary)
                TextField("Your words appear here", text: $practice, axis: .vertical).lineLimit(3...6).labelsHidden()
            }
        }
        .formStyle(.grouped)
    }

    private func step(
        _ title: String, _ detail: String, done: Bool, @ViewBuilder action: () -> some View
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Color.green : Color.secondary).font(.title2)
                .accessibilityLabel(done ? "Done" : "Not done")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !done { action() }
        }
        .padding(.vertical, 4)
    }

    private func openSettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:" + pane)!)
    }
}

// MARK: Settings

struct SettingsView: View {
    let controller: Controller
    @Bindable var settings: Settings

    var body: some View {
        Form {
            Section {
                Picker("Dictation key", selection: $settings.trigger) {
                    ForEach(TriggerKey.allCases) { Text($0.name).tag($0) }
                }
                .onChange(of: settings.trigger) { controller.triggerChanged() }
                Toggle(isOn: $settings.muteAudio) {
                    Text("Mute other audio while I talk")
                    Text(
                        "So music, videos and calls don't end up in your dictation. The sound comes back when you stop."
                    )
                }
                Toggle("Open Hush when I log in", isOn: $settings.launchAtLogin)
            }
            Section {
                Toggle(isOn: $settings.aiCleanup) {
                    Text("AI cleanup")
                    Text(
                        Cleaner.isAvailable
                            ? "Fixes punctuation and spoken corrections, and removes filler like “um”, “like” and “I don't know” when it means nothing. Uses Apple's model on this Mac and adds about a second."
                            : "Needs Apple Intelligence, which is off or unavailable on this Mac. Ums and uhs are still removed."
                    )
                }
                .disabled(!Cleaner.isAvailable)
                Toggle(isOn: $settings.automaticLayout) {
                    Text("Email layout")
                    Text(
                        "When you start with a greeting or end with your name, it adds line breaks, paragraphs and numbered lists. Anything else stays one paragraph."
                    )
                }
            }
            Section {
                TextEditor(text: $settings.customWords).font(.body).frame(height: 70).accessibilityLabel("Custom words")
            } header: {
                Text("Custom words")
            } footer: {
                Text("Names and terms Hush should spell correctly, separated by commas.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("What Hush can access") {
                Label("Microphone, only while you're dictating", systemImage: "mic")
                Label("Typing at your cursor", systemImage: "keyboard")
                Label("No internet: macOS blocks it for this app", systemImage: "network.slash")
                Label("The name of the app in front, to keep line breaks out of terminals", systemImage: "macwindow")
                Label("No screen, files, contacts or calendar", systemImage: "eye.slash")
            }
            Section {
                DisclosureGroup("Open-source licenses") {
                    Text(Self.licenses).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
    }

    private static let licenses: String = {
        guard let file = Bundle.main.url(forResource: "Licenses", withExtension: "txt") else { return "" }
        return (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    }()
}

// MARK: History

struct HistoryView: View {
    let controller: Controller
    @State private var search = ""
    @State private var confirmingClear = false

    private var results: [Dictation] {
        let items = controller.history.items
        if search.isEmpty { return items }
        return items.filter {
            $0.text.localizedStandardContains(search) || $0.original.localizedStandardContains(search)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search", text: $search).textFieldStyle(.roundedBorder)
                Button("Clear All…", role: .destructive) { confirmingClear = true }
                    .disabled(controller.history.items.isEmpty)
            }
            .padding(12)
            if let error = controller.history.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
            if results.isEmpty {
                let hint = "Hold \(controller.settings.trigger.short) and start talking."
                ContentUnavailableView(
                    search.isEmpty ? "No dictations yet" : "No matches", systemImage: "waveform",
                    description: Text(search.isEmpty ? hint : "Try a different word."))
            } else {
                List(results) { HistoryRow(item: $0) { controller.history.remove($0) } }.listStyle(.inset)
            }
        }
        .confirmationDialog("Delete all \(controller.history.items.count) dictations?", isPresented: $confirmingClear) {
            Button("Delete All", role: .destructive) { controller.history.clear() }
        } message: {
            Text("This can't be undone.")
        }
    }
}

struct HistoryRow: View {
    let item: Dictation
    let delete: (UUID) -> Void
    @State private var showingOriginal = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.date, format: .dateTime.month().day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Copy", systemImage: "doc.on.doc") { Typist.copy(item.text) }
                Button("Delete", systemImage: "trash") { delete(item.id) }
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            Text(item.text).textSelection(.enabled)
            if item.original != item.text {
                Button(
                    showingOriginal ? "Hide what you said" : "Show what you said",
                    systemImage: showingOriginal ? "chevron.down" : "chevron.right"
                ) { showingOriginal.toggle() }
                .buttonStyle(.borderless).font(.callout)
                if showingOriginal {
                    HStack(alignment: .top) {
                        Text(item.original).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        Spacer()
                        Button("Copy original", systemImage: "doc.on.doc") { Typist.copy(item.original) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }
}
