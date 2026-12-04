import AppKit

/// Menu bar icon variants. Custom ones are drawn as 18×18pt template images
/// so they tint correctly in light/dark menu bars.
enum MenuBarIcon: String, CaseIterable, Identifiable {
    case capsules, faders, faderConsole, faderStudio, faderMeter, hybrid, knob, trio, slidersH, slidersV, dial, switches

    var id: String { rawValue }

    var title: String {
        switch self {
        case .capsules: return "Capsules"
        case .faders:   return "Faders"
        case .faderConsole: return "Faders – Console"
        case .faderStudio:  return "Faders – Studio"
        case .faderMeter:   return "Faders – Meter (color)"
        case .hybrid:       return "Knob & Fader Hybrid"
        case .knob:     return "Knob"
        case .trio:     return "Trio"
        case .slidersH: return "Sliders (SF)"
        case .slidersV: return "Vertical Sliders (SF)"
        case .dial:     return "Dial (SF)"
        case .switches: return "Switches (SF)"
        }
    }

    /// Capsules and Faders mirror live levels: one channel per panel fader (see ChannelLevels).
    var showsLiveLevels: Bool {
        switch self {
        case .capsules, .faders, .faderConsole, .faderStudio, .faderMeter, .hybrid: return true
        default: return false
        }
    }

    var image: NSImage { image(levels: nil) }

    /// `size` is the icon's point size. Drawings are authored on an 18pt grid and scaled.
    /// `kinds` (same count as `levels`) is only used by the hybrid style.
    func image(levels: [Double]?, kinds: [ChannelKind]? = nil, size: CGFloat = 18) -> NSImage {
        switch self {
        case .hybrid:
            var l = Self.normalized(levels, fallback: [0.65, 0.4, 0.75, 0.5])
            var k = kinds ?? [.audio, .audio, .brightness, .brightness]
            if k.count != l.count {   // mismatched input: fall back to the preview layout
                l = [0.65, 0.4, 0.75, 0.5].map { CGFloat($0) }
                k = [.audio, .audio, .brightness, .brightness]
            }
            let (l2, k2) = (l, k)
            return Self.drawn(size, width: Self.hybridWidth(k2)) { Self.drawHybrid(l2, k2) }
        case .capsules:
            let l = Self.normalized(levels, fallback: [0.45, 0.85, 0.6])
            return Self.drawn(size, width: Self.width(l.count)) { Self.drawCapsules(l) }
        case .faders:
            let l = Self.normalized(levels, fallback: [0.7, 0.25, 0.5])
            return Self.drawn(size, width: Self.width(l.count)) { Self.drawFaders(l) }
        case .faderConsole:
            let l = Self.normalized(levels, fallback: [0.7, 0.25, 0.5])
            return Self.drawn(size, width: Self.width(l.count)) { Self.drawConsoleFaders(l) }
        case .faderStudio:
            let l = Self.normalized(levels, fallback: [0.7, 0.25, 0.5])
            return Self.drawn(size, width: Self.width(l.count)) { Self.drawStudioFaders(l) }
        case .faderMeter:
            let l = Self.normalized(levels, fallback: [0.7, 0.25, 0.95])
            return Self.drawn(size, width: Self.width(l.count), template: false) { Self.drawMeterFaders(l) }
        case .knob:     return Self.drawn(size, Self.drawKnob)
        case .trio:     return Self.drawn(size, Self.drawTrio)
        case .slidersH: return Self.symbol("slider.horizontal.3", size)
        case .slidersV: return Self.symbol("slider.vertical.3", size)
        case .dial:     return Self.symbol("dial.medium", size)
        case .switches: return Self.symbol("switch.2", size)
        }
    }

    // MARK: Builders

    private static func normalized(_ levels: [Double]?, fallback: [Double]) -> [CGFloat] {
        guard let levels, !levels.isEmpty else { return fallback.map { CGFloat($0) } }
        return levels.map { CGFloat(max(0, min(1, $0))) }
    }

    /// Channels sit 5.75pt apart starting at x = 4.
    private static let channelPitch: CGFloat = 5.75
    private static func width(_ channels: Int) -> CGFloat { max(18, 8 + channelPitch * CGFloat(channels - 1)) }
    private static func channelX(_ i: Int) -> CGFloat { 4 + channelPitch * CGFloat(i) }

