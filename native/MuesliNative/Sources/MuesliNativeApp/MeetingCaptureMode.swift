import Foundation

/// What a meeting recording captures. Audio (mic + call audio, transcribed) is
/// always recorded; `audioAndScreen` also starts a screen/window video recording
/// as soon as the meeting is live.
enum MeetingCaptureMode: String, Codable, CaseIterable, Sendable {
    case audio
    case audioAndScreen = "audio_and_screen"

    var label: String {
        switch self {
        case .audio: return "Audio only"
        case .audioAndScreen: return "Audio + Screen"
        }
    }

    /// Short label for notification buttons.
    var buttonLabel: String {
        switch self {
        case .audio: return "Record Audio"
        case .audioAndScreen: return "Record + Screen"
        }
    }

    var other: MeetingCaptureMode {
        self == .audio ? .audioAndScreen : .audio
    }
}
