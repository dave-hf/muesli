import Foundation
import MuesliCore

/// Exports a meeting as a page in a Notion database through the public Notion API.
///
/// The page gets: title, date (start → end), a category (the meeting's Muesli
/// folder) and a short summary as properties, when the database has matching
/// properties; then your notes, the AI notes and the transcript (in a toggle) as
/// page content. Property names are discovered from the database schema, so it
/// works with any database that has a title column.
enum MeetingNotionExporter {
    static let apiVersion = "2022-06-28"
    private static let apiBase = URL(string: "https://api.notion.com/v1/")!
    private static let maxTextLength = 1900
    private static let maxBlocksPerRequest = 100

    struct ExportError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    struct Result {
        let pageURL: URL?
    }

    /// Accepts a raw ID (with or without dashes) or any Notion URL that contains one.
    static func databaseID(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let beforeQuery = trimmed.split(separator: "?", maxSplits: 1).first.map(String.init) ?? trimmed
        let compact = beforeQuery.replacingOccurrences(of: "-", with: "")
        guard let regex = try? NSRegularExpression(pattern: "[0-9a-fA-F]{32}") else { return nil }
        let range = NSRange(compact.startIndex..., in: compact)
        let matches = regex.matches(in: compact, range: range)
        guard let last = matches.last, let matchRange = Range(last.range, in: compact) else { return nil }
        return String(compact[matchRange]).lowercased()
    }

    static func export(
        meeting: MeetingRecord,
        folderName: String?,
        token: String,
        databaseInput: String,
        session: URLSession = .shared
    ) async throws -> Result {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw ExportError(message: "Add your Notion integration token in Settings → Meetings → Notion.")
        }
        guard let databaseID = databaseID(from: databaseInput) else {
            throw ExportError(message: "Add the Notion database link in Settings → Meetings → Notion.")
        }

        let schema = try await request("databases/\(databaseID)", method: "GET", body: nil, token: token, session: session)
        guard let properties = schema["properties"] as? [String: [String: Any]] else {
            throw ExportError(message: "Notion returned an unexpected database schema.")
        }
        let pageProperties = buildProperties(meeting: meeting, folderName: folderName, schema: properties)
        let blocks = buildBlocks(meeting: meeting)

        // Top-level blocks go in batches of 100; the transcript toggle's children are appended after.
        let firstBatch = Array(blocks.top.prefix(maxBlocksPerRequest))
        let created = try await request("pages", method: "POST", body: [
            "parent": ["database_id": databaseID],
            "properties": pageProperties,
            "children": firstBatch,
        ], token: token, session: session)
        guard let pageID = created["id"] as? String else {
            throw ExportError(message: "Notion did not return the new page.")
        }
        var remaining = Array(blocks.top.dropFirst(maxBlocksPerRequest))
        while !remaining.isEmpty {
            let batch = Array(remaining.prefix(maxBlocksPerRequest))
            remaining.removeFirst(batch.count)
            _ = try await request("blocks/\(pageID)/children", method: "PATCH", body: ["children": batch], token: token, session: session)
        }

