import AppKit

/// Active Quick Timers for the menu bar label: a timer icon in each timer's colour followed by
/// its countdown (or "Done") in small text. The text uses labelColor, resolved at draw time.
enum MenuBarTimers {
    struct Entry {
        let color: NSColor
        let text: String
    }

    /// `fontSize` sets the countdown text; the icon is drawn 2 pt larger.
    static func image(_ entries: [Entry], fontSize: CGFloat) -> NSImage? {
        guard !entries.isEmpty else { return nil }
        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold)
        let iconSize = fontSize + 2
        let iconGap: CGFloat = 2, entryGap: CGFloat = 7

        let icon = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: iconSize - 1, weight: .semibold))
        let iconWidth = icon?.size.width ?? iconSize
        let height = ceil(max(icon?.size.height ?? iconSize, NSAttributedString(string: "0", attributes: [.font: font]).size().height))

        let texts = entries.map { NSAttributedString(string: $0.text, attributes: [.font: font]) }
        let width = zip(entries, texts).reduce(0) { $0 + iconWidth + iconGap + ceil($1.1.size().width) }
            + entryGap * CGFloat(entries.count - 1)

        let image = NSImage(size: NSSize(width: ceil(width), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for (entry, text) in zip(entries, texts) {
                if let icon {
                    let tinted = NSImage(size: icon.size, flipped: false) { r in
                        icon.draw(in: r)
                        entry.color.set()
                        r.fill(using: .sourceAtop)
                        return true
                    }
                    tinted.draw(in: NSRect(x: x, y: (height - icon.size.height) / 2,
                                           width: icon.size.width, height: icon.size.height))
                }
                x += iconWidth + iconGap
                let label = NSAttributedString(string: text.string,
                                               attributes: [.font: font, .foregroundColor: NSColor.labelColor])
                let size = label.size()
                label.draw(at: NSPoint(x: x, y: (height - size.height) / 2))
                x += ceil(size.width) + entryGap
            }
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "Timers: " + entries.map(\.text).joined(separator: ", ")
        return image
    }
}
