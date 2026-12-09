import Testing
@testable import MuesliNativeApp

@Suite("Mic echo filter")
struct MicEchoFilterTests {
    private func seg(_ start: Double, _ end: Double, _ text: String) -> SpeechSegment {
        SpeechSegment(start: start, end: end, text: text)
    }

    private let presenter = [
        SpeechSegment(start: 0, end: 10, text: "We have twenty people who aren't able to join today, so we'll share the recording."),
        SpeechSegment(start: 10, end: 20, text: "The avatar conversations last just under three minutes, with a cap of five."),
    ]

    @Test("A run of short echo fragments is removed")
    func removesEchoRun() {
        let mic = [
            seg(1, 2, "twenty people"),
            seg(3, 4, "aren't able"),
            seg(5, 6, "join today"),
            seg(11, 12, "avatar conversations"),
        ]
        let result = MicEchoFilter.filter(micSegments: mic, systemSegments: presenter)
        #expect(result.micSegments.isEmpty)
        #expect(result.removedCount == 4)
        #expect(result.removedWordCount == 9) // "aren't" counts as two words
    }

    @Test("A longer echoed turn is removed on its own")
    func removesLongEchoTurn() {
        let mic = [seg(12, 16, "conversations last just under three minutes")]
        #expect(MicEchoFilter.filter(micSegments: mic, systemSegments: presenter).micSegments.isEmpty)
    }

    @Test("An isolated short reply that happens to share words is kept")
    func keepsIsolatedShortReply() {
        let mic = [seg(8, 9, "the recording")]
        let result = MicEchoFilter.filter(micSegments: mic, systemSegments: presenter)
        #expect(result.micSegments.count == 1)
    }

    @Test("Real local speech is kept")
    func keepsOwnSpeech() {
        let mic = [
            seg(21, 30, "Could the gamification piece launch before the pilot, or is that later?"),
            seg(31, 33, "Sounds good, thanks"),
        ]
        let result = MicEchoFilter.filter(micSegments: mic, systemSegments: presenter)
        #expect(result.micSegments.count == 2)
        #expect(result.removedCount == 0)
    }

    @Test("A turn that partly quotes the call is kept")
    func keepsPartialQuote() {
        let mic = [seg(21, 26, "so three minutes feels short for our advanced learners")]
        #expect(MicEchoFilter.filter(micSegments: mic, systemSegments: presenter).micSegments.count == 1)
    }

    @Test("Nothing is removed when the call is silent at that moment")
    func keepsWhenCallSilent() {
        let mic = [seg(40, 44, "we have twenty people who aren't able to join today")]
        #expect(MicEchoFilter.filter(micSegments: mic, systemSegments: presenter).micSegments.count == 1)
    }

    @Test("A reply made of common words plus new content is kept")
    func keepsReplyWithFillerOverlap() {
        let call = [seg(0, 8, "Yeah, do you know if, like, you can create something like that on these platforms?")]
        let mic = [
            seg(8, 10, "Yeah, you mean like I walk through it"),
            seg(11, 12, "yeah"),
            seg(13, 14, "like that"),
        ]
        #expect(MicEchoFilter.filter(micSegments: mic, systemSegments: call).micSegments.count == 3)
    }

    @Test("Words ignore case, punctuation and accents")
    func wordNormalisation() {
        #expect(MicEchoFilter.words(in: "¿Qué tal? It's 2027!") == ["que", "tal", "it", "s", "2027"])
    }
}
