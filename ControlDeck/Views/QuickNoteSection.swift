import SwiftUI

/// Settings shared by the panel's Quick Note section and the menu bar label.
enum QuickNote {
    static let textKey = "quickNote"
    static let inMenuBarKey = "quickNoteInMenuBar"
    static let sizeKey = "quickNoteSize"
    static let defaultSize = 13.0

    /// What the menu bar shows: the first non-empty line, trimmed. Nil when there's nothing to show.
    static func menuBarText(_ note: String) -> String? {
        note.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }
}

/// Quick Note section body (header is drawn by the panel): a multi-line note, plus a
/// "Show in Menu Bar" switch and a text size for the menu bar.
struct QuickNoteContent: View {
    @AppStorage(QuickNote.textKey) private var note = ""
    @AppStorage(QuickNote.inMenuBarKey) private var inMenuBar = false
    @AppStorage(QuickNote.sizeKey) private var size = QuickNote.defaultSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Write a note…", text: $note, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.callout)
                .lineLimit(2...6)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.1)))

            HStack(spacing: 8) {
                Toggle("Show in Menu Bar", isOn: $inMenuBar)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.caption)
                    .help("Show the note's first line in the menu bar")
                Spacer()
                if inMenuBar {
                    Picker("Size", selection: $size) {
                        Text("S").tag(11.0)
                        Text("M").tag(12.0)
                        Text("L").tag(13.0)
                        Text("XL").tag(14.0)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.mini)
                    .frame(width: 112)
                    .help("Note text size in the menu bar")
                }
            }
        }
    }
}
