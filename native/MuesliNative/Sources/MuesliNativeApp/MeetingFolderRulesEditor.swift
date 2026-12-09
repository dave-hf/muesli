import SwiftUI

/// Settings editor for title → folder rules (see `MeetingFolderRules`).
struct MeetingFolderRulesEditor: View {
    let controller: MuesliController
    let savedRules: String
    @State private var draft: String = ""
    @State private var loaded = false
    @State private var status: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("File finished meetings into folders by title. One rule per line: keyword = Folder. The first matching rule wins; missing folders are created. Meetings started inside a folder stay there.")
                .font(MuesliTheme.font(size: 11))
                .foregroundStyle(MuesliTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $draft)
                .font(.system(size: 12, design: .monospaced))
                .frame(minHeight: 90, maxHeight: 160)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: MuesliTheme.cornerSmall)
                        .fill(MuesliTheme.backgroundBase.opacity(0.6))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: MuesliTheme.cornerSmall)
                        .strokeBorder(MuesliTheme.surfaceBorder, lineWidth: 1)
                )
            HStack(spacing: 8) {
                Button("Save rules") {
                    controller.updateConfig { $0.meetingFolderRules = draft }
                    let count = MeetingFolderRules.parse(draft).count
                    status = "Saved \(count) rule\(count == 1 ? "" : "s")."
                }
                .disabled(draft == savedRules)
                Button("Apply to unfiled meetings") {
                    controller.updateConfig { $0.meetingFolderRules = draft }
                    let moved = controller.applyMeetingFolderRulesToUnfiledMeetings()
                    status = "Filed \(moved) meeting\(moved == 1 ? "" : "s")."
                }
                .disabled(MeetingFolderRules.parse(draft).isEmpty)
                if let status {
                    Text(status)
                        .font(MuesliTheme.font(size: 11))
                        .foregroundStyle(MuesliTheme.textSecondary)
                }
                Spacer()
            }
        }
        .padding(.vertical, 6)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            draft = savedRules.isEmpty
                ? "# Examples:\n# Learner pod = Learnlight\n# Kon = Legalista\n"
                : savedRules
        }
    }
}
