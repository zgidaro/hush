import CryptoKit
import Foundation
import Testing
@testable import HushCore

@Suite struct GestureTests {
    /// Plays (seconds, trigger down, other keys pressed so far) through the gesture at the app's polling rate.
    func play(_ steps: [(Double, Bool, UInt32)], until end: Double) -> [TriggerGesture.Command] {
        var g = TriggerGesture(), out: [TriggerGesture.Command] = []
        for tick in 0...Int(end / 0.025) {
            let t = Double(tick) * 0.025
            let s = steps.last { $0.0 <= t + 1e-9 } ?? (0, false, 0)
            if let c = g.update(isDown: s.1, keyCount: s.2, now: t) { out.append(c) }
        }
        return out
    }

    @Test func holdToTalk() {
        #expect(play([(0.1, true, 0), (3, false, 0)], until: 4) == [.start(handsFree: false), .finish])
    }
    @Test func singleTapDoesNothing() { #expect(play([(0.1, true, 0), (0.2, false, 0)], until: 2) == []) }
    @Test func slowTapIsDiscarded() {
        #expect(play([(0.1, true, 0), (0.35, false, 0)], until: 2) == [.start(handsFree: false), .cancel])
    }
    @Test func doubleTapThenTapToStop() {
        #expect(
            play(
                [(0.1, true, 0), (0.2, false, 0), (0.35, true, 0), (0.45, false, 0), (9, true, 0), (9.1, false, 0)],
                until: 10)
                == [.start(handsFree: true), .finish])
    }
    @Test func typingDuringHandsFreeIsFine() {
        #expect(
            play(
                [(0.1, true, 0), (0.2, false, 0), (0.35, true, 0), (0.45, false, 0), (1, false, 5), (2, true, 5)],
                until: 3)
                == [.start(handsFree: true), .finish])
    }
    @Test func quickShortcutNeverStarts() {
        #expect(play([(0.1, true, 0), (0.2, true, 1), (2, false, 1)], until: 3) == [])
    }
    @Test func slowShortcutCancels() {
        #expect(
            play([(0.1, true, 0), (0.6, true, 1), (2, false, 1)], until: 3) == [.start(handsFree: false), .cancel])
    }
    @Test func lateKeypressKeepsDictation() {
        #expect(play([(0.1, true, 0), (5, true, 1), (6, false, 1)], until: 7) == [.start(handsFree: false), .finish])
    }
    @Test func resetIgnoresHeldKey() {
        var g = TriggerGesture()
        _ = g.update(isDown: true, keyCount: 0, now: 0)
        _ = g.update(isDown: true, keyCount: 0, now: 1)
        g.reset()
        #expect(g.update(isDown: true, keyCount: 0, now: 2) == nil)
        #expect(g.update(isDown: false, keyCount: 0, now: 3) == nil)
    }
}