        if !blocks.transcript.isEmpty {
            let toggle = try await request("blocks/\(pageID)/children", method: "PATCH", body: [
                "children": [[
                    "object": "block",
                    "type": "toggle",
                    "toggle": ["rich_text": richText("Transcript")],
                ]],
            ], token: token, session: session)
            if let results = toggle["results"] as? [[String: Any]], let toggleID = results.first?["id"] as? String {
                var lines = blocks.transcript
                while !lines.isEmpty {
                    let batch = Array(lines.prefix(maxBlocksPerRequest))
                    lines.removeFirst(batch.count)
                    _ = try await request("blocks/\(toggleID)/children", method: "PATCH", body: ["children": batch], token: token, session: session)
                }
            }
        }
        return Result(pageURL: (created["url"] as? String).flatMap(URL.init(string:)))
    }

    // MARK: - Properties

    static func buildProperties(meeting: MeetingRecord, folderName: String?, schema: [String: [String: Any]]) -> [String: Any] {
        var result: [String: Any] = [:]
        func named(_ type: String, preferring names: [String]) -> String? {
            let ofType = schema.filter { ($0.value["type"] as? String) == type }.map(\.key)
            for name in names {
                if let match = ofType.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { return match }
            }
            return names.isEmpty ? ofType.sorted().first : nil
        }
        if let titleKey = named("title", preferring: []) {
            result[titleKey] = ["title": richText(meeting.title.isEmpty ? "Meeting" : meeting.title)]
        }
        if let dateKey = named("date", preferring: ["Date", "Fecha", "When", "Meeting date"]) ?? named("date", preferring: []),
           let start = parseDate(meeting.startTime) {
            var date: [String: Any] = ["start": iso8601(start)]
            if meeting.durationSeconds >= 60 {
                date["end"] = iso8601(start.addingTimeInterval(meeting.durationSeconds))
            }
            result[dateKey] = ["date": date]
        }
        if let folderName, !folderName.isEmpty {
            let optionName = folderName.replacingOccurrences(of: ",", with: " ")
            if let key = named("multi_select", preferring: ["Category", "Categories", "Client", "Project", "Tags", "Folder"]) {
                result[key] = ["multi_select": [["name": optionName]]]
            } else if let key = named("select", preferring: ["Category", "Client", "Project", "Folder"]) {
                result[key] = ["select": ["name": optionName]]
            }
        }
        if let summaryKey = named("rich_text", preferring: ["Summary", "Resumen", "TL;DR"]) {
            let summary = shortSummary(meeting.formattedNotes)
            if !summary.isEmpty { result[summaryKey] = ["rich_text": richText(summary)] }
        }
        return result
    }

    /// First meaningful lines of the AI notes, without markdown syntax.
    static func shortSummary(_ notes: String, limit: Int = 400) -> String {
        var collected: [String] = []
        for rawLine in notes.split(whereSeparator: \.isNewline) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") || line.isEmpty || line == "---" { continue }
            for marker in ["- [ ] ", "- [x] ", "- ", "* ", "> "] where line.hasPrefix(marker) {
                line = String(line.dropFirst(marker.count))
            }
            line = line.replacingOccurrences(of: "**", with: "")
            collected.append(line)
            if collected.joined(separator: " ").count >= limit { break }
        }
        let joined = collected.joined(separator: " ")
        return joined.count > limit ? String(joined.prefix(limit - 1)) + "…" : joined
    }

    // MARK: - Blocks

    static func buildBlocks(meeting: MeetingRecord) -> (top: [[String: Any]], transcript: [[String: Any]]) {
        var top: [[String: Any]] = []
        let manual = meeting.manualNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty {
            top.append(block("heading_2", text: "Your notes"))
            top += markdownBlocks(manual)
        }
        let notes = meeting.formattedNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty {
            if !manual.isEmpty { top.append(["object": "block", "type": "divider", "divider": [:] as [String: Any]]) }
            top += markdownBlocks(notes)
        }
        let transcript = meeting.rawTranscript
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .flatMap { chunked($0) }
            .map { block("paragraph", text: $0, parseInline: false) }
        return (top, transcript)
    }

    /// Minimal Markdown → Notion blocks: headings, bullets, numbered items, to-dos,
    /// quotes, dividers and paragraphs, with **bold** inline.
    static func markdownBlocks(_ markdown: String) -> [[String: Any]] {
        var blocks: [[String: Any]] = []
        for rawLine in markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line == "---" || line == "***" {
                blocks.append(["object": "block", "type": "divider", "divider": [:] as [String: Any]])
            } else if line.hasPrefix("### ") {
                blocks.append(block("heading_3", text: String(line.dropFirst(4))))
            } else if line.hasPrefix("## ") {
                blocks.append(block("heading_2", text: String(line.dropFirst(3))))
            } else if line.hasPrefix("# ") {
                blocks.append(block("heading_1", text: String(line.dropFirst(2))))
            } else if line.hasPrefix("- [ ] ") || line.hasPrefix("- [x] ") || line.hasPrefix("- [X] ") {
                var item = block("to_do", text: String(line.dropFirst(6)))
                if var body = item["to_do"] as? [String: Any] {
                    body["checked"] = !line.hasPrefix("- [ ] ")
                    item["to_do"] = body
                }
                blocks.append(item)
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                blocks.append(block("bulleted_list_item", text: String(line.dropFirst(2))))
            } else if let range = line.range(of: #"^\d+[.)] "#, options: .regularExpression) {
                blocks.append(block("numbered_list_item", text: String(line[range.upperBound...])))
            } else if line.hasPrefix("> ") {
                blocks.append(block("quote", text: String(line.dropFirst(2))))
            } else {
                blocks += chunked(line).map { block("paragraph", text: $0) }
            }
        }
        return blocks
    }

    static func block(_ type: String, text: String, parseInline: Bool = true) -> [String: Any] {
        let content = parseInline ? inlineRichText(text) : richText(text)
        return ["object": "block", "type": type, type: ["rich_text": content]]
    }

    static func richText(_ text: String) -> [[String: Any]] {
        chunked(text).map { ["type": "text", "text": ["content": $0]] }
    }

    /// Splits on `**` so alternating segments are bold.
    static func inlineRichText(_ text: String) -> [[String: Any]] {
        let parts = text.components(separatedBy: "**")
        guard parts.count >= 3 else { return richText(text) }
        var result: [[String: Any]] = []
        for (index, part) in parts.enumerated() where !part.isEmpty {
            let bold = index % 2 == 1
            for chunk in chunked(part) {
                var item: [String: Any] = ["type": "text", "text": ["content": chunk]]
                if bold { item["annotations"] = ["bold": true] }
                result.append(item)
            }
        }
        return Array(result.prefix(100))
    }

    static func chunked(_ text: String) -> [String] {
        guard text.count > maxTextLength else { return [text] }
        var chunks: [String] = []
        var remaining = Substring(text)
        while !remaining.isEmpty {
            chunks.append(String(remaining.prefix(maxTextLength)))
            remaining = remaining.dropFirst(maxTextLength)
        }
        return chunks
    }

    // MARK: - HTTP

    private static func request(
        _ path: String, method: String, body: [String: Any]?, token: String, session: URLSession
    ) async throws -> [String: Any] {
        var request = URLRequest(url: apiBase.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(apiVersion, forHTTPHeaderField: "Notion-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await session.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let detail = json["message"] as? String ?? "HTTP \(status)"
            if status == 401 {
                throw ExportError(message: "Notion rejected the token. Check the integration token in Settings.")
            }
            if status == 404 {
                throw ExportError(message: "Notion can't find that database. Open it in Notion → ••• → Connections and add your integration.")
            }
            throw ExportError(message: "Notion export failed: \(detail)")
        }
        return json
    }

    private static func parseDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: value) { return date }
        let sqlite = DateFormatter()
        sqlite.locale = Locale(identifier: "en_US_POSIX")
        sqlite.timeZone = TimeZone(identifier: "UTC")
        sqlite.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return sqlite.date(from: value)
    }

    private static func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        return formatter.string(from: date)
    }
}
