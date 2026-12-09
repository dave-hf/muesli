import Foundation

/// Title-based auto-filing: one rule per line, `keyword = Folder name`
/// (`=>`, `->` and `→` also work). Lines starting with `#` are comments.
/// The first rule whose keyword appears in the meeting title wins
/// (case- and accent-insensitive).
struct MeetingFolderRule: Equatable {
    let keyword: String
    let folderName: String
}

enum MeetingFolderRules {
    private static let separators = ["=>", "->", "→", "="]

    static func parse(_ text: String) -> [MeetingFolderRule] {
        text.split(whereSeparator: \.isNewline).compactMap { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            for separator in separators {
                guard let range = line.range(of: separator) else { continue }
                let keyword = line[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                let folder = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
                guard !keyword.isEmpty, !folder.isEmpty else { return nil }
                return MeetingFolderRule(keyword: keyword, folderName: folder)
            }
            return nil
        }
    }

    static func folderName(forTitle title: String, rules: [MeetingFolderRule]) -> String? {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return rules.first { title.range(of: $0.keyword, options: options) != nil }?.folderName
    }
}