@Suite struct CleanupTests {
    @Test(arguments: [
        ("Um, so I think we should, uh, move the launch.", "So I think we should move the launch."),
        ("Hey. Um. Also tell Priya.", "Hey. Also tell Priya."),
        ("It's done, um.", "It's done."),
        ("The umbrella is in the era section, uh-huh.", "The umbrella is in the era section, uh-huh."),
        ("Version 2.5 is out. um it works", "Version 2.5 is out. It works"),
    ])
    func fillers(_ input: String, _ expected: String) { #expect(TextCleanup.removeFillers(input) == expected) }

    @Test(arguments: [
        ("There's no like extra things.", "There's no extra things."),
        ("Like this should be like really small.", "This should be really small."),
        (
            "It was like three in the morning and I was like so tired.",
            "It was three in the morning and I was so tired."
        ),
        ("It was, like, really hard.", "It was really hard."),
        ("I, like, really like the pill.", "I really like the pill."),
        ("We need like a better way to like move it.", "We need a better way to move it."),
        ("And then like we can like ship it on Friday.", "And then we can ship it on Friday."),
        ("The app is like too big.", "The app is too big."),
        (
            "Make it like a bit smaller, like the one on the website.",
            "Make it a bit smaller, like the one on the website."
        ),
        ("Something like Figma or like Sketch.", "Something like Figma or Sketch."),
        ("Oh, like this one is broken, but like the app is fine.", "Oh, this one is broken, but the app is fine."),
        ("I have like two meetings and wait for like an hour.", "I have two meetings and wait for an hour."),
        ("It like crashed, so like what now?", "It crashed, so what now?"),
        ("I find like for emails it doesn't work.", "I find for emails it doesn't work."),
        ("Like, I don't know. You know, it's fine.", "I don't know. It's fine."),
        ("The price was, you know, kind of high.", "The price was kind of high."),
        ("More modern, you know.", "More modern."),
    ])
    func like(_ input: String, _ expected: String) { #expect(TextCleanup.removeFillers(input) == expected) }

    @Test(arguments: [
        "Like granola, we should have an option to mute.", "Like I said, we ship on Friday.",
        "Like the old one did, it opens on its own.", "Do it again, like we did on Friday.",
        "I like this, and it looks like that.", "I'd like a little more space.", "Do you like the new design?",
        "Would you like me to send it?", "If you like, we can go over it tomorrow.", "Pick any color you like.",
        "People like the app.", "Kids like really sweet things.", "I don't like a lot of these.",
        "She was like a mother to me.", "He's like the best designer.", "It's like new.", "It's more like five.",
        "I was like, what are you doing?", "What's it like to work there?", "It's not like we need it today.",
        "Tools like Figma, like Notion.", "Make it look like the other one.", "I feel like a fraud.",
        "Add a like button to the page.", "You should like the page.", "It's catching the word \"like\".",
        "You know the answer.", "Do you know the way?", "I think you know what I mean.", "As you know, we ship today.",
    ])
    func likeWithMeaning(_ text: String) { #expect(TextCleanup.removeFillers(text) == text) }

    @Test(arguments: [
        ("So the the thing is I think I think it works.", "So the thing is I think it works."),
        ("Can you make the, can you make the header smaller?", "Can you make the header smaller?"),
        (
            "I feel like the settings page, it needs, I think the settings page needs to be simpler.",
            "I feel like the settings page needs to be simpler."
        ),
        // Said twice on purpose.
        ("No no, it's very very slow.", "No no, it's very very slow."),
        ("I hate it, I hate it.", "I hate it, I hate it."),
        ("I like the red one, I like the blue one.", "I like the red one, I like the blue one."),
        ("If it fits you, you should keep it.", "If it fits you, you should keep it."),
        ("I said that that was fine.", "I said that that was fine."),
        ("Call five five five one two one two.", "Call five five five one two one two."),
        (
            "That to get rid of the mayor they needed votes, that to get rid of the votes they needed him.",
            "That to get rid of the mayor they needed votes, that to get rid of the votes they needed him."
        ),
    ])
    func repeats(_ input: String, _ expected: String) { #expect(TextCleanup.removeFillers(input) == expected) }

    @Test(arguments: [
        ("I don't think so. I don't know. I feel like it's fine.", "I don't think so. I feel like it's fine."),
        (
            "For when people are coding, I don't know, I don't really think they want it.",
            "For when people are coding, I don't really think they want it."
        ),
        ("It could be blue or, I don't know, green.", "It could be blue or green."),
        ("I don't know, maybe Tuesday.", "Maybe Tuesday."),
        (
            "Fine by me. I feel like it should be I don't know, I think it should open.",
            "Fine by me. I think it should open."
        ),
        (
            "The site is live, and we should use the, I don't know, let's use the blue one.",
            "The site is live, and let's use the blue one."
        ),
        ("I think we should, I don't know, I guess we can wait.", "I guess we can wait."),
        ("It's odd but I don't know, I guess it's fine.", "It's odd but I guess it's fine."),
        ("It could be blue or, I don't know, maybe green.", "It could be blue or maybe green."),
        ("I don't know I think it should be I don't know, I think it should open.", "I think it should open."),
        // These mean something.
        ("I don't know if there's a better model.", "I don't know if there's a better model."),
        ("Is it down? I don't know. I think so.", "Is it down? I don't know. I think so."),
        ("I don't know. Ask Sam.", "I don't know. Ask Sam."),
        ("If I don't know, I'll ask.", "If I don't know, I'll ask."),
        ("He asked me and I said I don't know.", "He asked me and I said I don't know."),
    ])
    func hedges(_ input: String, _ expected: String) { #expect(TextCleanup.removeFillers(input) == expected) }

    // The AI may only touch the correction. Everything else it dropped comes back.
    @Test(arguments: [
        (
            "Meet at five, no wait, six, and please bring the signed contract with you.",
            "Meet at six, and bring the contract.", "Meet at six, and please bring the signed contract with you."
        ),
        (
            "Send it on Tuesday. No wait, Wednesday, and ask them.", "Send it on Wednesday, and ask them.",
            "Send it on Wednesday, and ask them."
        ),
        ("Send it to Sam. Actually no, send it to Priya.", "Send it to Priya.", "Send it to Priya."),
        (
            "The meeting is at ten. Scratch that, it's at eleven. Bring it.", "The meeting is at eleven. Bring it.",
            "The meeting is at eleven. Bring it."
        ),
        ("I want the red one or rather the blue one.", "I want the blue one.", "I want the blue one."),
        ("It's done, no wait, almost done.", "It's almost done.", "It's almost done."),
        ("Ship it today, not tomorrow.", "Ship it today.", "Ship it today, not tomorrow."),
        ("I don't think so.", "I think so.", "I don't think so."),
        ("Do not ship it on Friday.", "Do ship it on Friday.", "Do not ship it on Friday."),
        (
            "Please send the report to Sam and the invoice to Dana.", "Please send the report to Sam.",
            "Please send the report to Sam and the invoice to Dana."
        ),
    ])
    func corrections(_ original: String, _ ai: String, _ expected: String) {
        #expect(TextCleanup.vetted(original: original, ai: ai) == expected)
    }

    @Test func normalizes() {
        #expect(TextCleanup.normalize(" Hello\nthere. [BLANK_AUDIO] (music playing)\u{7}") == "Hello there.")
        #expect(TextCleanup.normalize("Call me (after five).") == "Call me (after five).")
    }

    @Test func rejectsReversedMeaningAndAnswers() {
        // Real output from Apple's on-device model.
        #expect(
            TextCleanup.vetted(
                original: "Tell Priya the migration is done, no wait, almost done, and I'll send the invoice.",
                ai: "Tell Priya the migration is done. I'll send the invoice.") == nil)
        #expect(
            TextCleanup.vetted(original: "What is the capital of France?", ai: "The capital of France is Paris.") == nil
        )
    }

    @Test func asksTheAIOnlyAboutCorrections() {
        for text in ["At five, no wait, six.", "Blue, I mean, green.", "It's red. Scratch that, it's blue."] {
            #expect(TextCleanup.hasCorrection(text))
        }
        for text in ["It's like really slow.", "I know what I mean.", "Make that button bigger.", "No wait."] {
            #expect(!TextCleanup.hasCorrection(text))
        }
    }
}

@Suite struct HistoryTests {
    let url = FileManager.default.temporaryDirectory.appending(path: "hush-\(UUID())/history.log")
    let key = SymmetricKey(size: .bits256)
    func item(_ s: String) -> Dictation { Dictation(date: .now, text: s, original: "um " + s, seconds: 2) }

    @Test func survivesRestartAndIsEncrypted() throws {
        let h = try HistoryFile(url: url, key: key)
        try h.add(item("secret plan")); try h.add(item("second"))
        #expect(try HistoryFile(url: url, key: key).items == h.items)
        let raw = try String(contentsOf: url, encoding: .utf8)
        #expect(!raw.contains("secret")); #expect(!raw.contains(Data("secret".utf8).base64EncodedString().prefix(6)))
    }
    @Test func removesAndClears() throws {
        let h = try HistoryFile(url: url, key: key)
        try h.add(item("one")); try h.add(item("two"))
        try h.remove(h.items[0].id)
        #expect(try HistoryFile(url: url, key: key).items.map(\.text) == ["two"])
        try h.clear()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
    @Test func wrongKeyKeepsOldFile() throws {
        try HistoryFile(url: url, key: key).add(item("one"))
        #expect(try HistoryFile(url: url, key: SymmetricKey(size: .bits256)).items.isEmpty)
        let files = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        #expect(files.contains { $0.contains("unreadable") })
    }
}

@Suite struct VocabularyTests {
    let words = ["Airdate", "Vercel", "Postgres", "totalMOS"]
    @Test(arguments: [
        ("Push the air date build to Versal.", "Push the Airdate build to Vercel."),
        ("The postgers migration, and Versal's bill.", "The Postgres migration, and Vercel's bill."),
        ("Total MOS is up, total-mos too.", "totalMOS is up, totalMOS too."),
        ("It was on air. Date it Friday.", "It was on air. Date it Friday."),
        ("The parcel and the vessel.", "The parcel and the vessel."),
    ])
    func fixesSpelling(_ input: String, _ expected: String) {
        let real: Set = ["parcel", "vessel", "air", "date"]
        #expect(Vocabulary.apply(words, to: input) { real.contains($0) } == expected)
    }
    @Test func leavesRealWordsAlone() {
        #expect(Vocabulary.apply(["Marcel"], to: "The parcel", isRealWord: { _ in true }) == "The parcel")
    }
    @Test func noWordsNoChange() {
        #expect(Vocabulary.apply([], to: "Hello there.", isRealWord: { _ in false }) == "Hello there.")
    }
}

@Suite struct SplitterTests {
    @Test func cutsInsidePausesAndKeepsEverySample() {
        // 60 seconds of tone with a half-second pause every 8 seconds.
        let audio = (0..<960_000).map { i -> Float in i % 128_000 < 8_000 ? 0 : sin(Float(i) * 0.1) }
        let parts = AudioSplitter.split(audio)
        #expect(parts.count >= 3)
        #expect(parts.allSatisfy { $0.count <= 400_000 })
        #expect(parts.flatMap { $0 } == audio)
        for p in parts.dropFirst() { #expect(audio[p.startIndex] == 0) }
    }
    @Test func shortAudioStaysWhole() {
        #expect(AudioSplitter.split([Float](repeating: 0.1, count: 16_000 * 25)).count == 1)
    }
}

@Suite struct LayoutTests {
    func lay(_ text: String) -> String { let l = Layout(text); return l.joined(l.blocks.map(\.text)) }

    @Test(arguments: [
        (
            "Hi Sarah. Thanks for the contract. Can we talk on Thursday? Thanks, Zander.",
            "Hi Sarah,\n\nThanks for the contract. Can we talk on Thursday?\n\nThanks,\nZander"
        ),
        (
            "Hi Sarah. Thanks for the contract. Thanks Zander.",
            "Hi Sarah,\n\nThanks for the contract.\n\nThanks,\nZander"
        ),
        (
            "Hey Mike, quick update on the site. Best regards, Zander.",
            "Hey Mike,\n\nQuick update on the site.\n\nBest regards,\nZander"
        ),
        ("Um, hi Sarah and Tom can you send the file?", "Hi Sarah and Tom,\n\nCan you send the file?"),
        ("Hi Sarah I'm running late.", "Hi Sarah,\n\nI'm running late."),
        (
            "Dear Dr. Smith, the results are in. Sincerely, Anna Lee.",
            "Dear Dr. Smith,\n\nThe results are in.\n\nSincerely,\nAnna Lee"
        ),
        (
            "Good morning everyone. The office is closed. Thank you.",
            "Good morning everyone,\n\nThe office is closed.\n\nThank you."
        ),
        ("Hi Sarah, got it. Thanks, Sarah.", "Hi Sarah,\n\nGot it. Thanks, Sarah."),
        ("Hi, Sarah, are you free?", "Hi Sarah,\n\nAre you free?"),
        // Not greetings or sign-offs.
        ("Hello world is a program.", "Hello world is a program."),
        ("I told her thanks but no. We all send our best.", "I told her thanks but no. We all send our best."),
        ("This one is the best.", "This one is the best."),
        ("Please give them my regards.", "Please give them my regards."),
        ("Tell him thanks for the help.", "Tell him thanks for the help."),
        ("Hey.", "Hey."),
    ])
    func emails(_ input: String, _ expected: String) { #expect(lay(input) == expected) }

    func splits(_ layout: Layout) -> Bool { layout.blocks.contains { $0.wantsParagraphs } }
    @Test func whatYouSayDecidesTheLayout() {
        #expect(lay("Hey Sam can you send me the file?") == "Hey Sam,\n\nCan you send me the file?")
        #expect(lay("Hey, can you fix the login page?") == "Hey, can you fix the login page?")
        #expect(lay("Can you send it by Friday? Thanks, Zander.") == "Can you send it by Friday?\n\nThanks,\nZander")
        #expect(lay("Can you send it by Friday? Thanks!") == "Can you send it by Friday? Thanks!")
        // No greeting: one paragraph, however long it is.
        let long = Array(repeating: "The page is slow. Also, the button is off.", count: 12).joined(separator: " ")
        let blocks = Layout(long).blocks
        #expect(blocks.count == 1 && blocks[0].text == long && !blocks[0].wantsParagraphs)
        #expect(splits(Layout("Hi Sam. " + long)))
        #expect(!splits(Layout("Hi Sam. " + long, automatic: false)))
    }
    @Test func noLineBreaksWhereTheyRunCommands() {
        for app in ["Terminal", "Herdr", "iTerm2", "Microsoft Excel"] {
            #expect(!Layout.lineBreaksAreSafe(inAppNamed: app))
        }
        for app in ["T3 Code (Beta)", "Mail", "Safari", "Slack", nil] {
            #expect(Layout.lineBreaksAreSafe(inAppNamed: app))
        }
    }

    @Test(arguments: [
        (
            "The office is closed. New line. Please finish early. New paragraph. See you.",
            "The office is closed.\nPlease finish early.\n\nSee you."
        ),
        ("Buy milk, new line, buy eggs.", "Buy milk,\nBuy eggs."),
        ("Milk. New line eggs.", "Milk. New line eggs."),
        ("Milk. New line Eggs.", "Milk.\nEggs."),
        ("That's it. New paragraph.", "That's it.\n\n"),
        ("New paragraph. That's it.", "\n\nThat's it."),
        ("New line.", "\n"),
        ("We should launch a new line of products.", "We should launch a new line of products."),
        ("Let's add a new paragraph.", "Let's add a new paragraph."),
        ("It's simple. New line items go at the top.", "It's simple. New line items go at the top."),
        ("It printed a new line. Then it stopped.", "It printed a new line. Then it stopped."),
    ])
    func spokenBreaks(_ input: String, _ expected: String) { #expect(lay(input) == expected) }

    @Test func spokenBreaksInEmails() {
        #expect(
            lay("Hi Sarah. New paragraph. The office is closed. New line. Finish early. New paragraph. Thanks, Zander.")
                == "Hi Sarah,\n\nThe office is closed.\nFinish early.\n\nThanks,\nZander")
        #expect(
            lay("Hi Sarah. Got it. New paragraph. Thanks. New line. Zander.")
                == "Hi Sarah,\n\nGot it.\n\nThanks,\nZander")
    }

    @Test(arguments: [
        (
            "Hi Sam, I need three things from the store: first milk, second eggs, and third, some bread. Can you get those?",
            "Hi Sam,\n\nI need three things from the store:\n1. Milk\n2. Eggs\n3. Some bread\n\nCan you get those?"
        ),
        (
            "Hi Sam. Number one, call the bank. Number two, email Sam. Number three, book flights.",
            "Hi Sam,\n\n1. Call the bank\n2. Email Sam\n3. Book flights"
        ),
        (
            "Hi Sam. Number one, rent. Number two, food. Number three, gas. Number four, tax. Number five, fun.",
            "Hi Sam,\n\n1. Rent\n2. Food\n3. Gas\n4. Tax\n5. Fun"
        ),
        (
            "The first is the price. The second is the date. The third is the name.",
            "The first is the price. The second is the date. The third is the name."
        ),
        ("First, call the bank. Second, email Sam.", "First, call the bank. Second, email Sam."),
        (
            "We came first, they came second, and you came third.",
            "We came first, they came second, and you came third."
        ),
    ])
    func lists(_ input: String, _ expected: String) { #expect(lay(input) == expected) }

    @Test func paragraphsKeepTheSpokenWords() {
        // Real output from Apple's on-device model, which reworded the text.
        let spoken =
            "I had a chance to read it and the team is happy. There are two things we'd like to change before we sign. The first is the price. Could you let me know if that works for you?"
        let ai =
            "A chance was taken to read it, and the team is happy.\n\nThere are two things that need to be changed before signing. The first is the price.\n\nCould it be known if that works?"
        #expect(
            Layout.copyParagraphs(from: ai, to: spoken)
                == "I had a chance to read it and the team is happy.\n\nThere are two things we'd like to change before we sign. The first is the price.\n\nCould you let me know if that works for you?"
        )
        #expect(Layout.copyParagraphs(from: "One block.", to: spoken) == nil)
        #expect(Layout.copyParagraphs(from: spoken, to: spoken) == spoken)
        let long = Array(repeating: spoken, count: 3).joined(separator: " ")
        #expect(Layout.copyParagraphs(from: long, to: long) == nil)
        #expect(Layout.copyParagraphs(from: "I had a chance to read it.\n\nThe team is happy.", to: spoken) == nil)
        #expect(
            Layout.simpleParagraphs("It went well. They liked it. As for hiring, we need two. Start soon.")
                == "It went well. They liked it.\n\nAs for hiring, we need two. Start soon.")
        #expect(Layout.simpleParagraphs("A b. C d. E f. G h. I j.") == "A b. C d. E f.\n\nG h. I j.")
        #expect(Layout.simpleParagraphs("A b. C d. E f. G h.") == "A b. C d. E f. G h.")
    }
}

@Suite struct MeetingTests {
    private func line(_ speaker: Meeting.Speaker, _ start: Double, _ end: Double, _ text: String) -> Meeting.Line {
        Meeting.Line(speaker, start: start, end: end, text: text)
    }

    private func meeting(_ lines: [Meeting.Line]) -> Meeting {
        var meeting = Meeting(date: .now)
        meeting.lines = lines
        return meeting
    }

    @Test func pausesEndLines() {
        let words = [
            HeardWord("Can", start: 1, end: 1.2), HeardWord("we?", start: 1.3, end: 1.5),
            HeardWord("Good.", start: 3, end: 3.4),
        ]
        #expect(Meeting.lines(.me, from: words) == [line(.me, 1, 1.5, "Can we?"), line(.me, 3, 3.4, "Good.")])
        #expect(Meeting.lines(.me, from: []) == [])
    }

    @Test func putsBothSidesInOrder() {
        let m = meeting([
            line(.me, 0, 2, "Shall we start?"), line(.me, 9, 10, "Great."),
            line(.them, 3, 5, "Yes."), line(.them, 5.9, 8, "The budget is approved."),
        ])
        #expect(
            m.conversation == [
                line(.me, 0, 2, "Shall we start?"), line(.them, 3, 8, "Yes. The budget is approved."),
                line(.me, 9, 10, "Great."),
            ])
    }

    @Test func removesEchoFromTheSpeakers() {
        let theirs = line(.them, 10, 14, "We should move the launch to March, because testing is late.")
        // The microphone hears it a little later, and not perfectly.
        let echo = line(.me, 10.2, 14.3, "we should move the lunch to March because testing is late")
        let answer = line(.me, 15, 17, "I agree, March works for me.")
        #expect(meeting([echo, answer, theirs]).conversation == [theirs, answer])
        // Your answer in the middle of an echo stays.
        let hello = line(.them, 10, 16, "Okay, hello everybody. I'm Sarah, the project manager.")
        let mixed = line(.me, 10, 16, "Okay, hello everybody. Hi, good morning. I'm Sarah, the project manager.")
        #expect(
            meeting([mixed, hello]).conversation.map(\.text) == [
                "Okay, hello everybody. I'm Sarah, the project manager.", "Hi, good morning.",
            ])
        // The same words half a minute later are you repeating them.
        let repeated = line(.me, 40, 44, "We should move the launch to March because testing is late.")
        #expect(meeting([repeated, theirs]).conversation == [theirs, repeated])
        // Talking at the same time isn't an echo.
        let over = line(.me, 11, 13, "Sorry, can I ask about pricing first?")
        #expect(meeting([over, theirs]).conversation == [theirs, over])
    }

    @Test func handsOutAudioInPiecesAndLosesNothing() {
        var audio = LiveAudio(rate: 100), pieces: [LiveAudio.Piece] = []
        let sound = (0..<4_000).map { Float($0 % 7) + 1 }
        for start in stride(from: 0, to: sound.count, by: 100) {
            audio.add(Array(sound[start..<start + 100]), elapsed: Double(start + 100) / 100)
            pieces += audio.take()
        }
        #expect(pieces.count >= 2)
        pieces += audio.take(isFinal: true)
        #expect(pieces.flatMap(\.samples) == sound)
        #expect(pieces.dropLast().allSatisfy { (800...1_600).contains($0.samples.count) })
        var end = 0.0
        for piece in pieces {
            #expect(abs(piece.start - end) < 0.001)
            end = piece.start + Double(piece.samples.count) / 100
        }
        #expect(audio.take(isFinal: true) == [])
    }

    @Test func missingSoundBecomesSilence() {
        var audio = LiveAudio(rate: 100)
        audio.add([1, 1], elapsed: 3)
        audio.add([2, 2], elapsed: 3.1)  // Only slightly late: nothing is missing.
        let pieces = audio.take(isFinal: true)
        #expect(pieces.map(\.samples) == [[Float](repeating: 0, count: 298) + [1, 1, 2, 2]])
    }

    @Test func promptCarriesYourNotes() {
        var m = meeting([line(.me, 0, 1, "Hi."), line(.them, 2, 3, "Hello.")])
        #expect(MeetingNotes.prompt(for: m) == "Transcript:\n\nMe: Hi.\nThem: Hello.")
        m.jottings = " budget 5k\n"
        #expect(MeetingNotes.prompt(for: m).hasSuffix("\n\nbudget 5k"))
        // With everyone in one room, all of it came from your microphone, but it isn't all you.
        let room = meeting([line(.me, 0, 1, "Hi."), line(.me, 9, 10, "Hello.")])
        #expect(room.isInPerson)
        #expect(MeetingNotes.prompt(for: room).hasSuffix(")\nHi.\nHello."))
    }

    @Test func readsTheAnswer() {
        let answer = "# Launch plan\n\nWe moved it.\n\n## Next steps\n- Sam: **book** it\n  - by Friday\n"
        let (title, body) = MeetingNotes.split(answer)
        #expect(title == "Launch plan")
        #expect(
            MeetingNotes.blocks(body) == [
                .paragraph("We moved it."), .heading("Next steps"), .bullet("Sam: **book** it", level: 0),
                .bullet("by Friday", level: 1),
            ])
        #expect(MeetingNotes.split("No title here.") == ("", "No title here."))
        #expect(MeetingNotes.split("# Only a title") == ("Only a title", ""))
    }

    @Test func filesAreEncryptedAndSurviveRestart() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let key = SymmetricKey(size: .bits256)
        let files = try MeetingFiles(folder: folder, key: key)
        var first = meeting([line(.them, 0, 1, "secret plan")])
        let second = Meeting(date: first.date + 60)
        try files.save(first)
        try files.save(second)
        first.notes = "Done"
        try files.save(first)
        let loaded = try MeetingFiles(folder: folder, key: key).load()
        #expect(loaded.meetings.map(\.id) == [second.id, first.id])
        #expect(loaded.meetings.last?.notes == "Done")
        #expect(loaded.unreadable == 0)
        let raw = try Data(contentsOf: folder.appending(path: first.id.uuidString + ".meeting"))
        #expect(raw.range(of: Data("secret".utf8)) == nil)

        // With another key, nothing is readable and nothing is lost.
        let locked = try MeetingFiles(folder: folder, key: SymmetricKey(size: .bits256)).load()
        #expect(locked.meetings.isEmpty && locked.unreadable == 2)
        try files.remove(second.id)
        #expect(try files.load().meetings.map(\.id) == [first.id])
    }
}
