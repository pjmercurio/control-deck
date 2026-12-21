import AppKit

/// Menu bar icon variants. Custom ones are drawn as 18×18pt template images
/// so they tint correctly in light/dark menu bars.
enum MenuBarIcon: String, CaseIterable, Identifiable {
    case knobs, faders, hybrid, trio

    var id: String { rawValue }

    /// Point size of the menu bar icon (and the parts sized with it): the largest that fits.
    static let size: Double = 24

    /// Earlier choices that are now plain Faders (which follows the panel's fader style), and
    /// removed styles, which fall back to it.
    static func migrateStoredChoice() {
        let key = "menuBarIcon"
        guard let old = UserDefaults.standard.string(forKey: key) else { return }
        if old == "knob" {
            UserDefaults.standard.set(MenuBarIcon.knobs.rawValue, forKey: key)
        } else if MenuBarIcon(rawValue: old) == nil {
            UserDefaults.standard.set(MenuBarIcon.faders.rawValue, forKey: key)
        }
    }

    var title: String {
        switch self {
        case .knobs:    return "Knobs"
        case .faders:   return "Faders"
        case .hybrid:   return "Knobs & Faders"
        case .trio:     return "Trio"
        }
    }

    /// Every style mirrors live levels: one channel per panel fader (see ChannelLevels).
    var showsLiveLevels: Bool { true }

    /// How Faders draws its channels: the panel's own look (see `current`).
    enum FaderLook {
        case bars, console, studio, meter

        /// The panel's look: bars for Vertical Bars, otherwise its fader style. The Metal and
        /// Wood themes always use console faders, as the panel does.
        static var current: FaderLook {
            let defaults = UserDefaults.standard
            let skeuo = (defaults.string(forKey: "panelTheme") ?? PanelTheme.standard.rawValue) != PanelTheme.standard.rawValue
            if skeuo { return .console }
            if defaults.string(forKey: "panelLayout") != PanelLayout.faders.rawValue { return .bars }
            switch FaderStyle(rawValue: defaults.string(forKey: "faderStyle") ?? "") ?? .console {
            case .console: return .console
            case .studio:  return .studio
            case .meter:   return .meter
            }
        }
    }

    var image: NSImage { image(levels: nil) }

    /// `size` is the icon's point size. Drawings are authored on an 18pt grid and scaled.
    /// `kinds` (same count as `levels`) is only used by the hybrid style; `look` only by Faders.
    func image(levels: [Double]?, kinds: [ChannelKind]? = nil, size: CGFloat = 18,
               look: FaderLook = .current) -> NSImage {
        switch self {
        case .hybrid:
            var l = Self.normalized(levels, fallback: [0.65, 0.4, 0.75, 0.5])
            var k = kinds ?? [.output, .input, .brightness, .brightness]
            if k.count != l.count {   // mismatched input: fall back to the preview layout
                l = [0.65, 0.4, 0.75, 0.5].map { CGFloat($0) }
                k = [.output, .input, .brightness, .brightness]
            }
            let (l2, k2) = (l, k)
            return Self.drawn(size, width: Self.hybridWidth(k2)) { Self.drawHybrid(l2, k2) }
        case .faders:
            switch look {
            case .bars:
                let l = Self.normalized(levels, fallback: [0.45, 0.85, 0.6])
                return Self.drawn(size, width: Self.width(l.count)) { Self.drawCapsules(l) }
            case .console:
                let l = Self.normalized(levels, fallback: [0.7, 0.25, 0.5])
                return Self.drawn(size, width: Self.width(l.count)) { Self.drawConsoleFaders(l) }
            case .studio:
                let l = Self.normalized(levels, fallback: [0.7, 0.25, 0.5])
                return Self.drawn(size, width: Self.width(l.count)) { Self.drawStudioFaders(l) }
            case .meter:
                let l = Self.normalized(levels, fallback: [0.7, 0.25, 0.95])
                return Self.drawn(size, width: Self.width(l.count), template: false) { Self.drawMeterFaders(l) }
            }
        case .knobs:
            let l = Self.normalized(levels, fallback: [0.65, 0.4, 0.75])
            return Self.drawn(size, width: 2 * Self.knobEdge + Self.knobPitch * CGFloat(max(l.count, 1) - 1)) { Self.drawKnobs(l) }
        case .trio:
            // The first of each kind: Volume, Mic and the first display's brightness.
            func first(_ kind: ChannelKind, _ fallback: Double) -> CGFloat {
                guard let levels, let kinds, levels.count == kinds.count,
                      let i = kinds.firstIndex(of: kind) else { return CGFloat(fallback) }
                return CGFloat(max(0, min(1, levels[i])))
            }
            let (volume, mic, light) = (first(.output, 0.7), first(.input, 0.6), first(.brightness, 0.8))
            return Self.drawn(size, width: 53) { Self.drawTrio(volume: volume, mic: mic, light: light) }
        }
    }

