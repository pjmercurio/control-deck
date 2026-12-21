import AppKit

/// The Quick Note's first line as a template image for the menu bar label, so the system tints it
/// like any other menu bar text. Long notes are cut off with an ellipsis.
enum MenuBarNote {
    static let maxWidth: CGFloat = 260

    static func image(_ text: String, fontSize: CGFloat) -> NSImage {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.menuBarFont(ofSize: fontSize),
            .foregroundColor: NSColor.black,
            .paragraphStyle: paragraph,
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let natural = string.size()
        let size = NSSize(width: ceil(min(natural.width, maxWidth)), height: ceil(natural.height))
        let image = NSImage(size: size, flipped: false) { rect in
            string.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = text
        return image
    }
}
