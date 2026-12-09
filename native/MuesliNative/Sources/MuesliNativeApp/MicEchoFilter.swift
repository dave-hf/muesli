import Foundation

/// Drops "You" (mic) turns that are only call audio picked up by the mic from the
/// speakers: turns whose words already appear in the call-audio (system) transcript
/// at the same moment.
///
/// The live echo canceller normally removes that audio, but when it misses (for
/// example while it can't line the mic up with the call audio) the transcript shows
/// the presenter twice: once as a speaker and once, garbled, as "You".
///
/// Deleting a real local turn can't be undone, so this stays conservative:
/// - a turn must mostly repeat words the call audio has within a few seconds;
/// - the call audio must hold at least as many words in that span (it was talking);
/// - short turns (1–3 words, e.g. "yeah", "exactly") are only dropped inside a run
///   of other echo turns, so an isolated reply is kept.
enum MicEchoFilter {
    /// Seconds of call audio around a mic turn that count as "the same moment".
    static let windowSeconds: Double = 4
    /// Share of a mic turn's words that must appear in that call audio.
    static let minimumContainment: Double = 0.6
    /// Turns with fewer words than this need neighbouring echo turns to be dropped.
    static let shortTurnWordCount = 4
    /// How close (seconds) other echo turns must be to confirm a short one.
    static let runRadiusSeconds: Double = 15
    static let minimumRunNeighbours = 2

    struct Result {
        let micSegments: [SpeechSegment]
        let removedCount: Int
        let removedWordCount: Int
    }

    static func filter(micSegments: [SpeechSegment], systemSegments: [SpeechSegment]) -> Result {
        guard !micSegments.isEmpty, !systemSegments.isEmpty else {
            return Result(micSegments: micSegments, removedCount: 0, removedWordCount: 0)
        }
        let systemWords = systemSegments.map { (segment: $0, words: words(in: $0.text)) }

        let micWords = micSegments.map { words(in: $0.text) }
        let isCandidate: [Bool] = micSegments.indices.map { index in
            let tokens = micWords[index]
            guard !tokens.isEmpty else { return false }
            let segment = micSegments[index]
            let lower = segment.start - windowSeconds
            let upper = segment.end + windowSeconds
            var nearbyWords: [String] = []
            for entry in systemWords where entry.segment.end >= lower && entry.segment.start <= upper {
                nearbyWords.append(contentsOf: entry.words)
            }
            guard nearbyWords.count >= tokens.count else { return false }
            let nearby = Set(nearbyWords)
            // Judge by content words when the turn has enough of them: filler such as
            // "yeah", "you", "like" is in almost any call audio and would match anything.
            let content = contentWords(tokens)
            let judged = content.count >= 2 ? content : tokens
            let contained = judged.filter { nearby.contains($0) }.count
            return Double(contained) / Double(judged.count) >= minimumContainment
        }

        var kept: [SpeechSegment] = []
        var removedCount = 0
        var removedWords = 0
        for index in micSegments.indices {
            let segment = micSegments[index]
            var isEcho = isCandidate[index]
            if isEcho, micWords[index].count < shortTurnWordCount {
                let neighbours = micSegments.indices.filter { other in
                    other != index && isCandidate[other]
                        && abs(micSegments[other].start - segment.start) <= runRadiusSeconds
                }.count
                isEcho = neighbours >= minimumRunNeighbours
            }
            if isEcho {
                removedCount += 1
                removedWords += micWords[index].count
            } else {
                kept.append(segment)
            }
        }
        return Result(micSegments: kept, removedCount: removedCount, removedWordCount: removedWords)
    }

    /// Words that carry meaning: 3+ letters (or any number) and not common filler.
    static func contentWords(_ words: [String]) -> [String] {
        words.filter { word in
            (word.count >= 3 || word.allSatisfy(\.isNumber)) && !fillerWords.contains(word)
        }
    }

    private static let fillerWords: Set<String> = [
        // English
        "the", "and", "but", "you", "your", "yes", "yeah", "yep", "okay", "like", "just", "that",
        "this", "these", "those", "there", "then", "what", "with", "for", "are", "was", "were",
        "have", "has", "had", "not", "can", "will", "would", "could", "should", "all", "any",
        "our", "out", "its", "they", "them", "their", "she", "her", "him", "his",
        "who", "how", "why", "when", "where", "which", "from", "into", "about", "really",
        "right", "well", "know", "mean", "think", "going", "get", "got", "one", "some",
        "because", "also", "very", "too", "here", "now", "something",
        // Spanish
        "que", "los", "las", "una", "uno", "por", "para", "con", "del", "pero", "como",
        "esto", "esta", "este", "eso", "ese", "esa", "muy", "mas", "bien", "vale", "pues",
        "entonces", "bueno", "sea", "porque", "cuando", "donde", "hay", "tambien",
    ]

    /// Lowercased words without punctuation or accents; numbers kept.
    static func words(in text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }
}
