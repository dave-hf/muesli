import AppKit
import ApplicationServices
import Foundation

/// Reads the meeting's own title from the meeting app's windows (Teams, Zoom,
/// Webex, or a browser tab running Google Meet / Teams web) via Accessibility.
enum MeetingWindowTitleReader {
    /// App-name suffixes the meeting apps append to window titles.
    private static let suffixes = [
        "| Microsoft Teams", "- Microsoft Teams", "– Microsoft Teams",
        "| Microsoft Teams (work or school)", "| Microsoft Teams (free)",
        "- Zoom", "- Webex", "| Webex",
        "- Google Chrome", "— Google Chrome", "- Arc", "- Microsoft Edge", "- Brave", "— Safari", "- Safari",
        "- Google Meet",
    ]
    private static let prefixes = ["Meet - ", "Meet – ", "Meet — "]
    /// Titles that name the app or one of its sections rather than a meeting.
    private static let genericTitles: Set<String> = [
        "", "meeting", "meetings", "microsoft teams", "teams", "zoom", "zoom meeting", "zoom workplace",
        "zoom webinar", "webex", "facetime", "slack", "google meet", "meet", "calendar", "chat", "activity",
        "calls", "people", "apps", "onedrive", "copilot", "communities", "home", "new tab", "untitled",
        "meeting compact view", "sharing control bar", "screen sharing", "notification", "whatsapp",
    ]
    private static let sectionPrefixes = ["chat |", "activity |", "calendar |", "teams |", "calls |",
                                          "onedrive |", "apps |", "copilot |", "people |", "communities |"]
    /// Meet codes such as "abc-defg-hij" are not titles.
    private static let meetCode = try? NSRegularExpression(pattern: "^[a-z]{3}-[a-z]{4}-[a-z]{3}$")

    /// The best meeting title found in the windows of the first running app among `bundleIDs`.
    @MainActor
    static func meetingTitle(bundleIDs: [String]) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        for bundleID in bundleIDs {
            // In browsers only meeting tabs count (Meet / Teams web), never arbitrary pages.
            let isBrowser = MeetingDetector.browserApps[bundleID] != nil
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
                var titles = windowTitles(pid: app.processIdentifier)
                if isBrowser { titles = titles.filter(hasMeetingMarker) }
                if let title = bestTitle(in: titles) { return title }
            }
        }
        return nil
    }

    static func windowTitles(pid: pid_t) -> [String] {
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.5)
        var windowsValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsValue) == .success,
              let windows = windowsValue as? [AXUIElement] else { return [] }
        return windows.compactMap { window in
            var titleValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleValue) == .success else { return nil }
            return titleValue as? String
        }
    }

    static func hasMeetingMarker(_ raw: String) -> Bool {
        prefixes.contains { raw.hasPrefix($0) } || raw.contains("Microsoft Teams") || raw.contains("Google Meet")
            || raw.contains("Zoom Meeting") || raw.contains("Webex")
    }

    /// Picks the first window title that names a meeting, after removing app suffixes.
    static func bestTitle(in rawTitles: [String]) -> String? {
        for raw in rawTitles {
            if let cleaned = clean(raw) { return cleaned }
        }
        return nil
    }

    private static func looksLikeEmail(_ segment: String) -> Bool {
        segment.range(of: #"^\s*[^\s@|]+@[^\s@|]+\.[A-Za-z]{2,}\s*$"#, options: .regularExpression) != nil
    }

    static func clean(_ raw: String) -> String? {
        var title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Browser titles may carry several suffixes ("Meet - x - Google Chrome - Profile").
        var changed = true
        while changed {
            changed = false
            for suffix in suffixes where title.hasSuffix(suffix) {
                title = String(title.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                changed = true
            }
        }
        // New Teams titles read "Meeting | Organization | account@company.com" (sometimes
        // followed by "| Microsoft Teams"): keep only the meeting name.
        let segments = title.components(separatedBy: " | ")
        if segments.count > 1,
           raw.contains("Microsoft Teams") || segments.dropFirst().contains(where: Self.looksLikeEmail) {
            title = segments[0].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for prefix in prefixes where title.hasPrefix(prefix) {
            title = String(title.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let lowered = title.lowercased()
        if genericTitles.contains(lowered) { return nil }
        if sectionPrefixes.contains(where: { lowered.hasPrefix($0) }) { return nil }
        if let meetCode, meetCode.firstMatch(in: lowered, range: NSRange(lowered.startIndex..., in: lowered)) != nil {
            return nil
        }
        // Raw browser pages are not meetings unless they came through a meeting-app suffix/prefix.
        guard title.count >= 3, title.count <= 120 else { return nil }
        return title
    }
}
