import AppKit

// MARK: - Menu bar thermometer

enum MenuBarThermometer {
    private static func nsColor(_ c: Double) -> NSColor {
        switch c {
        case ..<40: return .systemBlue
        case ..<60: return .systemGreen
        case ..<75: return .systemYellow
        case ..<90: return .systemOrange
        default: return .systemRed
        }
    }

    /// Small thermometer (with its 40/60/80 °C ticks) as a full-colour menu bar image.
    /// The glass and ticks use labelColor, resolved against the menu bar at draw time.
    static func image(celsius: Double, size: CGFloat) -> NSImage {
        let s = size / 18
        let width = 10 * s
        let image = NSImage(size: NSSize(width: width, height: size), flipped: false) { _ in
            let cx = 3.5 * s
            let tube = 3.4 * s, bulb = 6.6 * s
            let bulbY = 1.2 * s + bulb / 2
            let tubeTop = size - 1.2 * s
            NSColor.labelColor.withAlphaComponent(0.25).setFill()
            NSBezierPath(roundedRect: NSRect(x: cx - tube / 2, y: bulbY, width: tube, height: tubeTop - bulbY),
                         xRadius: tube / 2, yRadius: tube / 2).fill()
            NSBezierPath(ovalIn: NSRect(x: cx - bulb / 2, y: bulbY - bulb / 2, width: bulb, height: bulb)).fill()

            nsColor(celsius).setFill()
            let fillTop = bulbY + (tubeTop - bulbY - tube / 2) * TempStyle.fraction(celsius)
            let inner = tube - 1.4 * s
            NSBezierPath(roundedRect: NSRect(x: cx - inner / 2, y: bulbY, width: inner,
                                             height: max(inner, fillTop - bulbY + inner / 2)),
                         xRadius: inner / 2, yRadius: inner / 2).fill()
            NSBezierPath(ovalIn: NSRect(x: cx - (bulb - 1.6 * s) / 2, y: bulbY - (bulb - 1.6 * s) / 2,
                                        width: bulb - 1.6 * s, height: bulb - 1.6 * s)).fill()

            NSColor.labelColor.withAlphaComponent(0.6).setFill()
            let tubeLength = tubeTop - bulbY - tube / 2
            for t in [40.0, 60.0, 80.0] {
                let y = bulbY + tubeLength * TempStyle.fraction(t)
                NSRect(x: cx + tube / 2 + 1 * s, y: y - 0.4 * s, width: 2.4 * s, height: 0.8 * s).fill()
            }
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "CPU \(TempStyle.text(celsius))"
        return image
    }
}

/// Lays several menu bar images side by side with one consistent gap. If everything is a template
/// the result stays a template; otherwise template parts are tinted with labelColor at draw time.
enum MenuBarComposer {
    static func compose(_ parts: [NSImage], spacing: CGFloat, height: CGFloat) -> NSImage {
        guard parts.count > 1 else { return parts.first ?? NSImage() }
        let allTemplate = parts.allSatisfy(\.isTemplate)
        let width = parts.reduce(0) { $0 + $1.size.width } + spacing * CGFloat(parts.count - 1)
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for part in parts {
                let rect = NSRect(x: x, y: (height - part.size.height) / 2, width: part.size.width, height: part.size.height)
                if part.isTemplate && !allTemplate {
                    let tinted = NSImage(size: part.size, flipped: false) { r in
                        part.draw(in: r)
                        NSColor.labelColor.set()
                        r.fill(using: .sourceAtop)
                        return true
                    }
                    tinted.draw(in: rect)
                } else {
                    part.draw(in: rect)
                }
                x += part.size.width + spacing
            }
            return true
        }
        image.isTemplate = allTemplate
        image.accessibilityDescription = "ControlDeck"
        return image
    }
}
