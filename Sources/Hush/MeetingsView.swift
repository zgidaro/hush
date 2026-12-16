import HushCore
import SwiftUI

struct MeetingsView: View {
    @Bindable var navigation: Navigation
    let controller: Controller

    private var meetings: Meetings { controller.meetings }

    var body: some View {
        VStack(spacing: 0) {
            if let problem = meetings.problem {
                HStack(alignment: .firstTextBaseline) {
                    warning(problem)
                    Button("Dismiss", systemImage: "xmark") { meetings.dismissProblem() }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                }
                .padding([.horizontal, .top], 16)
            }
            if meetings.othersAreSilent {
                HStack {
                    warning(
                        "No sound from the others so far. If this is a call, allow Hush under “System Audio Recording Only”."
                    )
                    Button("Open Settings") {
                        NSWorkspace.shared.open(
                            URL(
                                string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
                        )
                    }
                }
                .padding([.horizontal, .top], 16)
            }
            if let id = navigation.meeting, let meeting = meetings[id] {
                MeetingView(meeting: meeting, meetings: meetings) { navigation.meeting = nil }.id(id)
            } else {
                list
            }
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var list: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Meeting notes").font(.headline)
                    Text("Hush transcribes both sides and writes the notes, all on this Mac.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Start", systemImage: "record.circle") {
                    if let id = controller.startMeeting() { navigation.meeting = id }
                }
                .buttonStyle(.borderedProminent)
                .disabled(meetings.isActive)
            }
            .padding(16)
            Divider()
            if meetings.items.isEmpty {
                ContentUnavailableView(
                    "No meetings yet", systemImage: "person.2.wave.2",
                    description: Text("Press Start when your call begins. Let the others know you're taking notes."))
            } else {
                List(meetings.items) { meeting in
                    Button {
                        navigation.meeting = meeting.id
                    } label: {
                        row(meeting)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Delete", role: .destructive) { meetings.remove(meeting.id) }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private func row(_ meeting: Meeting) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(meeting.name).lineLimit(1)
                Text(meeting.details).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let status = meetings.status(of: meeting.id) {
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
    }
}

private struct MeetingView: View {
    enum Page { case notes, jottings, transcript }

    let meeting: Meeting
    let meetings: Meetings
    let close: () -> Void
    @State private var page: Page
    @State private var confirmingDelete = false

    init(meeting: Meeting, meetings: Meetings, close: @escaping () -> Void) {
        self.meeting = meeting
        self.meetings = meetings
        self.close = close
        _page = State(initialValue: meetings.state == .recording(meeting.id) ? .jottings : .notes)
    }

    private var isLive: Bool { meetings.state == .recording(meeting.id) }
    private var isBusy: Bool { meetings.status(of: meeting.id) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("All meetings", systemImage: "chevron.left", action: close).buttonStyle(.borderless)
                Spacer()
                if isLive {
                    Button("Stop", systemImage: "stop.fill") { Task { await meetings.stop() } }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                } else {
                    Button("Copy", systemImage: "doc.on.doc") { Typist.copy(textToCopy) }
                        .disabled(textToCopy.isEmpty)
                    Button("Delete", systemImage: "trash") { confirmingDelete = true }.disabled(isBusy)
                }
            }
            .labelStyle(.titleAndIcon)
            VStack(alignment: .leading, spacing: 4) {
                TextField(
                    "Title",
                    text: Binding {
                        meeting.title
                    } set: {
                        meetings.rename(meeting.id, to: $0)
                    },
                    prompt: Text(meeting.name)
                )
                .textFieldStyle(.plain)
                .font(.title2.bold())
                HStack(spacing: 6) {
                    if isLive { Circle().fill(.red).frame(width: 7, height: 7).accessibilityLabel("Recording") }
                    Text(meeting.details).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Picker("Page", selection: $page) {
                if !isLive { Text("Notes").tag(Page.notes) }
                Text("My notes").tag(Page.jottings)
                Text("Transcript").tag(Page.transcript)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            switch page {
            case .notes: notes
            case .jottings: jottings
            case .transcript: transcript
            }
        }
        .padding(16)
        .onChange(of: isLive) { if !isLive { page = .notes } }
        .confirmationDialog("Delete this meeting?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) {
                meetings.remove(meeting.id)
                close()
            }
        } message: {
            Text("Its notes and transcript are removed from this Mac. This can't be undone.")
        }
    }

    private var textToCopy: String {
        switch page {
        case .notes: meeting.notes.map { "# \(meeting.name)\n\n\($0)" } ?? ""
        case .jottings: meeting.jottings
        case .transcript:
            meeting.conversation.map { turn in
                "[\(turn.start.clock)] " + (meeting.isInPerson ? "" : turn.speaker.name + ": ") + turn.text
            }
            .joined(separator: "\n")
        }
    }

    @ViewBuilder private var notes: some View {
        if meetings.writing?.id == meeting.id {
            let text = MeetingNotes.split(meetings.writing?.text ?? "").body
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(text.isEmpty ? "Reading the transcript…" : "Writing…").foregroundStyle(.secondary)
            }
            NotesText(markdown: text)
        } else if meetings.state == .finishing(meeting.id) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Finishing the transcript…").foregroundStyle(.secondary)
            }
            Spacer()
        } else if let notes = meeting.notes {
            NotesText(markdown: notes)
            HStack {
                Button("Write again", systemImage: "arrow.clockwise") { meetings.writeNotes(meeting.id) }
                    .help("Replaces these notes, using what's in My notes now.")
                Spacer()
                Text("Written by AI. Check what matters in the transcript.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            ContentUnavailableView {
                Label("No notes yet", systemImage: "text.document")
            } actions: {
                Button("Write notes") { meetings.writeNotes(meeting.id) }.disabled(meeting.lines.isEmpty)
            }
        }
    }

    private var jottings: some View {
        TextEditor(
            text: Binding {
                meeting.jottings
            } set: {
                meetings.jot(meeting.id, $0)
            }
        )
        .font(.body)
        .scrollContentBackground(.hidden)
        .padding(8)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
        .overlay(alignment: .topLeading) {
            if meeting.jottings.isEmpty {
                Text("Jot down what matters. Hush fills in the rest from the transcript.")
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private var transcript: some View {
        let turns = meeting.conversation
        if turns.isEmpty {
            ContentUnavailableView(
                isLive ? "Listening…" : "Nothing was heard", systemImage: "waveform",
                description: Text(isLive ? "The first words appear after about 15 seconds." : ""))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(turns.enumerated()), id: \.offset) { _, turn in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                if !meeting.isInPerson {
                                    Text(turn.speaker.name).fontWeight(.semibold)
                                        .foregroundStyle(turn.speaker == .me ? Color.accentColor : .primary)
                                }
                                Text(turn.start.clock).foregroundStyle(.secondary).monospacedDigit()
                            }
                            .font(.caption)
                            Text(turn.text).textSelection(.enabled)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(isLive ? .bottom : .top)
        }
    }
}

/// Shows the Markdown the notes use: headings, bullets and bold.
struct NotesText: View {
    let markdown: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(MeetingNotes.blocks(markdown).enumerated()), id: \.offset) { _, block in
                    switch block {
                    case .heading(let text): Text(inline(text)).font(.headline).padding(.top, 10)
                    case .paragraph(let text): Text(inline(text))
                    case .bullet(let text, let level):
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").foregroundStyle(.secondary)
                            Text(inline(text))
                        }
                        .padding(.leading, Double(level) * 16)
                    }
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

extension Meetings {
    /// What's happening to a meeting right now, if anything.
    func status(of id: UUID) -> String? {
        if state == .recording(id) { return "Recording" }
        if state == .finishing(id) { return "Finishing…" }
        return writing?.id == id ? "Writing notes…" : nil
    }
}

extension Meeting {
    fileprivate var name: String { title.isEmpty ? "Untitled meeting" : title }
    fileprivate var details: String {
        date.formatted(.dateTime.month().day().hour().minute()) + " · " + seconds.clock
    }
}

extension Meeting.Speaker {
    fileprivate var name: String { self == .me ? "Me" : "Them" }
}

extension Double {
    /// 75 is "1:15".
    fileprivate var clock: String {
        let duration = Duration.seconds(rounded(.down))
        return self < 3600
            ? duration.formatted(.time(pattern: .minuteSecond)) : duration.formatted(.time(pattern: .hourMinuteSecond))
    }
}