    private static func symbol(_ name: String, _ size: CGFloat) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 14 * size / 18, weight: .regular)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "ControlDeck")?
            .withSymbolConfiguration(config) ?? NSImage()
        image.isTemplate = true
        return image
    }

    /// `width` is in 18pt-grid units (scaled with `size`, like the drawing).
    private static func drawn(_ size: CGFloat, width: CGFloat = 18, template: Bool = true,
                              _ body: @escaping () -> Void) -> NSImage {
        let image = NSImage(size: NSSize(width: width * size / 18, height: size), flipped: false) { _ in
            let scale = NSAffineTransform()
            scale.scale(by: size / 18)
            scale.concat()
            NSColor.black.setStroke()
            NSColor.black.setFill()
            body()
            return true
        }
        image.isTemplate = template
        image.accessibilityDescription = "ControlDeck"
        return image
    }

    /// Cuts `path` out of whatever is already drawn (template images read the hole as background).
    private static func knockOut(_ path: NSBezierPath) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .destinationOut
        NSColor.black.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
    }


    /// Console: faint slot, tick marks, and a solid cap with its centre line punched out (like the panel's grey cap).
    private static func drawConsoleFaders(_ levels: [CGFloat]) {
        for (i, level) in levels.enumerated() {
            let x = channelX(i)
            NSColor.black.withAlphaComponent(0.4).setFill()
            NSBezierPath(roundedRect: NSRect(x: x - 0.6, y: 2, width: 1.2, height: 14), xRadius: 0.6, yRadius: 0.6).fill()
            NSColor.black.withAlphaComponent(0.3).setFill()
            for t in stride(from: CGFloat(2.5), through: 15.5, by: 3.25) {
                NSRect(x: x + 1.6, y: t - 0.25, width: 0.9, height: 0.5).fill()
            }
            let cy = 3.6 + level * 10.8
            let cap = NSRect(x: x - 2.2, y: cy - 1.6, width: 4.4, height: 3.2)
            NSColor.black.setFill()
            NSBezierPath(roundedRect: cap, xRadius: 0.8, yRadius: 0.8).fill()
            knockOut(NSBezierPath(rect: NSRect(x: cap.minX + 0.8, y: cy - 0.3, width: cap.width - 1.6, height: 0.6)))
        }
    }

    /// Studio: faint rail, solid fill below the knob, ring knob.
    private static func drawStudioFaders(_ levels: [CGFloat]) {
        for (i, level) in levels.enumerated() {
            drawStudioFader(x: channelX(i), level: level)
        }
    }

    // MARK: Hybrid (knobs for audio, studio faders for brightness)

    private static let knobRadius: CGFloat = 4.4
    private static let knobDotRadius: CGFloat = 6.5  // ring of amp-style scale dots
    private static let knobPitch: CGFloat = 16.5     // dots span ~14pt, leaving ~2.5pt between knobs
    private static let faderPitch: CGFloat = 5.75 // fader slot width

    private static func hybridWidth(_ kinds: [ChannelKind]) -> CGFloat {
        let content = kinds.reduce(CGFloat(0)) { $0 + ($1 == .audio ? knobPitch : faderPitch) }
        // Extra breathing room between the last knob and the first fader.
        let gap: CGFloat = kinds.contains(.audio) && kinds.contains(.brightness) ? 1.5 : 0
        return max(18, content + gap + 3)
    }

    private static func drawHybrid(_ levels: [CGFloat], _ kinds: [ChannelKind]) {
        var x: CGFloat = 1.5
        var previous: ChannelKind?
        for (level, kind) in zip(levels, kinds) {
            if previous == .audio && kind == .brightness { x += 1.5 }
            switch kind {
            case .audio:
                drawKnob(center: NSPoint(x: x + knobPitch / 2, y: 9), radius: knobRadius, level: level)
                x += knobPitch
            case .brightness:
                drawStudioFader(x: x + faderPitch / 2, level: level)
                x += faderPitch
            }
            previous = kind
        }
    }

    /// Rotary knob: amp-style 0–10 dot scale outside, 270° faint track from 7:30 to 4:30,
    /// solid value arc, pointer.
    private static func drawKnob(center c: NSPoint, radius r: CGFloat, level: CGFloat) {
        let start: CGFloat = 225                     // AppKit angles: counter-clockwise, 0 = east
        let end = start - 270 * level

        // Six scale dots (0, 2, 4, 6, 8, 10), ends slightly larger, like the markings on an amp panel.
        for i in 0...5 {
            let a = (start - 270 * CGFloat(i) / 5) * .pi / 180
            let isEnd = i == 0 || i == 5
            let d: CGFloat = isEnd ? 1.2 : 0.95
            let p = NSPoint(x: c.x + cos(a) * knobDotRadius, y: c.y + sin(a) * knobDotRadius)
            NSColor.black.withAlphaComponent(isEnd ? 0.85 : 0.65).setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)).fill()
        }

        let track = NSBezierPath()
        track.appendArc(withCenter: c, radius: r, startAngle: start, endAngle: start - 270, clockwise: true)
        track.lineWidth = 1.3
        track.lineCapStyle = .round
        NSColor.black.withAlphaComponent(0.3).setStroke()
        track.stroke()

        if level > 0.005 {
            let value = NSBezierPath()
            value.appendArc(withCenter: c, radius: r, startAngle: start, endAngle: end, clockwise: true)
            value.lineWidth = 1.6
            value.lineCapStyle = .round
            NSColor.black.setStroke()
            value.stroke()
        }

        let rad = end * .pi / 180
        NSColor.black.setFill()
        let pointer = NSBezierPath()
        pointer.move(to: c)
        pointer.line(to: NSPoint(x: c.x + cos(rad) * (r - 0.6), y: c.y + sin(rad) * (r - 0.6)))
        pointer.lineWidth = 1.4
        pointer.lineCapStyle = .round
        NSColor.black.setStroke()
        pointer.stroke()
        NSBezierPath(ovalIn: NSRect(x: c.x - 0.9, y: c.y - 0.9, width: 1.8, height: 1.8)).fill()
    }

    /// One studio fader: faint rail, solid fill to the knob, ring knob.
    private static func drawStudioFader(x: CGFloat, level: CGFloat) {
        do {
            let ky = 3 + level * 12
            let rail = NSBezierPath()
            rail.move(to: NSPoint(x: x, y: 3))
            rail.line(to: NSPoint(x: x, y: 15))
            rail.lineWidth = 1.6
            rail.lineCapStyle = .round
            NSColor.black.withAlphaComponent(0.3).setStroke()
            rail.stroke()
            let fill = NSBezierPath()
            fill.move(to: NSPoint(x: x, y: 3))
            fill.line(to: NSPoint(x: x, y: ky))
            fill.lineWidth = 1.6
            fill.lineCapStyle = .round
            NSColor.black.setStroke()
            fill.stroke()
            knockOut(NSBezierPath(ovalIn: NSRect(x: x - 2.6, y: ky - 2.6, width: 5.2, height: 5.2)))
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: x - 2.1, y: ky - 2.1, width: 4.2, height: 4.2)).fill()
            knockOut(NSBezierPath(ovalIn: NSRect(x: x - 0.9, y: ky - 0.9, width: 1.8, height: 1.8)))
        }
    }

    /// Meter: three LED ladders lit green → yellow → red. Full colour, so unlit LEDs use
    /// labelColor (resolved against the menu bar's appearance at draw time).
    private static func drawMeterFaders(_ levels: [CGFloat]) {
        let segments = 7
        let gap: CGFloat = 0.75
        let h = (14 - gap * CGFloat(segments - 1)) / CGFloat(segments)
        for (i, level) in levels.enumerated() {
            let x = channelX(i)
            for s in 0..<segments {
                let y = 2 + CGFloat(s) * (h + gap)
                let lit = (CGFloat(s) + 0.5) / CGFloat(segments) <= level
                let color: NSColor = s >= 6 ? .systemRed : (s >= 5 ? .systemYellow : .systemGreen)
                (lit ? color : NSColor.labelColor.withAlphaComponent(0.22)).setFill()
                NSBezierPath(roundedRect: NSRect(x: x - 1.7, y: y, width: 3.4, height: h), xRadius: 0.5, yRadius: 0.5).fill()
            }
        }
    }

    // MARK: Drawings (origin bottom-left, 18×18)

    /// Three Control Center–style capsules at different fill levels — matches the vertical panel.
    private static func drawCapsules(_ levels: [CGFloat]) {
        for (i, level) in levels.enumerated() {
            let rect = NSRect(x: channelX(i) - 1.75, y: 2, width: 3.5, height: 14)
            let capsule = NSBezierPath(roundedRect: rect, xRadius: 1.75, yRadius: 1.75)
            capsule.lineWidth = 1.1
            capsule.stroke()
            NSGraphicsContext.saveGraphicsState()
            capsule.addClip()
            NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * level).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// Mixing-desk faders: thin tracks with chunky knobs.
    private static func drawFaders(_ levels: [CGFloat]) {
        for (i, level) in levels.enumerated() {
            let x = channelX(i)
            let y = 4 + level * 10   // knob centre travels 4…14 within the 2.5…15.5 track
            let track = NSBezierPath()
            track.move(to: NSPoint(x: x, y: 2.5))
            track.line(to: NSPoint(x: x, y: 15.5))
            track.lineWidth = 1.2
            track.lineCapStyle = .round
            track.stroke()
            NSBezierPath(roundedRect: NSRect(x: x - 2.25, y: y - 1.5, width: 4.5, height: 3), xRadius: 1, yRadius: 1).fill()
        }
    }

    /// A single rotary knob with a pointer and scale ticks.
    private static func drawKnob() {
        let center = NSPoint(x: 9, y: 9)
        let ring = NSBezierPath(ovalIn: NSRect(x: 3.5, y: 3.5, width: 11, height: 11))
        ring.lineWidth = 1.4
        ring.stroke()
        let angle = CGFloat.pi * 0.25 // pointing up-right
        let pointer = NSBezierPath()
        pointer.move(to: center)
        pointer.line(to: NSPoint(x: center.x + cos(angle) * 4, y: center.y + sin(angle) * 4))
        pointer.lineWidth = 1.6
        pointer.lineCapStyle = .round
        pointer.stroke()
        for t in stride(from: -0.25, through: 1.25, by: 0.25) {
            let a = CGFloat.pi * CGFloat(t)
            let p = NSPoint(x: center.x + cos(a) * 8, y: center.y + sin(a) * 8)
            NSBezierPath(ovalIn: NSRect(x: p.x - 0.6, y: p.y - 0.6, width: 1.2, height: 1.2)).fill()
        }
    }

    /// Speaker + sun + keyboard key, squeezed together — "all three menus".
    private static func drawTrio() {
        // Speaker (left)
        let speaker = NSBezierPath()
        speaker.move(to: NSPoint(x: 1, y: 10.5))
        speaker.line(to: NSPoint(x: 2.8, y: 10.5))
        speaker.line(to: NSPoint(x: 5.2, y: 13))
        speaker.line(to: NSPoint(x: 5.2, y: 5))
        speaker.line(to: NSPoint(x: 2.8, y: 7.5))
        speaker.line(to: NSPoint(x: 1, y: 7.5))
        speaker.close()
        speaker.fill()
        // Sun (top right)
        let sunCenter = NSPoint(x: 12.5, y: 12.5)
        NSBezierPath(ovalIn: NSRect(x: sunCenter.x - 1.8, y: sunCenter.y - 1.8, width: 3.6, height: 3.6)).fill()
        for i in 0..<8 {
            let a = CGFloat(i) * .pi / 4
            let ray = NSBezierPath()
            ray.move(to: NSPoint(x: sunCenter.x + cos(a) * 2.8, y: sunCenter.y + sin(a) * 2.8))
            ray.line(to: NSPoint(x: sunCenter.x + cos(a) * 4.2, y: sunCenter.y + sin(a) * 4.2))
            ray.lineWidth = 1
            ray.lineCapStyle = .round
            ray.stroke()
        }
        // Key (bottom right)
        let key = NSBezierPath(roundedRect: NSRect(x: 8.5, y: 1.5, width: 8, height: 5), xRadius: 1.2, yRadius: 1.2)
        key.lineWidth = 1.1
        key.stroke()
    }
}
