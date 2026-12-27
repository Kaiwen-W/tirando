import Foundation
import Testing

@testable import TabKit

/// Talking to the AI (S9.4), with saved answers: nothing here goes online.
@Suite struct AssistantConversationTests {
    private static let secret = "sk-proj-VerySecret123456789"

    /// Gives the saved answers in turn and keeps what was sent.
    private actor SavedAnswers: AssistantConnection {
        enum Saved: Sendable {
            case json(String, status: Int = 200)
            case failure(URLError.Code)
            /// Never answers.
            case silence
        }

        private var answers: [Saved]
        private(set) var requests: [URLRequest] = []

        init(_ answers: [Saved]) { self.answers = answers }

        func send(_ request: URLRequest) async throws -> (data: Data, status: Int) {
            requests.append(request)
            guard !answers.isEmpty else { throw URLError(.badServerResponse) }
            // The last one is given again and again.
            switch answers.count > 1 ? answers.removeFirst() : answers[0] {
            case .json(let text, let status): return (Data(text.utf8), status)
            case .failure(let code): throw URLError(code)
            case .silence:
                try await Task.sleep(for: .seconds(600))
                throw URLError(.timedOut)
            }
        }

        private var bodies: [[String: Any]] { AssistantConversationTests.parse(sent) }

        /// Everything sent, as text.
        var sent: [String] {
            requests.map { String(decoding: $0.httpBody ?? Data(), as: UTF8.self) }
        }

        /// The texts the player's messages had, by request.
        var lastMessages: [String] {
            bodies.map { body in
                let items = body["input"] as? [[String: Any]] ?? []
                return items.last { $0["role"] as? String == "user" }?["content"] as? String ?? ""
            }
        }

        /// What the tools answered in the last request.
        var results: [String] {
            (bodies.last?["input"] as? [[String: Any]] ?? []).compactMap {
                $0["type"] as? String == "function_call_output" ? $0["output"] as? String : nil
            }
        }
    }

    /// Counts, and gives the song.
    private actor Lock {
        private(set) var count = 0
        let song: Song
        init(_ song: Song) { self.song = song }
        func close() -> Song {
            count += 1
            return song
        }
    }

    private actor Pauses {
        private(set) var all: [Duration] = []
        func add(_ duration: Duration) { all.append(duration) }
    }

    // MARK: Saved answers

    private static func parse(_ bodies: [String]) -> [[String: Any]] {
        bodies.map {
            let object = try? JSONSerialization.jsonObject(with: Data($0.utf8))
            return object as? [String: Any] ?? [:]
        }
    }

    private func parse(_ bodies: [String]) -> [[String: Any]] { Self.parse(bodies) }

    private func json(_ object: Any) -> String {
        let data = try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        return String(decoding: data ?? Data(), as: UTF8.self)
    }

    private let usage: [String: Any] = [
        "input_tokens": 100, "output_tokens": 7,
        "input_tokens_details": ["cached_tokens": 60, "cache_write_tokens": 30],
    ]

    private func says(_ text: String, status: String = "completed") -> SavedAnswers.Saved {
        .json(
            json([
                "status": status, "usage": usage,
                "output": [
                    [
                        "type": "message", "role": "assistant",
                        "content": [["type": "output_text", "text": text]],
                    ] as [String: Any]
                ],
            ]))
    }

    private func calls(_ name: String, _ arguments: String, id: String = "call_1")
        -> SavedAnswers.Saved
    {
        .json(
            json([
                "status": "completed", "usage": usage,
                "output": [
                    ["type": "reasoning", "id": "rs_1", "encrypted_content": "abc"],
                    [
                        "type": "function_call", "call_id": id, "name": name,
                        "arguments": arguments,
                    ],
                ],
            ]))
    }

    private func edits(_ command: String) -> SavedAnswers.Saved {
        calls("edit_song", "{\"commands\": [\(command)]}")
    }

    private let thump =
        #"{"op": "add_mark", "from_bar": 2, "beats": [1], "mark": "thump"}"#
    private let accent =
        #"{"op": "add_mark", "from_bar": 3, "beats": [1], "voice": "melody", "mark": "letRing"}"#

    private func failure(_ status: Int, _ code: String, _ message: String = "")
        -> SavedAnswers.Saved
    {
        .json(json(["error": ["code": code, "message": message]]), status: status)
    }

    private func softSpot() throws -> Song {
        try GP5.read(Array(RepoFiles.data("gp5-examples/soft-spot.gp5")))
    }

    private func conversation(
        _ connection: SavedAnswers, service: AssistantService? = nil, pauses: Pauses = Pauses()
    ) -> AssistantConversation {
        AssistantConversation(
            track: 0, service: service ?? .openAI(AssistantKey(Self.secret)), model: "a-model",
            connection: connection, pause: { await pauses.add($0) })
    }

    /// Why there was no answer.
    private static func problem(
        _ talk: AssistantConversation, _ question: String, _ song: Song
    ) async -> AssistantProblem? {
        do throws(AssistantProblem) {
            _ = try await talk.ask(question, about: .wholeSong, song: song)
            return nil
        } catch { return error }
    }

    /// The facts that go with a question (S9.6).
    private func told(_ place: AssistantConversation.Place, _ song: Song) -> String {
        "\n\nFacts worked out by the app, which are right:\n"
            + SongFacts.text(for: place, in: song, track: 0)
    }

    // MARK: Questions

    @Test func aQuestionIsAnswered() async throws {
        let song = try softSpot()
        let saved = SavedAnswers([says("It is in G.")])
        let lock = Lock(song)
        let reply = try await conversation(saved).ask(
            "Which key is this?", about: .cursor(bar: 16), song: song,
            startEditing: { await lock.close() })
        #expect(reply.said == "It is in G." && reply.proposal == nil && reply.notes.isEmpty)
        #expect(
            reply.usage
                == AssistantUsage(requests: 1, input: 100, cached: 60, written: 30, output: 7))
        // A question never locks the tab.
        #expect(await lock.count == 0)

