import Testing
import Foundation
import MuesliCore
@testable import MuesliNativeApp

@Suite("MeetingFolderRules")
struct MeetingFolderRulesTests {
    @Test func parsesSeparatorsAndSkipsComments() {
        let rules = MeetingFolderRules.parse("""
        # comment
        Learner pod = Learnlight
        Kon => Legalista
        VidiHire -> VidiHire
        Weekly → Internal

        broken line
        = missing keyword
        """)
        #expect(rules == [
            MeetingFolderRule(keyword: "Learner pod", folderName: "Learnlight"),
            MeetingFolderRule(keyword: "Kon", folderName: "Legalista"),
            MeetingFolderRule(keyword: "VidiHire", folderName: "VidiHire"),
            MeetingFolderRule(keyword: "Weekly", folderName: "Internal"),
        ])
    }

    @Test func firstMatchWinsCaseAndAccentInsensitive() {
        let rules = MeetingFolderRules.parse("learner POD = Learnlight\nreunion = Spanish\npod = Other")
        #expect(MeetingFolderRules.folderName(forTitle: "Learner Pod weekly", rules: rules) == "Learnlight")
        #expect(MeetingFolderRules.folderName(forTitle: "Reunión semanal", rules: rules) == "Spanish")
        #expect(MeetingFolderRules.folderName(forTitle: "Something else", rules: rules) == nil)
    }
}

@Suite("MeetingWindowTitleReader")
struct MeetingWindowTitleReaderTests {
    @Test func stripsAppSuffixesAndPrefixes() {
        #expect(MeetingWindowTitleReader.clean("Learner pod weekly | Microsoft Teams") == "Learner pod weekly")
        #expect(MeetingWindowTitleReader.clean("Meet - Kon sync - Google Chrome") == "Kon sync")
        #expect(MeetingWindowTitleReader.clean("Design review - Zoom") == "Design review")
        #expect(MeetingWindowTitleReader.clean(
            "Learner pod - Retrospective | Learnlight | someone@example.com | Microsoft Teams") == "Learner pod - Retrospective")
        #expect(MeetingWindowTitleReader.clean(
            "Product Roadmap Review | Learnlight | someone@example.com") == "Product Roadmap Review")
        #expect(MeetingWindowTitleReader.clean("Q3 plan | Budget review") == "Q3 plan | Budget review")
    }

    @Test func rejectsGenericAndSectionTitles() {
        #expect(MeetingWindowTitleReader.clean("Microsoft Teams") == nil)
        #expect(MeetingWindowTitleReader.clean("Zoom Meeting") == nil)
        #expect(MeetingWindowTitleReader.clean("Chat | Ana López | Microsoft Teams") == nil)
        #expect(MeetingWindowTitleReader.clean("Meet - abc-defg-hij - Google Chrome") == nil)
        #expect(MeetingWindowTitleReader.bestTitle(in: ["Calendar | Microsoft Teams", "Kon weekly | Microsoft Teams"]) == "Kon weekly")
    }

    @Test func browserTitlesNeedAMeetingMarker() {
        #expect(MeetingWindowTitleReader.hasMeetingMarker("Meet - Kon sync - Google Chrome"))
        #expect(!MeetingWindowTitleReader.hasMeetingMarker("GitHub - Google Chrome"))
    }

    @Test func genericMeetingTitles() {
        #expect(MuesliController.isGenericMeetingTitle("Meeting"))
        #expect(MuesliController.isGenericMeetingTitle("Teams"))
        #expect(!MuesliController.isGenericMeetingTitle("Learner pod weekly"))
    }
}

@Suite("MeetingNotionExporter")
struct MeetingNotionExporterTests {
    @Test func extractsDatabaseIDFromLinks() {
        #expect(MeetingNotionExporter.databaseID(from: "https://app.notion.com/p/37d4a27eb56e805c97afe44112acec67?v=37d4a27eb56e80028743000cb69f5a75")
            == "37d4a27eb56e805c97afe44112acec67")
        #expect(MeetingNotionExporter.databaseID(from: "https://www.notion.so/ws/Meeting-Notes-37d4a27eb56e805c97afe44112acec67")
            == "37d4a27eb56e805c97afe44112acec67")
        #expect(MeetingNotionExporter.databaseID(from: "37d4a27e-b56e-805c-97af-e44112acec67") == "37d4a27eb56e805c97afe44112acec67")
        #expect(MeetingNotionExporter.databaseID(from: "not a link") == nil)
    }

    @Test func convertsMarkdownToBlocks() {
        let blocks = MeetingNotionExporter.markdownBlocks("""
        ## Decisions
        - Ship **Friday**
        - [ ] Send recap
        1. First
        ---
        Plain paragraph
        """)
        #expect(blocks.map { $0["type"] as? String } == [
            "heading_2", "bulleted_list_item", "to_do", "numbered_list_item", "divider", "paragraph",
        ])
        let bullet = blocks[1]["bulleted_list_item"] as? [String: Any]
        let richText = bullet?["rich_text"] as? [[String: Any]]
        #expect(richText?.count == 2)
        #expect((richText?[1]["annotations"] as? [String: Bool])?["bold"] == true)
    }

    @Test func mapsPropertiesFromSchema() {
        let schema: [String: [String: Any]] = [
            "Meeting name": ["type": "title"],
            "Date": ["type": "date"],
            "Category": ["type": "multi_select"],
            "Summary": ["type": "rich_text"],
            "Attendees": ["type": "people"],
        ]
        let properties = MeetingNotionExporter.buildProperties(
            meeting: makeMeeting(), folderName: "Learnlight", schema: schema)
        #expect(Set(properties.keys) == ["Meeting name", "Date", "Category", "Summary"])
        let category = (properties["Category"] as? [String: Any])?["multi_select"] as? [[String: String]]
        #expect(category?.first?["name"] == "Learnlight")
        let date = (properties["Date"] as? [String: Any])?["date"] as? [String: String]
        #expect(date?["end"] != nil)
    }

    @Test func longTextIsChunkedUnderNotionLimit() {
        let chunks = MeetingNotionExporter.chunked(String(repeating: "a", count: 4000))
        #expect(chunks.count == 3)
        #expect(chunks.allSatisfy { $0.count <= 2000 })
    }

    private func makeMeeting() -> MeetingRecord {
        let json = """
        {"id": 1, "title": "Learner pod weekly", "startTime": "2026-12-09T11:32:13Z", "durationSeconds": 1800,
         "rawTranscript": "You: hello", "formattedNotes": "## Summary\\n- We agreed to ship", "wordCount": 2,
         "status": "completed", "manualNotes": "", "source": "meeting"}
        """
        return try! JSONDecoder().decode(MeetingRecord.self, from: Data(json.utf8))
    }
}