    // MARK: Builders

    private static func normalized(_ levels: [Double]?, fallback: [Double]) -> [CGFloat] {
        guard let levels, !levels.isEmpty else { return fallback.map { CGFloat($0) } }
        return levels.map { CGFloat(max(0, min(1, $0))) }
    }

    /// Channels sit 7pt apart; the first and last sit `faderEdge` in from the image's sides, so the
    /// icon has no padding of its own beyond the drawing (the menu bar adds its own).
    private static let channelPitch: CGFloat = 7
    /// Half the widest fader drawing (the studio knob's cut-out ring), plus a hair.
    private static let faderEdge: CGFloat = 2.8
    private static func width(_ channels: Int) -> CGFloat { 2 * faderEdge + channelPitch * CGFloat(max(channels, 1) - 1) }
    private static func channelX(_ i: Int) -> CGFloat { faderEdge + channelPitch * CGFloat(i) }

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
            drawConsoleFader(x: channelX(i), level: level)
        }
    }

    /// One console fader: faint slot, tick marks, and a cap with its centre line punched out.
    private static func drawConsoleFader(x: CGFloat, level: CGFloat) {
        do {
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

    // MARK: Hybrid (knobs for volume, console faders for inputs, studio faders for brightness)

    private static let knobRadius: CGFloat = 4.4
    private static let knobDotRadius: CGFloat = 6.5  // ring of amp-style scale dots
    private static let knobPitch: CGFloat = 18       // dots span ~14pt, leaving ~4pt between knobs
    private static let faderPitch: CGFloat = 7    // fader slot width
    /// Extra room where one kind of control gives way to another.
    private static let groupGap: CGFloat = 2.5

    /// Half a knob's width, out to its scale dots, plus a hair.
    private static let knobEdge: CGFloat = 7.3

    /// Centre of each control, the first and last sitting just inside the image's sides.
    /// Neighbours are a pitch apart (the average of theirs), plus `groupGap` where the kind changes.
    private static func hybridCenters(_ kinds: [ChannelKind]) -> (centers: [CGFloat], width: CGFloat) {
        func pitch(_ k: ChannelKind) -> CGFloat { k == .output ? knobPitch : faderPitch }
        func edge(_ k: ChannelKind) -> CGFloat { k == .output ? knobEdge : faderEdge }
        guard let first = kinds.first, let last = kinds.last else { return ([], 18) }
        var centers = [edge(first)]
        for (a, b) in zip(kinds, kinds.dropFirst()) {
            centers.append(centers.last! + (pitch(a) + pitch(b)) / 2 + (a != b ? groupGap : 0))
        }
        return (centers, centers.last! + edge(last))
    }

    private static func hybridWidth(_ kinds: [ChannelKind]) -> CGFloat { hybridCenters(kinds).width }

    private static func drawHybrid(_ levels: [CGFloat], _ kinds: [ChannelKind]) {
        for (x, (level, kind)) in zip(hybridCenters(kinds).centers, zip(levels, kinds)) {
            switch kind {
            case .output:     drawKnob(center: NSPoint(x: x, y: 9), radius: knobRadius, level: level)
            case .input:      drawConsoleFader(x: x, level: level)
            case .brightness: drawStudioFader(x: x, level: level)
            }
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

    /// One knob per channel, in a row.
    private static func drawKnobs(_ levels: [CGFloat]) {
        for (i, level) in levels.enumerated() {
            drawKnob(center: NSPoint(x: knobEdge + knobPitch * CGFloat(i), y: 9), radius: knobRadius, level: level)
        }
    }

    /// Speaker, microphone and light bulb in a row, each showing its level: sound waves for the
    /// volume (none and a cross when muted), waves for the mic, and rays for the brightness.
    private static func drawTrio(volume: CGFloat, mic: CGFloat, light: CGFloat) {
        func arc(_ c: NSPoint, _ r: CGFloat, from: CGFloat, to: CGFloat, width: CGFloat = 1.2) {
            let p = NSBezierPath()
            p.appendArc(withCenter: c, radius: r, startAngle: from, endAngle: to)
            p.lineWidth = width
            p.lineCapStyle = .round
            p.stroke()
        }
        func line(_ a: NSPoint, _ b: NSPoint, width: CGFloat = 1.2) {
            let p = NSBezierPath()
            p.move(to: a)
            p.line(to: b)
            p.lineWidth = width
            p.lineCapStyle = .round
            p.stroke()
        }

        // Speaker: box and cone, then up to three waves.
        let speaker = NSBezierPath()
        speaker.move(to: NSPoint(x: 1, y: 7))
        speaker.line(to: NSPoint(x: 3.6, y: 7))
        speaker.line(to: NSPoint(x: 7, y: 4))
        speaker.line(to: NSPoint(x: 7, y: 14))
        speaker.line(to: NSPoint(x: 3.6, y: 11))
        speaker.line(to: NSPoint(x: 1, y: 11))
        speaker.close()
        speaker.fill()
        let waves = volume < 0.01 ? 0 : volume < 0.34 ? 1 : volume < 0.67 ? 2 : 3
        if waves == 0 {
            line(NSPoint(x: 9.5, y: 7), NSPoint(x: 13, y: 11))
            line(NSPoint(x: 9.5, y: 11), NSPoint(x: 13, y: 7))
        }
        for i in 0..<waves {
            arc(NSPoint(x: 7, y: 9), 2.8 + CGFloat(i) * 2.4, from: -42, to: 42)
        }

        // Microphone: capsule head in a cradle on a stand, with waves either side.
        let mx: CGFloat = 25
        NSBezierPath(roundedRect: NSRect(x: mx - 2, y: 8.5, width: 4, height: 7), xRadius: 2, yRadius: 2).fill()
        arc(NSPoint(x: mx, y: 10.5), 3.2, from: 200, to: 340)
        line(NSPoint(x: mx, y: 7.3), NSPoint(x: mx, y: 4))
        line(NSPoint(x: mx - 2.2, y: 3.4), NSPoint(x: mx + 2.2, y: 3.4))
        let micWaves = mic < 0.01 ? 0 : mic < 0.5 ? 1 : 2
        for i in 0..<micWaves {
            let r = 5 + CGFloat(i) * 2
            arc(NSPoint(x: mx, y: 12), r, from: -30, to: 30, width: 1.1)
            arc(NSPoint(x: mx, y: 12), r, from: 150, to: 210, width: 1.1)
        }
        if micWaves == 0 {
            line(NSPoint(x: mx - 4, y: 15.5), NSPoint(x: mx + 4, y: 3.5))
        }

        // Light bulb: glass and screw base, with rays as long as the brightness.
        let bc = NSPoint(x: 45, y: 10.5)
        let glass = NSBezierPath()
        glass.appendArc(withCenter: bc, radius: 3.4, startAngle: -40, endAngle: 220)
        glass.line(to: NSPoint(x: bc.x - 1.6, y: 5.6))
        glass.line(to: NSPoint(x: bc.x + 1.6, y: 5.6))
        glass.close()
        glass.lineWidth = 1.2
        glass.lineJoinStyle = .round
        if light > 0.5 { glass.fill() } else { glass.stroke() }
        line(NSPoint(x: bc.x - 1.5, y: 4.2), NSPoint(x: bc.x + 1.5, y: 4.2), width: 1.1)
        line(NSPoint(x: bc.x - 1, y: 2.7), NSPoint(x: bc.x + 1, y: 2.7), width: 1.1)
        if light > 0.01 {
            let length = 0.7 + 2.1 * light
            for degrees in stride(from: CGFloat(-10), through: 190, by: 50) {
                let a = degrees * .pi / 180
                line(NSPoint(x: bc.x + cos(a) * 4.7, y: bc.y + sin(a) * 4.7),
                     NSPoint(x: bc.x + cos(a) * (4.7 + length), y: bc.y + sin(a) * (4.7 + length)), width: 1.1)
            }
        }
    }
}