        let request = try #require(await saved.requests.first)
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(Self.secret)")
        let body = try #require(parse(await saved.sent).first)
        #expect(body["model"] as? String == "a-model")
        #expect(body["store"] as? Bool == false)
        #expect((body["reasoning"] as? [String: String]) == ["effort": "medium"])
        #expect(body["temperature"] == nil)
        #expect((body["tools"] as? [[String: Any]])?.count == 2)
        #expect(
            await saved.lastMessages == [
                "Which key is this?\n\n(The cursor is in bar 17.)" + told(.cursor(bar: 16), song)
            ])
        // The rules and every bar of the song come first, marked for the cache.
        let first = try #require((body["input"] as? [[String: Any]])?.first)
        #expect(first["role"] as? String == "developer")
        let part = try #require((first["content"] as? [[String: Any]])?.first)
        #expect(part["prompt_cache_breakpoint"] != nil)
        let text = try #require(part["text"] as? String)
        #expect(text.hasPrefix("You are the assistant inside Tirando"))
        #expect(text.hasSuffix(SongText.song(song, track: 0)))
        #expect(!text.contains("capo included"))
    }

    /// Also those of answers that came to nothing: they were used.
    @Test func theTokensOfTheChatAreCounted() async throws {
        let song = try softSpot()
        let saved = SavedAnswers([
            says("Yes."), says("Ye", status: "incomplete"), failure(401, "invalid_api_key"),
        ])
        let talk = conversation(saved)
        #expect(await talk.usage == AssistantUsage())
        _ = try await talk.ask("A", about: .wholeSong, song: song)
        #expect(await talk.usage.total == 107)
        #expect(await Self.problem(talk, "B", song) == .cutOff)
        #expect(await talk.usage.total == 214)
        #expect(await Self.problem(talk, "C", song) == .keyRefused)
        #expect(await talk.usage.total == 214)
        // Each request for itself too: what it costs depends on its length (S9.14).
        let one = AssistantUsage(requests: 1, input: 100, cached: 60, written: 30, output: 7)
        #expect(await talk.requests == [one, one])
    }

    @Test func thePlaceIsSaid() async throws {
        let song = try softSpot()
        let saved = SavedAnswers([says("Yes.")])
        let talk = conversation(saved)
        _ = try await talk.ask("A", about: .selection(0...7), song: song)
        _ = try await talk.ask("B", about: .selection(3...3), song: song)
        _ = try await talk.ask("C", about: .wholeSong, song: song)
        #expect(
            await saved.lastMessages == [
                "A\n\n(Selected: bars 1–8.)" + told(.selection(0...7), song),
                "B\n\n(Selected: bar 4.)" + told(.selection(3...3), song),
                "C\n\n(Nothing is selected, so this is about the whole song.)"
                    + told(.wholeSong, song),
            ])
        // The first message never changes, or the cache would be of no use.
        let firsts = parse(await saved.sent).map {
            json(($0["input"] as? [[String: Any]])?.first ?? [:])
        }
        #expect(firsts.count == 3 && Set(firsts).count == 1)
        // Letter for letter, too: that is all the cache looks at.
        let sent = await saved.sent.map { Array($0.utf8) }
        let same = zip(sent[0], sent[2]).prefix { $0 == $1 }.count
        #expect(same > SongText.song(song, track: 0).utf8.count)
        // Each question goes with what was said before.
        #expect(await saved.sent.last?.contains("Yes.") == true)
    }

    // MARK: A fingering

    /// Three bars with one fretted note each; the first is held into the second.
    private func shortSong() -> Song {
        var song = Song.blank()
        var next = song.measureHeaders[0]
        (next.numerator, next.denominator, next.beams, next.keyChange) = (nil, nil, [], nil)
        song.measureHeaders += [next, next]
        func note(_ string: Int, _ fret: Int8, kind: UInt8 = 1) -> Note {
            Note(string: string, value: NoteValue(kind: kind, fret: fret), dynamic: 5)
        }
        func bar(_ melody: [Note], _ thumb: [Note]) -> Measure {
            Measure(
                voices: [melody, thumb].map { notes in
                    Voice(beats: [Beat(status: notes.isEmpty ? 2 : nil, duration: -2, notes: notes)]
                    )
                }, lineBreak: 0)
        }
        song.tracks[0].measures = [
            bar([note(1, 3)], []), bar([note(1, 0, kind: 2)], [note(5, 2)]), bar([note(2, 3)], []),
        ]
        return song
    }

    private func fingering(_ bar: Int, _ value: String) -> String {
        #"{"op": "set_fingering", "from_bar": \#(bar), "value": "\#(value)"}"#
    }

    /// Bars of the selection that were left out go back to the AI, once.
    @Test func aFingeringCoversTheChosenBars() async throws {
        let saved = SavedAnswers([
            edits(fingering(1, "@1 e3=3")), says("Done."),
            edits(fingering(2, "@1 A2=1") + "," + fingering(3, "@1 B3=2")), says("All done."),
        ])
        let reply = try await conversation(saved).ask(
            "Suggest a fingering for these bars", about: .selection(0...2), song: shortSong())
        #expect(await saved.requests.count == 4)
        let sent = try #require(await saved.lastMessages.last)
        #expect(sent.contains("bars 2–3") && sent.contains("without a finger"), "\(sent)")
        #expect(reply.said == "All done." && reply.notes.isEmpty)
        let after = try #require(reply.proposal?.after)
        #expect(AssistantTools.unfingeredBars(in: after, track: 0, of: 0..<3).isEmpty)
    }

    @Test func aFingeringThatStaysUnfinishedSaysSo() async throws {
        let saved = SavedAnswers([edits(fingering(1, "@1 e3=3")), says("Done.")])
        let reply = try await conversation(saved).ask(
            "Suggest a fingering", about: .wholeSong, song: shortSong())
        #expect(await saved.requests.count == 3)
        #expect(reply.proposal != nil)
        #expect(reply.notes == ["Bars 2–3 still have notes without a finger."])
    }

    /// Asked about other bars than the ones the cursor is in, or about one note.
    @Test func aFingeringElsewhereIsLeftAlone() async throws {
        let saved = SavedAnswers([edits(fingering(3, "@1 B3=2")), says("Done.")])
        let reply = try await conversation(saved).ask(
            "Finger bar 3", about: .cursor(bar: 0), song: shortSong())
        #expect(await saved.requests.count == 2)
        #expect(reply.proposal != nil && reply.notes.isEmpty)
        let one = SavedAnswers([
            edits(
                #"{"op": "set_finger", "from_bar": 1, "beats": [1], "voice": "melody", "value": 3}"#
            ), says("Done."),
        ])
        let other = try await conversation(one).ask(
            "Finger 3 here", about: .selection(0...2), song: shortSong())
        #expect(await one.requests.count == 2)
        #expect(other.proposal != nil && other.notes.isEmpty)
    }

    /// Two commands that don't fit together, in two calls, never reach the player.
    @Test func aFingerInTwoPlacesGoesBack() async throws {
        let saved = SavedAnswers([
            edits(fingering(2, "@1 A2=1")), edits(fingering(1, "@1 e3=1")), says("Done."),
            edits(fingering(1, "@1 e3=3")), says("Right now."),
        ])
        let reply = try await conversation(saved).ask(
            "Suggest a fingering", about: .selection(0...1), song: shortSong())
        #expect(await saved.requests.count == 5)
        let sent = try #require(await saved.lastMessages.last)
        #expect(sent.contains("can't be shown your change yet"), "\(sent)")
        #expect(sent.contains("finger 1 is on e3 and A2"), "\(sent)")
        #expect(reply.said == "Right now." && reply.proposal != nil && reply.notes.isEmpty)
    }

    @Test func aModelOnThisMac() async throws {
        var song = try softSpot()
        let saved = SavedAnswers([edits(thump), says("Done.")])
        let local = AssistantService.thisMac(.lmStudio)
        let reply = try await conversation(saved, service: local).ask(
            "Thump", about: .wholeSong, song: song)
        #expect(reply.proposal != nil && reply.notes.isEmpty)
        for request in await saved.requests {
            #expect(request.url?.absoluteString == "http://localhost:1234/v1/responses")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        }
        let body = try #require(parse(await saved.sent).last)
        #expect((body["instructions"] as? String)?.contains("The song") == true)
        #expect((body["reasoning"] as? [String: String]) == ["effort": "none"])
        // Little left to chance: it made fewer mistakes (S9.9).
        #expect(body["temperature"] as? Double == 0.1)
        #expect(await saved.sent.last?.contains("encrypted_content") == false)
        // Weak at naming chords by itself.
        for bar in song.tracks[0].measures.indices {
            for voice in 0..<2 {
                for beat in song.tracks[0].measures[bar].voices[voice].beats.indices {
                    song.tracks[0].measures[bar].voices[voice].beats[beat].chord = nil
                    song.tracks[0].measures[bar].voices[voice].beats[beat].text = nil
                }
            }
        }
        let note = "This song has no chord names, so this may name chords wrongly."
        let plain = conversation(SavedAnswers([says("G.")]), service: local)
        #expect(
            try await plain.ask("Chords?", about: .wholeSong, song: song).notes == [note])
        #expect(try await plain.ask("And?", about: .wholeSong, song: song).notes.isEmpty)
        let online = conversation(SavedAnswers([says("G.")]))
        #expect(try await online.ask("Chords?", about: .wholeSong, song: song).notes.isEmpty)
    }

    /// Qwen4 now and then writes its thinking into the answer, closed by this mark (S9.6).
    @Test func thinkingInALocalAnswerIsLeftOut() async throws {
        let song = try softSpot()
        let saved = SavedAnswers([
            says("First I look at the facts.\nIt is in G.</think>\n\nG major.")
        ])
        let reply = try await conversation(saved, service: .thisMac(.lmStudio))
            .ask("What key?", about: .cursor(bar: 0), song: song)
        #expect(reply.said == "G major.")
    }

    // MARK: Edits

    /// Local models are weaker, so they get reminders after the song. OpenAI's models passed
    /// without them, and their prompt stays as it was tested.
    @Test func onlyALocalModelIsReminded() async throws {
        let song = try softSpot()
        let online = SavedAnswers([says("Yes.")])
        _ = try await conversation(online).ask("Is it?", about: .wholeSong, song: song)
        let local = SavedAnswers([says("Yes.")])
        let service = AssistantService.thisMac(try LocalAddress("http://localhost:1234"))
        _ = try await conversation(local, service: service)
            .ask("Is it?", about: .wholeSong, song: song)

        let input = try #require(parse(await online.sent).first?["input"] as? [[String: Any]])
        let content = try #require(input.first?["content"] as? [[String: Any]])
        let tested = try #require(content.first?["text"] as? String)
        #expect(tested.hasSuffix(SongText.song(song, track: 0)))
        let told = try #require(parse(await local.sent).first?["instructions"] as? String)
        #expect(told.hasPrefix(tested))
        let reminders = told.dropFirst(tested.count)
        #expect(reminders.hasPrefix("\n\nBefore you change the song\n"))
        // Without this one Qwen4 once said that it only changes songs (S9.6).
        #expect(reminders.contains("\n\nWhen the player asks a question\n- Answer it in words"))
        for word in ["Simplifying", "ring_on", "to_bar", "NOTHING CHANGED"] {
            #expect(reminders.contains(word), "\(word)")
        }
        // It copies what it is shown: commands as they stand, for "ring longer" too (S9.9). Naming
        // letRing, or the commands of S9.9, made it use them.
        #expect(
            reminders.contains(
                #"{"op": "ring_on", "from_bar": 5, "to_bar": 8, "voice": "thumb"}"#))
        #expect(
            reminders.contains(
                #"{"op": "add_mark", "from_bar": 5, "to_bar": 8, "beats": [2, 4], "mark": "thump"}"#
            ))
        for word in ["letRing", "set_loudness", "set_finger"] {
            #expect(!reminders.contains(word), "\(word)")
        }
    }

    /// How to look for mistakes goes with a question about them, and with no other (S9.11).
    @Test func aQuestionAboutMistakesSaysHowToReportThem() async throws {
        let song = try softSpot()
        let saved = SavedAnswers([says("None."), says("G."), says("None.")])
        let talk = conversation(saved)
        let look = AssistantExtra.spotMistakes.request(for: .wholeSong)
        for question in [look, "Which key is this?", "Is anything wrong in bar 3?"] {
            _ = try await talk.ask(question, about: .wholeSong, song: song)
        }
        let asked = await saved.lastMessages
        for words in ["Don't call a tool", "\"- Bar 12, beat 3: \"", "the wrong string"] {
            #expect(asked[0].contains(words) && asked[2].contains(words), "\(words)")
            #expect(!asked[1].contains(words), "\(words)")
        }
        // Someone who wants a change isn't told that there is none to make.
        let fix = SavedAnswers([says("Done.")])
        _ = try await conversation(fix).ask(
            "Fix the mistake in bar 12", about: .wholeSong, song: song)
        #expect(await !fix.lastMessages[0].contains("Don't call a tool"))
    }

    /// "Spot mistakes" only tells. A model that tries to change the song anyway is refused.
    @Test func withoutChangingAnythingMeansJustThat() async throws {
        let song = try softSpot()
        let saved = SavedAnswers([
            edits(thump), says("- Bar 2, beat 1: wrong."), edits(thump), says("Done."),
        ])
        let talk = conversation(saved)
        let lock = Lock(song)
        let look = AssistantExtra.spotMistakes.request(for: .wholeSong)
        let reply = try await talk.ask(
            look, about: .wholeSong, song: song, startEditing: { await lock.close() })
        #expect(reply.proposal == nil && reply.said == "- Bar 2, beat 1: wrong.")
        #expect(reply.notes.isEmpty)
        // The song stays open for editing meanwhile.
        #expect(await lock.count == 0)
        #expect(try #require(await saved.sent.last).contains("asked for nothing to be changed"))
        // The next request may change it.
        let fix = try await talk.ask(
            "Fix it", about: .wholeSong, song: song, startEditing: { await lock.close() })
        #expect(fix.proposal != nil)
    }

    /// By itself Qwen4 finds few mistakes, and Sol missed two of five in No Punctuation, so every
    /// model gets the places the app finds odd (S9.11), and only with a question about mistakes.
    @Test func everyModelGetsOddPlacesToStartFrom() async throws {
        let song = try softSpot()
        let look = AssistantExtra.spotMistakes.request(for: .wholeSong)
        let words = "Places the app finds odd"
        let local = AssistantService.thisMac(try LocalAddress("http://localhost:1234"))
        for isLocal in [false, true] {
            let saved = SavedAnswers([says("None."), says("G.")])
            let talk =
                isLocal ? conversation(saved, service: local) : conversation(saved)
            _ = try await talk.ask(look, about: .wholeSong, song: song)
            _ = try await talk.ask("Which key is this?", about: .wholeSong, song: song)
            let asked = await saved.lastMessages
            #expect(asked[0].contains(words) && asked[0].contains("- Bar 2, beat 3: "))
            #expect(!asked[1].contains(words))
        }
    }

    /// How to write music goes with a question that wants some, and with no other (S9.12).
    @Test(arguments: [
        ("Write a 4-bar intro", "new"), ("Add an ending", "new"),
        ("Can you add 2 bars here?", "new"),
        ("Compose a short new bridge before the chorus", "new"), ("Give me an outro", "new"),
        ("Write a variation of these bars", "variation"),
        ("Give me a variation of bars 9–12", "variation"), ("Vary this bar", "variation"),
        ("Make the intro easier", ""), ("Add a thump to the intro", ""),
        ("Write chord names in these bars", ""), ("Add 2 thumps in this bar", ""),
        ("Why does the ending work?", ""), ("Suggest a fingering for these bars", ""),
        ("Name the chords in the intro", ""), ("What is hard in these bars?", ""),
    ])
    func aQuestionForMusicSaysHowToWriteIt(question: String, kind: String) {
        let hint = AssistantHints.text(for: question) ?? ""
        #expect(hint.contains("How to write new bars") == (kind == "new"))
        #expect(hint.contains("How to write a variation") == (kind == "variation"))
    }

    private func rewrites(_ bars: String...) -> SavedAnswers.Saved {
        calls("rewrite_bars", "{\"bars\": [\(bars.joined(separator: ", "))]}")
    }

    private func bar(_ number: Int, melody: String = "1/2 e3; 1/2 e2") -> String {
        #"{"bar": \#(number), "melody": "\#(melody)", "thumb": "1/2 E3; 1/2 D0"}"#
    }

    /// A variation of four bars that left two as they were is asked for the others, once (S9.12).
    @Test func aVariationIsOfAllTheBars() async throws {
        let song = try softSpot()
        let place = AssistantConversation.Place.selection(8...11)
        let half = SavedAnswers([
            rewrites(bar(9), bar(11)), says("Done."), rewrites(bar(10), bar(12)), says("All four."),
        ])
        let reply = try await conversation(half).ask(
            "Write a variation of these bars", about: place, song: song)
        let changed = try #require(reply.proposal).changes.bars.compactMap(\.after)
        #expect(changed == [8, 9, 10, 11] && reply.said == "All four." && reply.notes.isEmpty)
        #expect(await half.lastMessages[2].contains("bars 10, 12 are as they were"))
        // It may have its reasons: what there is, is shown, and said.
        let stubborn = SavedAnswers([
            rewrites(bar(9), bar(10), bar(11)), says("Done."), says("Enough."),
        ])
        let short = try await conversation(stubborn).ask(
            "Write a variation of these bars", about: place, song: song)
        #expect(short.proposal != nil && short.said == "Enough.")
        #expect(short.notes == ["Bar 12 is as it was."])
        // Other changes needn't be in every bar.
        let other = SavedAnswers([rewrites(bar(9)), says("Done.")])
        let simple = try await conversation(other).ask(
            "Simplify these bars", about: place, song: song)
        #expect(simple.said == "Done." && simple.notes.isEmpty)
    }

    /// New bars that were asked for need music in both voices; rests that were asked for don't.
    @Test func newBarsAreFilled() async throws {
        let song = try softSpot()
        let room = edits(#"{"op": "insert_bars", "from_bar": 1, "value": "2"}"#)
        let empty = SavedAnswers([
            room, says("Done."), rewrites(bar(1), bar(2, melody: "1/1 rest")), says("Now."),
        ])
        let reply = try await conversation(empty).ask(
            "Write a 2-bar intro", about: .cursor(bar: 0), song: song)
        #expect(await empty.lastMessages[2].contains("bars 1–2 have no melody and no thumb"))
        #expect(reply.said == "Now." && reply.notes == ["Bar 2 has no melody."])
        let whole = SavedAnswers([room, rewrites(bar(1), bar(2)), says("Done.")])
        let full = try await conversation(whole).ask(
            "Write a 2-bar intro", about: .cursor(bar: 0), song: song)
        #expect(full.said == "Done." && full.notes.isEmpty)
        let rests = SavedAnswers([room, says("Two empty bars.")])
        let plain = try await conversation(rests).ask(
            "Insert empty bars at the start", about: .cursor(bar: 0), song: song)
        #expect(plain.said == "Two empty bars." && plain.notes.isEmpty)
    }

    /// The simpler bars to copy go with a request to simplify, and with nothing else (S9.13).
    /// OpenAI's models do it well by themselves.
    @Test(arguments: [
        ("Simplify this bar", true), ("Can you make this bar easier?", true),
        // How to simplify went with every question, and Qwen4 simplified this one too.
        ("Write a variation of these bars", false),
        ("Suggest an easier fingering", false), ("Why?", false),
    ])
    func onlyALocalModelAskedToSimplifyGetsSimplerBars(question: String, wants: Bool) async throws {
        let song = try softSpot()
        let words = "The app has worked out simpler bars"
        for isLocal in [true, false] {
            let saved = SavedAnswers([says("Yes.")])
            let talk =
                isLocal
                ? conversation(saved, service: .thisMac(.lmStudio)) : conversation(saved)
            _ = try await talk.ask(question, about: .cursor(bar: 16), song: song)
            let sent = try #require(await saved.sent.first)
            #expect(sent.contains(words) == (wants && isLocal))
            #expect(!sent.contains("at most four notes"))
        }
    }

    /// Qwen4 names chords after their bass alone, so it gets names worked out by the app (S9.10).
    @Test func onlyALocalModelGetsChordNamesToStartFrom() async throws {
        var song = try softSpot()
        // Either voice may hold the name.
        for voice in song.tracks[0].measures[0].voices.indices {
            for beat in song.tracks[0].measures[0].voices[voice].beats.indices {
                song.tracks[0].measures[0].voices[voice].beats[beat].chord = nil
                song.tracks[0].measures[0].voices[voice].beats[beat].text = nil
            }
        }
        let place = AssistantConversation.Place.selection(0...3)
        let words = "worked out from the notes"
        let online = SavedAnswers([says("Yes.")])
        _ = try await conversation(online).ask("Name them", about: place, song: song)
        #expect(!(try #require(await online.sent.first)).contains(words))
        let local = SavedAnswers([says("Yes.")])
        let service = AssistantService.thisMac(try LocalAddress("http://localhost:1234"))
        _ = try await conversation(local, service: service).ask(
            "Name them", about: place, song: song)
        let sent = try #require(await local.sent.first)
        #expect(sent.contains(words) && sent.contains("bar 1 G"), "\(sent.suffix(1500))")
    }

    @Test func aToolCallIsRunAndAnswered() async throws {
        let song = try softSpot()
        let saved = SavedAnswers([edits(thump), says("A thump on beat 1.")])
        let lock = Lock(song)
        let reply = try await conversation(saved).ask(
            "Thump", about: .cursor(bar: 1), song: song, startEditing: { await lock.close() })
        #expect(await lock.count == 1)
        let proposal = try #require(reply.proposal)
        #expect(proposal.before == song && proposal.after != song && proposal.state == .waiting)
        #expect(proposal.said == "A thump on beat 1.")
        #expect(proposal.changes.words == ["Bar 2, beat 1: wrist thump added"])
        #expect(reply.usage.requests == 2 && reply.usage.input == 200)
        // The second request has the model's own words back, and the tool's answer.
        let items = try #require(parse(await saved.sent).last?["input"] as? [[String: Any]])
        #expect(
            items.map { $0["type"] as? String ?? $0["role"] as? String } == [
                "developer", "user", "reasoning", "function_call", "function_call_output",
            ])
        #expect(items.last?["call_id"] as? String == "call_1")
        #expect(await saved.results.first?.hasPrefix("1. add_mark: 1 done") == true)
    }

    /// Qwen4 in LM Studio often gives the same call twice in one answer, once with its nulls.
    @Test func aRepeatedCallIsRunOnce() async throws {
        let song = try softSpot()
        // Moves the thumb's part of bar 3 on by a quaver, so a second time would show.
        let once = """
            {"commands": [
            {"op": "delete_beat", "from_bar": 3, "beats": [4.5], "voice": "thumb"},
            {"op": "insert_rest", "from_bar": 3, "beats": [1], "voice": "thumb"}]}
            """
        let withNulls = once.replacingOccurrences(
            of: #""voice": "thumb"}"#, with: #""fret": null, "voice": "thumb", "mark": null}"#)
        let other = #"{"commands": [\#(thump)]}"#
        let items = [("a", once), ("b", withNulls), ("c", other)].map { id, arguments in
            [
                "type": "function_call", "call_id": id, "name": "edit_song",
                "arguments": arguments,
            ]
        }
        let saved = SavedAnswers([
            .json(json(["status": "completed", "usage": usage, "output": items])),
            says("Moved."),
        ])
        let reply = try await conversation(saved).ask("Move it", about: .wholeSong, song: song)

        let first = AssistantTools.run("edit_song", arguments: once, on: song, track: 0)
        let both = AssistantTools.run("edit_song", arguments: other, on: first.song, track: 0)
        #expect(first.song != song && both.song != first.song)
        #expect(reply.proposal?.after == both.song)
        // Every call needs an answer.
        let results = await saved.results
        #expect(results.count == 3 && results.first == first.text && results.last == both.text)
        #expect(
            results.dropFirst().first
                == "This is the same call as the one just before it, so it was done only once.")
    }

    @Test func whatCanNotBeDoneIsTriedAgain() async throws {
        let song = try softSpot()
        let saved = SavedAnswers([
            calls("edit_song", "{\"commands\": ["), calls("play_song", "{}"),
            edits(#"{"op": "add_mark", "from_bar": 900, "beats": [1], "mark": "thump"}"#),
            edits(#"{"op": "dance", "from_bar": 1}"#), edits(thump), says("Done."),
        ])
        let reply = try await conversation(saved).ask("Thump", about: .wholeSong, song: song)
        #expect(reply.proposal != nil)
        let results = await saved.results
        try #require(results.count == 5)
        for (result, reason) in zip(
            results, ["JSON", "play_song", "no bar 900", "dance", "1 done"])
        {
            #expect(result.contains(reason), "\(result)")
        }
    }

    /// Whatever the AI says it did.
    @Test func nothingChangedIsSaid() async throws {
        let song = try softSpot()
        let saved = SavedAnswers([
            edits(#"{"op": "add_mark", "from_bar": 900, "beats": [1], "mark": "thump"}"#),
            says("I added thumps to every bar."),
        ])
        let reply = try await conversation(saved).ask("Thump", about: .wholeSong, song: song)
        #expect(reply.proposal == nil)
        #expect(reply.notes == ["Nothing in the song was changed."])
    }

    @Test func aBarThatIsNotFullIsPutRightFirst() async throws {
        let song = try softSpot()
        let shorter =
            #"{"op": "delete_beat", "from_bar": 17, "beats": [4.5], "voice": "melody"}"#
        let back =
            #"{"op": "set_length", "from_bar": 17, "beats": [4], "voice": "melody", "length": "1/4"}"#
        let saved = SavedAnswers([
            edits(shorter), says("Simpler."), edits(back), says("Simpler now."),
        ])
        let reply = try await conversation(saved).ask("Simplify", about: .wholeSong, song: song)
        #expect(reply.said == "Simpler now.")
        #expect(await saved.requests.count == 4)
        #expect(await saved.lastMessages.last?.contains("bar 17 melody") == true)
        let after = try #require(reply.proposal?.after)
        #expect(AssistantTools.problem(with: after, madeFrom: song, track: 0) == nil)
        // One that never is isn't offered.
        let never = SavedAnswers([edits(shorter), says("Simpler.")])
        let talk = conversation(never)
        #expect(
            await Self.problem(talk, "Simplify", song) == .tooManyRounds)
    }

    @Test func thereAreAtMostTenRounds() async throws {
        let song = try softSpot()
        let saved = SavedAnswers([edits(thump)])
        let talk = conversation(saved)
        #expect(
            await Self.problem(talk, "Thump", song) == .tooManyRounds)
        #expect(await saved.requests.count == 10)
    }

    // MARK: Stop

    @Test(.timeLimit(.minutes(1))) func stopEndsItAtOnce() async throws {
        let song = try softSpot()
        // While waiting for the answer, and between two tries.
        for first in [[edits(thump), .silence], [failure(503, "overloaded")]] {
            let saved = SavedAnswers(first)
            let talk = AssistantConversation(
                track: 0, service: .openAI(AssistantKey(Self.secret)), model: "a-model",
                connection: saved)
            let task = Task { () -> AssistantProblem? in
                await Self.problem(talk, "Thump", song)
            }
            let clock = ContinuousClock()
            let latest = clock.now + .seconds(10)
            while await saved.requests.count < first.count, clock.now < latest {
                await Task.yield()
            }
            let start = clock.now
            task.cancel()
            #expect(await task.value == .stopped)
            #expect(clock.now - start < .seconds(1))
        }
    }

    /// What was dropped isn't in what is sent next.
    @Test func theChatGoesOnAfterAProblem() async throws {
        let song = try softSpot()
        let saved = SavedAnswers([
            says("One."), edits(thump), says("half an ans", status: "incomplete"), says("Three."),
        ])
        let talk = conversation(saved)
        _ = try await talk.ask("First", about: .wholeSong, song: song)
        #expect(
            await Self.problem(talk, "Second", song) == .cutOff)
        let reply = try await talk.ask("Third", about: .wholeSong, song: song)
        #expect(reply.said == "Three." && reply.proposal == nil)
        let last = try #require(await saved.sent.last)
        #expect(last.contains("First") && last.contains("One.") && last.contains("Third"))
        #expect(!last.contains("Second") && !last.contains("call_1"))
    }

    // MARK: When something goes wrong

    @Test func everyProblemHasItsMessage() async throws {
        let song = try softSpot()
        let local = AssistantService.thisMac(.lmStudio)
        let tooSmall =
            "The number of tokens to keep from the initial prompt is greater than the context length"
        func needs(_ thousands: Int) -> String {
            "This song needs about \(thousands),000 tokens of context. Set it higher in LM Studio."
        }
        let table: [(AssistantService?, SavedAnswers.Saved, String)] = [
            (nil, .failure(.notConnectedToInternet), "There's no internet connection."),
            (nil, .failure(.cannotFindHost), "There's no internet connection."),
            (nil, .failure(.networkConnectionLost), "There's no internet connection."),
            (
                nil, failure(401, "invalid_api_key", "Incorrect API key: \(Self.secret)"),
                "OpenAI didn't accept this key. Check it in Settings."
            ),
            (nil, failure(429, "insufficient_quota"), "Your OpenAI account has no credit left."),
            (nil, failure(429, "rate_limit_exceeded"), "OpenAI is busy. Try again in a minute."),
            (nil, failure(503, "overloaded"), "OpenAI is busy. Try again in a minute."),
            (nil, .json("<html>", status: 502), "OpenAI is busy. Try again in a minute."),
            (
                nil, failure(404, "model_not_found"),
                "OpenAI doesn't have the model a-model for this key. Choose another in Settings."
            ),
            (
                nil, failure(400, "odd", "about \(Self.secret)"),
                "OpenAI couldn't answer (error 400)."
            ),
            (nil, .json("not json"), "OpenAI's answer couldn't be read. Try again."),
            (nil, .json("{}"), "OpenAI's answer couldn't be read. Try again."),
            (
                nil, says("half", status: "incomplete"),
                "The answer was cut off, so nothing was changed. Try again, or ask for less at once."
            ),
            (
                local, .failure(.cannotConnectToHost),
                "LM Studio isn't answering. Open it and start its server."
            ),
            (
                local, failure(400, "", tooSmall),
                needs(38)
            ),
            (
                local, .json(#"{"error": "\#(tooSmall)"}"#, status: 400),
                needs(38)
            ),
            (local, .failure(.timedOut), "LM Studio took too long to answer."),
        ]
        for (service, answer, message) in table {
            // Once at the first request, and once in the middle of an edit.
            for (answers, isInAnEdit) in [([answer], false), ([edits(thump), answer], true)] {
                let talk = conversation(SavedAnswers(answers), service: service)
                let found = await Self.problem(talk, "Thump", song)
                // By then the chat is longer, so it needs more.
                let expected = isInAnEdit && message == needs(38) ? needs(39) : message
                #expect(found?.message == expected)
                #expect(!"\(String(reflecting: found))".contains("VerySecret"))
            }
        }
        #expect(AssistantProblem.stopped.message == "Stopped. Nothing was changed.")
        #expect(
            AssistantProblem.tooManyRounds.message
                == "This took too many tries, so nothing was changed. Try asking in another way.")
    }

    @Test func aBusyServerIsTriedTwiceMore() async throws {
        let song = try softSpot()
        let pauses = Pauses()
        let busy = failure(503, "overloaded")
        let saved = SavedAnswers([busy, failure(429, "rate_limit_exceeded"), says("Yes.")])
        let reply = try await conversation(saved, pauses: pauses).ask(
            "A", about: .wholeSong, song: song)
        #expect(reply.said == "Yes.")
        #expect(await pauses.all.count == 2)
        // Quietly, but not for ever; and never when trying again can't help.
        for (answer, count) in [
            (busy, 3), (failure(429, "insufficient_quota"), 1), (failure(401, "x"), 1),
            (.failure(.notConnectedToInternet), 1), (.failure(.timedOut), 1),
        ] {
            let saved = SavedAnswers([answer])
            let talk = conversation(saved)
            #expect(
                await Self.problem(talk, "A", song) != nil)
            #expect(await saved.requests.count == count)
        }
    }

    // MARK: Keep, Discard and the player's own edits

    @Test func aReplyGoesOnFromTheWaitingEdit() async throws {
        let song = try softSpot()
        let saved = SavedAnswers([
            edits(thump), says("One."), edits(accent), says("Two."), says("Three."),
        ])
        let talk = conversation(saved)
        let first = try await talk.ask("Thump", about: .wholeSong, song: song).proposal
        let second = try #require(
            try await talk.ask("And ring", about: .wholeSong, song: song).proposal)
        #expect(second.before == song)
        #expect(second.changes.bars.compactMap(\.after) == [1, 2])
        #expect(first?.changes.bars.compactMap(\.after) == [1])
        // A question about it changes nothing.
        let third = try await talk.ask("Why?", about: .wholeSong, song: song)
        #expect(third.proposal == nil && third.notes.isEmpty)
        #expect(await !saved.lastMessages.joined().contains("player"))
    }

    /// "Take that back" leaves nothing to keep.
    @Test func anEditThatIsTakenBackIsNoEdit() async throws {
        let song = try softSpot()
        let back = thump.replacing("add_mark", with: "remove_mark")
        let saved = SavedAnswers([
            edits(thump), says("One."), edits(back), says("Gone."), says("Three."),
        ])
        let talk = conversation(saved)
        _ = try await talk.ask("Thump", about: .wholeSong, song: song)
        let reply = try await talk.ask("Take it back", about: .wholeSong, song: song)
        #expect(reply.proposal == nil && reply.notes == ["The song is as it was before."])
        await talk.decide(.kept)
        _ = try await talk.ask("Well?", about: .wholeSong, song: song)
        #expect(await saved.lastMessages.last?.contains("kept") == false)
    }

    @Test(.timeLimit(.minutes(1))) func oneQuestionAtATime() async throws {
        let song = try softSpot()
        let saved = SavedAnswers([.silence])
        let talk = conversation(saved)
        let first = Task { await Self.problem(talk, "A", song) }
        while await saved.requests.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await Self.problem(talk, "B", song) == .alreadyAsking)
        first.cancel()
        #expect(await first.value == .stopped)
    }

    @Test func keepAndDiscardAreToldNextTime() async throws {
        let song = try softSpot()
        for state in [AssistantProposal.State.kept, .discarded] {
            let saved = SavedAnswers([edits(thump), says("One."), edits(accent), says("Two.")])
            let talk = conversation(saved)
            let first = try #require(
                try await talk.ask("Thump", about: .wholeSong, song: song).proposal)
            await talk.decide(state)
            let now = state == .kept ? first.after : first.before
            let next = try #require(
                try await talk.ask("Ring", about: .wholeSong, song: now).proposal)
            #expect(next.before == now)
            #expect(next.changes.bars.compactMap(\.after) == [2])
            let said = try #require(await saved.lastMessages.last)
            #expect(said.contains(state == .kept ? "player kept" : "player discarded"))
            #expect(!said.contains("bar 2 (4/4)"))
        }
    }

    @Test func thePlayersOwnEditsAreTold() async throws {
        let song = try softSpot()
        let saved = SavedAnswers([says("Yes.")])
        let talk = conversation(saved)
        _ = try await talk.ask("A", about: .wholeSong, song: song)
        let edited = AssistantTools.run(
            "edit_song", arguments: "{\"commands\": [\(thump)]}", on: song, track: 0
        ).song
        _ = try await talk.ask("B", about: .wholeSong, song: edited)
        var said = try #require(await saved.lastMessages.last)
        #expect(said.contains(SongText.bars(2...2, of: edited, track: 0)))
        #expect(!said.contains("bar 3 ("))
        // Only once.
        _ = try await talk.ask("C", about: .wholeSong, song: edited)
        said = try #require(await saved.lastMessages.last)
        #expect(!said.contains("bar 2 ("))
        #expect(await saved.sent.last?.contains("\"A\\n") == true)

        // With another bar, or another capo, the whole song is sent anew.
        var longer = NoteEditor(song: edited, track: 0)
        let place = TabCursor(bar: 4, tick: 0, string: 1, voice: 0, beat: nil)
        #expect(longer.insertBar(after: true, at: place).changed)
        var capo = longer.song
        capo.tracks[0].capo = 1
        for song in [longer.song, capo] {
            _ = try await talk.ask("D", about: .wholeSong, song: song)
            let sent = try #require(await saved.sent.last)
            #expect(!sent.contains("\"A\\n"))
            let input = parse(await saved.sent).last?["input"] as? [[String: Any]]
            let text = (input?.first?["content"] as? [[String: Any]])?.first?["text"] as? String
            #expect(text?.hasSuffix(SongText.song(song, track: 0)) == true)
        }
    }

    /// The tab isn't locked while the AI thinks, so the song may change before its first call.
    @Test func anEditOfASongThatHasChangedIsNotMade() async throws {
        let song = try softSpot()
        let edited = AssistantTools.run(
            "edit_song", arguments: "{\"commands\": [\(accent)]}", on: song, track: 0
        ).song
        let saved = SavedAnswers([edits(thump), edits(thump), says("Done.")])
        let lock = Lock(edited)
        let reply = try await conversation(saved).ask(
            "Thump", about: .wholeSong, song: song, startEditing: { await lock.close() })
        #expect(await lock.count == 1)
        let results = await saved.results
        try #require(results.count == 2)
        #expect(results[0].hasPrefix("NOT DONE"))
        #expect(results[0].contains(SongText.bars(3...3, of: edited, track: 0)))
        #expect(results[1].hasPrefix("1. add_mark: 1 done"))
        #expect(reply.proposal?.before == edited)
        #expect(reply.proposal?.changes.bars.compactMap(\.after) == [1])
    }

    @Test func anEditOfAnOlderSongCanNotBeKept() async throws {
        let song = try softSpot()
        let saved = SavedAnswers([edits(thump), says("Done.")])
        let proposal = try #require(
            try await conversation(saved).ask("Thump", about: .wholeSong, song: song).proposal)
        #expect(proposal.problem(keepingIn: song) == nil)
        var other = song
        other.header.tempo += 1
        #expect(proposal.problem(keepingIn: other) == .songChanged)
        #expect(
            AssistantProblem.songChanged.message == "The song has changed since. Ask again.")
    }

    // MARK: The key, and where things are sent

    @Test func theKeyNeverShows() async throws {
        let song = try softSpot()
        let key = AssistantKey(Self.secret)
        let service = AssistantService.openAI(key)
        var texts = ["\(key)", String(reflecting: key), "\(service)", String(reflecting: service)]
        for thing: Any in [key, service, OnlineConnection(to: service)] {
            var text = ""
            dump(thing, to: &text)
            texts.append(text)
        }
        let saved = SavedAnswers([edits(thump), says("Done.")])
        let talk = conversation(saved)
        let reply = try await talk.ask("Thump", about: .wholeSong, song: song)
        texts += [String(reflecting: reply), String(reflecting: talk)]
        texts += await saved.sent
        #expect(texts.count == 11)
        for text in texts { #expect(!text.contains("VerySecret")) }
        // A key that was pasted with a line break still works; one that would add a header doesn't.
        #expect(AssistantKey(" \(Self.secret)\n") == key)
        let odd = SavedAnswers([says("Yes.")])
        let bad = conversation(odd, service: .openAI(AssistantKey("sk-a\r\nHost: b")))
        #expect(
            await Self.problem(bad, "A", song) == .keyRefused)
        #expect(await odd.requests.isEmpty)
    }

    @Test func onlyThisMacIsThisMac() throws {
        for (text, url) in [
            ("http://localhost:1234", "http://localhost:1234/v1"),
            ("http://localhost:1234/v1/", "http://localhost:1234/v1"),
            ("localhost:11434", "http://localhost:11434/v1"),
            ("http://127.0.0.1:8080", "http://127.0.0.1:8080/v1"),
            ("http://[::1]:1234", "http://[::1]:1234/v1"),
            (" http://LOCALHOST:1234 ", "http://localhost:1234/v1"),
        ] {
            #expect(try LocalAddress(text).url.absoluteString == url)
        }
        for text in [
            "http://192.168.1.4:1234", "http://example.com", "https://api.openai.com/v1",
            "http://localhost.example.com:1234", "http://localhost@example.com",
            "http://example.com#localhost", "http://127.0.0.1.example.com", "http://0.0.0.0:1234",
            "file:///localhost", "http://", "", "http://127.0.0.2:1234", "ftp://localhost",
            "http://me:pw@localhost:1234", "http://localhost:1234?x=http://example.com",
        ] {
            #expect(throws: AssistantProblem.notThisMac, "\(text)") { try LocalAddress(text) }
        }
        #expect(LocalAddress.lmStudio.url.absoluteString == "http://localhost:1234/v1")
        #expect(
            AssistantProblem.notThisMac.message
                == "This has to be an address on this Mac, such as http://localhost:1234.")
    }

    /// Neither the song nor the key follows a server that points elsewhere.
    @Test func redirectsAreNotFollowed() async throws {
        let connection = OnlineConnection(to: .thisMac(.lmStudio))
        let url = try #require(URL(string: "http://localhost:1234/v1"))
        let answer = try #require(
            HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil, headerFields: nil))
        let task = URLSession.shared.dataTask(with: url)
        let next = await connection.urlSession(
            .shared, task: task, willPerformHTTPRedirection: answer,
            newRequest: URLRequest(url: try #require(URL(string: "http://example.com"))))
        #expect(next == nil)
    }

    // MARK: The code itself

    @Test func onlyOneFileKnowsTheFormat() throws {
        let names = [
            "function_call", "input_text", "input_tokens", "prompt_cache", "max_output_tokens",
            "cached_tokens", "insufficient_quota", "encrypted_content", "\"developer\"",
            "Bearer", "api.openai.com", "/responses",
        ]
        let folder = RepoFiles.root.appending(path: "Packages/TabKit/Sources")
        let files = try #require(
            FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
        var found: Set<String> = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for name in names where text.contains(name) {
                #expect(file.lastPathComponent == "OpenAIFormat.swift", "\(name) in \(file)")
                found.insert(name)
            }
        }
        #expect(found.count == names.count)
        let package = String(
            decoding: try RepoFiles.data("Packages/TabKit/Package.swift"), as: UTF8.self)
        #expect(!package.contains(".package("))
    }

    // MARK: Bars and settings (S9.9)

    /// Changes outside the track's notes are offered like any other, and undone by Discard.
    @Test func barsAndSettingsCanBeProposed() async throws {
        let song = try softSpot()
        let commands = [
            #"{"op": "copy_bars", "from_bar": 1, "to_bar": 8, "value": "9"}"#,
            #"{"op": "set_section", "from_bar": 9, "value": "Intro again"}"#,
            #"{"op": "set_tempo", "from_bar": 9, "to_bar": 16, "value": "96"}"#,
            #"{"op": "set_capo", "from_bar": 1, "value": "2"}"#,
        ].joined(separator: ", ")
        let saved = SavedAnswers([edits(commands), says("The intro comes twice."), says("Yes.")])
        let talk = conversation(saved)
        let reply = try await talk.ask("Play the intro twice", about: .wholeSong, song: song)
        let proposal = try #require(reply.proposal)
        #expect(proposal.after.measureHeaders.count == 97)
        #expect(proposal.changes.words.contains("Bars 9–16 added"), "\(proposal.changes.words)")
        #expect(proposal.changes.words.contains("Capo: 4 → 2"))
        await talk.decide(.kept)
        let next = try await talk.ask("Is it longer?", about: .wholeSong, song: proposal.after)
        #expect(next.said == "Yes." && next.proposal == nil)
    }
}