@Suite("Meeting window choice for Audio + Screen")
struct MeetingWindowChoiceTests {
    private let chat = (title: Optional("Chat | Learner pod - Daily | Learnlight | someone@example.com | Microsoft Teams"),
                        area: CGFloat(1600 * 1000))
    private let meeting = (title: Optional("Learner pod - Daily | Learnlight | someone@example.com"),
                           area: CGFloat(900 * 600))

    @Test("The meeting window beats the larger chat window that shows the meeting's chat")
    func meetingBeatsChat() {
        #expect(VisualMemoryController.bestMeetingWindowIndex([chat, meeting], expectedTitle: "Learner pod - Daily") == 1)
        #expect(VisualMemoryController.bestMeetingWindowIndex([chat, meeting], expectedTitle: nil) == 1)
    }

    @Test("A window titled like this meeting beats another meeting-like window")
    func expectedTitleWins() {
        let other = (title: Optional("Kon Kruglyak | Learnlight | someone@example.com"), area: CGFloat(1200 * 900))
        #expect(VisualMemoryController.bestMeetingWindowIndex([other, meeting], expectedTitle: "Learner pod - Daily") == 1)
    }

    @Test("Without a meeting window, the compact view or else the largest window is used")
    func fallsBackToLargest() {
        let activity = (title: Optional("Activity | Learnlight | someone@example.com | Microsoft Teams"), area: CGFloat(800 * 600))
        let compact = (title: Optional("Meeting compact view"), area: CGFloat(300 * 200))
        // Teams' mini meeting window still shows the call, so it beats chat.
        #expect(VisualMemoryController.bestMeetingWindowIndex([compact, chat, activity], expectedTitle: nil) == 0)
        // Only section windows: take the largest, as before.
        #expect(VisualMemoryController.bestMeetingWindowIndex([activity, chat], expectedTitle: nil) == 1)
        #expect(VisualMemoryController.bestMeetingWindowIndex([], expectedTitle: nil) == nil)
    }

    @Test("Zoom meeting windows still win over the Zoom home window")
    func zoom() {
        let home = (title: Optional("Zoom Workplace"), area: CGFloat(1200 * 800))
        let call = (title: Optional("Zoom Meeting"), area: CGFloat(1000 * 700))
        #expect(VisualMemoryController.bestMeetingWindowIndex([home, call], expectedTitle: nil) == 1)
    }
}

@Suite("Record window preview in the meeting pop-up")
struct MeetingWindowPreviewTests {
    @Test("The preview names the app above the window title, without the Teams suffix")
    func labels() {
        let teams = MeetingWindowPreviewView.labels(appName: "Microsoft Teams",
                                                   windowTitle: "Chat | Learner pod - Daily | Microsoft Teams")
        #expect(teams.heading == "Will record · Microsoft Teams")
        #expect(teams.title == "Chat | Learner pod - Daily")
        #expect(MeetingWindowPreviewView.labels(appName: nil, windowTitle: "  ").title == "Untitled window")
        #expect(MeetingWindowPreviewView.labels(appName: "", windowTitle: nil).heading == "Will record · Window")
    }

    @Test("Change window menu items name the app and window and stay short")
    func menuTitles() {
        #expect(MeetingWindowPreviewView.menuTitle(appName: "Zoom", windowTitle: "Zoom Meeting") == "Zoom — Zoom Meeting")
        #expect(MeetingWindowPreviewView.menuTitle(appName: "Safari", windowTitle: "") == "Safari")
        let long = MeetingWindowPreviewView.menuTitle(appName: "Microsoft Teams", windowTitle: String(repeating: "x", count: 120))
        #expect(long.count == 70)
        #expect(long.hasSuffix("…"))
    }
}
