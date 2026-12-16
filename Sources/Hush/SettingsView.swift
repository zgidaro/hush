import SwiftUI

struct SettingsView: View {
    let controller: Controller
    @Bindable var settings: Settings

    var body: some View {
        Form {
            Section("Dictation") {
                Picker(selection: $settings.trigger) {
                    ForEach(TriggerKey.allCases) { Text($0.name).tag($0) }
                } label: {
                    Text("Dictation key")
                    Text("Hold to talk, or double-tap to talk hands-free.")
                }
                .onChange(of: settings.trigger) { controller.triggerChanged() }
                Toggle(isOn: $settings.muteAudio) {
                    Text("Mute other audio while I talk")
                    Text("The sound comes back when you stop.")
                }
                Toggle("Open Hush when I log in", isOn: $settings.launchAtLogin)
            }
            Section("Text") {
                Toggle(isOn: $settings.aiCleanup) {
                    Text("AI cleanup")
                    Text(
                        Cleaner.isAvailable
                            ? "Removes filler and applies your spoken corrections. Adds about a second."
                            : "Needs Apple Intelligence, which isn't available. Ums and uhs are still removed.")
                }
                .disabled(!Cleaner.isAvailable)
                Toggle(isOn: $settings.automaticLayout) {
                    Text("Email layout")
                    Text("Adds line breaks when you start with a greeting or end with your name.")
                }
                CustomWords(settings: settings)
            }
            Section("Privacy") {
                LabeledContent {
                } label: {
                    Text("Everything stays on this Mac")
                    Text("macOS blocks Hush from the internet.")
                }
                DisclosureGroup("What Hush can access") {
                    Label("Microphone, only while you're dictating or taking meeting notes", systemImage: "mic")
                    Label("The Mac's sound, only while you're taking meeting notes", systemImage: "speaker.wave.2")
                    Label("Typing at your cursor", systemImage: "keyboard")
                    Label(
                        "The name of the app in front, to keep line breaks out of terminals", systemImage: "macwindow")
                    Label("No screen, files, contacts or calendar", systemImage: "eye.slash")
                }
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

/// Names and terms, shown as tags with a field to add more.
private struct CustomWords: View {
    let settings: Settings
    @State private var newWord = ""

    private var isEmpty: Bool { newWord.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Custom words")
                Text("Names and terms Hush should spell correctly.").font(.subheadline).foregroundStyle(.secondary)
            }
            HStack {
                TextField("Custom word", text: $newWord, prompt: Text("Add a name or term"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add).disabled(isEmpty)
            }
            if !settings.customWords.isEmpty {
                WrappingRow {
                    ForEach(settings.customWords, id: \.self) { word in
                        WordTag(word: word) { settings.removeCustomWord(word) }
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func add() {
        settings.addCustomWords(newWord)
        newWord = ""
    }
}

private struct WordTag: View {
    let word: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Text(word).lineLimit(1)
            Button("Remove \(word)", systemImage: "xmark", action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .contentShape(.rect)
        }
        .padding(.leading, 10)
        .background(.quaternary, in: .capsule)
    }
}

/// Places its views side by side and starts a new line when one is full.
private struct WrappingRow: Layout {
    private static let spacing = 6.0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(for: subviews, width: proposal.width ?? .infinity)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(for: subviews, width: bounds.width)) {
            let origin = CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY)
            view.place(at: origin, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x = 0.0, y = 0.0, lineHeight = 0.0
        for view in subviews {
            // A very long word is cut off instead of running past the edge.
            let ideal = view.sizeThatFits(.unspecified)
            let size = CGSize(width: min(ideal.width, width), height: ideal.height)
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + Self.spacing
                lineHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + Self.spacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}
