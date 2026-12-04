import AppKit

enum BatteryIconStyle: String, CaseIterable, Identifiable {
    case panel, system, ios4, glass, cells, cylinder, outline, neon
    var id: String { rawValue }
    var title: String {
        switch self {
        case .panel:    return "ControlDeck (matches panel)"
        case .system:   return "System (monochrome)"
        case .ios4:     return "iOS 4 Classic"
        case .glass:    return "Glass"
        case .cells:    return "Cells"
        case .cylinder: return "Cylinder"
        case .outline:  return "Outline (monochrome)"
        case .neon:     return "Neon"
        }
    }
}

/// Menu bar battery icons. All styles are authored on a 38×18pt canvas (battery on its side)
/// and scaled to `height`. Outline is a template image (tints with the menu bar); the rest are full colour.
enum BatteryIcon {
    static func image(_ level: BatteryLevel, style: BatteryIconStyle, showPercent: Bool, height: CGFloat = 18) -> NSImage {
        let scale = height / 18
        // Outline puts the percentage beside the battery (like macOS), so it needs more width.
        let width: CGFloat = (style == .outline && showPercent) ? 62 : 38
        let image = NSImage(size: NSSize(width: width * scale, height: height), flipped: false) { _ in
            let t = NSAffineTransform()
            t.scale(by: scale)
            t.concat()
            switch style {
            case .panel:    drawPanel(level, showPercent)
            case .system:   drawSystem(level, showPercent)
            case .ios4:     drawIOS4(level, showPercent)
            case .glass:    drawGlass(level, showPercent)
            case .cells:    drawCells(level, showPercent)
            case .cylinder: drawCylinder(level, showPercent)
            case .outline:  drawOutline(level, showPercent)
            case .neon:     drawNeon(level, showPercent)
            }
            return true
        }
        image.isTemplate = (style == .outline || style == .system)
        image.accessibilityDescription = "Battery \(level.percent)%"
        return image
    }

    // MARK: Shared

    private static func fraction(_ l: BatteryLevel) -> CGFloat { CGFloat(min(max(l.percent, 0), 100)) / 100 }

    private static func tint(_ l: BatteryLevel) -> [NSColor] {
        if l.lowPower { return [.systemYellow, .systemOrange] }
        if l.charging { return [NSColor(calibratedRed: 0.30, green: 0.85, blue: 1.0, alpha: 1), .systemGreen] }
        if l.pluggedIn { return [.systemTeal, .systemMint] }
        if l.percent <= 10 { return [.systemPink, .systemRed] }
        if l.percent <= 20 { return [.systemOrange, .systemRed] }
        return [.systemMint, .systemGreen]
    }

    /// Cells uses blues (per the reference) except for warning states.
    private static func cellTint(_ l: BatteryLevel) -> NSColor {
        if l.lowPower { return .systemYellow }
        if l.charging { return NSColor(calibratedRed: 0.30, green: 0.85, blue: 1.0, alpha: 1) }
        if !l.pluggedIn && l.percent <= 10 { return .systemRed }
        if !l.pluggedIn && l.percent <= 20 { return .systemOrange }
        return .systemBlue
    }

    private static func lighter(_ c: NSColor, _ f: CGFloat) -> NSColor { c.blended(withFraction: f, of: .white) ?? c }
    private static func darker(_ c: NSColor, _ f: CGFloat) -> NSColor { c.blended(withFraction: f, of: .black) ?? c }

    private static func shadow(_ color: NSColor, blur: CGFloat, y: CGFloat = 0) -> NSShadow {
        let s = NSShadow()
        s.shadowColor = color
        s.shadowBlurRadius = blur
        s.shadowOffset = NSSize(width: 0, height: y)
        return s
    }

    private static func roundedFont(_ size: CGFloat, _ weight: NSFont.Weight = .heavy) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        guard let d = base.fontDescriptor.withDesign(.rounded) else { return base }
        return NSFont(descriptor: d, size: size) ?? base
    }

    private static func symbol(_ name: String, size: CGFloat, color: NSColor) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .black)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    }

    /// Centered "⚡ 87" label inside the battery body.
    private static func drawLabel(_ l: BatteryLevel, _ showPercent: Bool, in body: NSRect,
                                  color: NSColor = .white, glow: NSShadow? = nil, fontSize: CGFloat = 10) {
        let textShadow = glow ?? shadow(NSColor.black.withAlphaComponent(0.55), blur: 1.2, y: -0.3)
        var glyph: NSImage?
        if l.charging || (l.pluggedIn && !showPercent) {
            glyph = symbol(l.charging ? "bolt.fill" : "powerplug.fill", size: fontSize - 1, color: color)
        }
        let text = showPercent ? NSAttributedString(string: "\(l.percent)", attributes: [
            .font: roundedFont(fontSize), .foregroundColor: color, .shadow: textShadow, .kern: -0.2,
        ]) : nil
        let gw = glyph?.size.width ?? 0
        let tw = text?.size().width ?? 0
        let total = gw + tw + (glyph != nil && text != nil ? 1 : 0)
        var x = body.midX - total / 2
        if let glyph {
            NSGraphicsContext.saveGraphicsState()
            textShadow.set()
            glyph.draw(in: NSRect(x: x, y: body.midY - glyph.size.height / 2, width: glyph.size.width, height: glyph.size.height))
            NSGraphicsContext.restoreGraphicsState()
            x += gw + 1
        }
        if let text {
            text.draw(at: NSPoint(x: x, y: body.midY - text.size().height / 2 + 0.3))
        }
    }

    /// Frosted shell used by Glass and Cells.
    private static func drawFrostedShell(_ body: NSRect, radius: CGFloat, tint: NSColor) -> NSBezierPath {
        let shell = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        shadow(NSColor.black.withAlphaComponent(0.35), blur: 1.6, y: -0.6).set()
        NSColor.white.withAlphaComponent(0.10).setFill()
        shell.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(colors: [NSColor.white.withAlphaComponent(0.34), NSColor.white.withAlphaComponent(0.08)])?
            .draw(in: shell, angle: -90)
        tint.withAlphaComponent(0.14).setFill()
        shell.fill()
        return shell
    }

    private static func drawFrostedRim(_ shell: NSBezierPath, _ body: NSRect, radius: CGFloat) {
        NSColor.black.withAlphaComponent(0.28).setStroke()
        let outer = NSBezierPath(roundedRect: body.insetBy(dx: -0.5, dy: -0.5), xRadius: radius + 0.5, yRadius: radius + 0.5)
        outer.lineWidth = 0.6
        outer.stroke()
        NSColor.white.withAlphaComponent(0.65).setStroke()
        shell.lineWidth = 0.9
        shell.stroke()
    }

    private static func drawGlassNub(_ body: NSRect) {
        let nub = NSBezierPath(roundedRect: NSRect(x: body.maxX + 1.2, y: body.midY - 3, width: 2.6, height: 6),
                               xRadius: 1.2, yRadius: 1.2)
        NSGradient(colors: [NSColor.white.withAlphaComponent(0.75), NSColor.white.withAlphaComponent(0.35)])?
            .draw(in: nub, angle: -90)
        NSColor.black.withAlphaComponent(0.25).setStroke()
        nub.lineWidth = 0.5
        nub.stroke()
    }

    private static func gloss(_ clip: NSBezierPath, _ rect: NSRect, alpha: CGFloat = 0.5) {
        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        NSGradient(colors: [NSColor.white.withAlphaComponent(alpha), NSColor.white.withAlphaComponent(0)])?
            .draw(in: NSRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2), angle: -90)
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: ControlDeck (same look as BatteryGraphic in the panel, scaled to the menu bar)

    /// Panel graphic is a 72×34 body + 4×12 nub with a 2pt outline and 4pt fill inset.
    /// Here: 32×15 body (≈0.44×), proportions kept. Outline/nub use labelColor so they follow
    /// the menu bar's light/dark appearance at draw time.
    private static func drawPanel(_ l: BatteryLevel, _ showPercent: Bool) {
        let body = NSRect(x: 1.5, y: 1.5, width: 32, height: 15)
        let outline = NSBezierPath(roundedRect: body.insetBy(dx: 0.5, dy: 0.5), xRadius: 3.6, yRadius: 3.6)
        NSColor.labelColor.withAlphaComponent(0.4).setStroke()
        outline.lineWidth = 1
        outline.stroke()

        // Nub: rounded on the outside edge only, like UnevenRoundedRectangle in the panel.
        let nubRect = NSRect(x: body.maxX + 1, y: body.midY - 2.7, width: 1.9, height: 5.4)
        let nub = NSBezierPath()
        nub.move(to: NSPoint(x: nubRect.minX, y: nubRect.minY))
        nub.line(to: NSPoint(x: nubRect.maxX - 1.1, y: nubRect.minY))
        nub.appendArc(withCenter: NSPoint(x: nubRect.maxX - 1.1, y: nubRect.minY + 1.1), radius: 1.1,
                      startAngle: 270, endAngle: 360)
        nub.line(to: NSPoint(x: nubRect.maxX, y: nubRect.maxY - 1.1))
        nub.appendArc(withCenter: NSPoint(x: nubRect.maxX - 1.1, y: nubRect.maxY - 1.1), radius: 1.1,
                      startAngle: 0, endAngle: 90)
        nub.line(to: NSPoint(x: nubRect.minX, y: nubRect.maxY))
        nub.close()
        NSColor.labelColor.withAlphaComponent(0.4).setFill()
        nub.fill()

        // Fill: same colour rules as BatteryGraphic, with SwiftUI's `.gradient` look (lighter top).
        let color: NSColor = l.lowPower ? .systemYellow
            : (l.percent <= 10 && !l.pluggedIn) ? .systemRed
            : (l.percent <= 20 && !l.pluggedIn) ? .systemOrange
            : .systemGreen
        let inner = body.insetBy(dx: 2.2, dy: 2.2)
        if fraction(l) > 0 {
            let r = NSRect(x: inner.minX, y: inner.minY, width: max(2.4, inner.width * fraction(l)), height: inner.height)
            NSGradient(colors: [lighter(color, 0.22), color])?
                .draw(in: NSBezierPath(roundedRect: r, xRadius: 2, yRadius: 2), angle: -90)
        }

        drawLabel(l, showPercent, in: body, fontSize: 9.5)
    }

    // MARK: System (monochrome, matches the built-in macOS battery)

    /// Template image: faint outline + nub, solid charge fill, and the percentage / bolt punched out
    /// of the battery so it reads over both the filled and empty parts in any menu bar tint.
    private static func drawSystem(_ l: BatteryLevel, _ showPercent: Bool) {
        let body = showPercent ? NSRect(x: 2.5, y: 2.5, width: 30, height: 13)
                               : NSRect(x: 5, y: 3.5, width: 25, height: 11)
        let radius: CGFloat = showPercent ? 4 : 3.4

        // Outline and nub at reduced opacity, like the system icon.
        NSColor.black.withAlphaComponent(0.4).setStroke()
        let outline = NSBezierPath(roundedRect: body.insetBy(dx: 0.5, dy: 0.5), xRadius: radius - 0.5, yRadius: radius - 0.5)
        outline.lineWidth = 1
        outline.stroke()
        NSColor.black.withAlphaComponent(0.4).setFill()
        let nub = NSRect(x: body.maxX + 1, y: body.midY - 2.2, width: 1.6, height: 4.4)
        let nubPath = NSBezierPath()
        nubPath.appendRoundedRect(nub, xRadius: 0.8, yRadius: 0.8)
        nubPath.fill()

        // Solid fill.
        let inner = body.insetBy(dx: 2, dy: 2)
        if fraction(l) > 0 {
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: inner.minX, y: inner.minY, width: max(2, inner.width * fraction(l)),
                                             height: inner.height), xRadius: radius - 2, yRadius: radius - 2).fill()
        }

        // Punch-out label (rendered to an image, then composited destination-out).
        var parts: [NSImage] = []
        if l.charging || (l.pluggedIn && !showPercent),
           let bolt = symbol(l.charging ? "bolt.fill" : "powerplug.fill", size: showPercent ? 8.5 : 9, color: .black) {
            parts.append(bolt)
        }
        if showPercent {
            let font = NSFont.systemFont(ofSize: 9.5, weight: .bold)
            let text = NSAttributedString(string: "\(l.percent)", attributes: [.font: font, .foregroundColor: NSColor.black])
            let size = text.size()
            parts.append(NSImage(size: size, flipped: false) { _ in
                text.draw(at: .zero)
                return true
            })
        }
        guard !parts.isEmpty else { return }
        let total = parts.reduce(0) { $0 + $1.size.width } + CGFloat(parts.count - 1)
        var x = body.midX - total / 2
        for part in parts {
            let r = NSRect(x: x, y: body.midY - part.size.height / 2, width: part.size.width, height: part.size.height)
            // Thin halo cut first so the glyph stays legible where it crosses the fill edge.
            part.draw(in: r.insetBy(dx: -0.7, dy: -0.7), from: .zero, operation: .destinationOut, fraction: 1)
            if fraction(l) * inner.width + inner.minX < r.maxX {
                // Over the empty part: draw the glyph solid so it doesn't vanish.
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(rect: NSRect(x: inner.minX + inner.width * fraction(l), y: body.minY,
                                          width: body.maxX, height: body.height)).addClip()
                part.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1)
                NSGraphicsContext.restoreGraphicsState()
            }
            x += part.size.width + 1
        }
    }

    // MARK: iOS 4 Classic (black glass tube, glowing green liquid, chrome rims)

    private static func drawIOS4(_ l: BatteryLevel, _ showPercent: Bool) {
        let low = !l.pluggedIn && l.percent <= 20
        let base: (CGFloat, CGFloat, CGFloat) = low ? (0.95, 0.18, 0.15) : (0.25, 0.92, 0.22)
        func c(_ k: CGFloat, _ a: CGFloat = 1) -> NSColor {
            // k > 1 lightens toward white, k < 1 darkens.
            let mix: (CGFloat) -> CGFloat = { v in k >= 1 ? v + (1 - v) * (k - 1) : v * k }
            return NSColor(calibratedRed: mix(base.0), green: mix(base.1), blue: mix(base.2), alpha: a)
        }

        let tube = NSRect(x: 2, y: 2.5, width: 30.5, height: 13)
        let tubePath = NSBezierPath(roundedRect: tube, xRadius: 2.2, yRadius: 2.2)

        // Clear glass tube: mostly transparent so the menu bar shows through, with a faint
        // white body and darker lower edge to give it volume.
        NSGraphicsContext.saveGraphicsState()
        shadow(NSColor.black.withAlphaComponent(0.3), blur: 1.2, y: -0.4).set()
        NSColor.white.withAlphaComponent(0.06).setFill()
        tubePath.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0.04),
                            NSColor.white.withAlphaComponent(0.02), NSColor.black.withAlphaComponent(0.12)],
                   atLocations: [0, 0.4, 0.75, 1], colorSpace: .deviceRGB)?.draw(in: tubePath, angle: -90)

        // Glowing liquid with the iOS 4 banding: pale top, bright core stripe, deep bottom.
        let liquidArea = NSRect(x: tube.minX + 2.4, y: tube.minY + 1, width: tube.width - 4.8, height: tube.height - 2)
        if fraction(l) > 0 {
            let liquid = NSRect(x: liquidArea.minX, y: liquidArea.minY,
                                width: max(2, liquidArea.width * fraction(l)), height: liquidArea.height)
            let liquidPath = NSBezierPath(rect: liquid)
            NSGraphicsContext.saveGraphicsState()
            shadow(c(1, 0.85), blur: 3).set()
            NSGradient(colors: [c(1.55), c(1.1), c(0.95), c(1.35), c(0.75), c(0.5)],
                       atLocations: [0, 0.18, 0.42, 0.58, 0.8, 1], colorSpace: .deviceRGB)?
                .draw(in: liquidPath, angle: -90)
            NSGraphicsContext.restoreGraphicsState()
            // Bright leading edge where the liquid ends.
            NSGradient(colors: [c(1, 0), c(1.6, 0.8)])?
                .draw(in: NSRect(x: liquid.maxX - 2, y: liquid.minY, width: 2, height: liquid.height), angle: 0)
        }

        // Glass highlight across the top third.
        NSGraphicsContext.saveGraphicsState()
        tubePath.addClip()
        NSGradient(colors: [NSColor.white.withAlphaComponent(0.45), NSColor.white.withAlphaComponent(0)])?
            .draw(in: NSRect(x: tube.minX, y: tube.maxY - 4.2, width: tube.width, height: 3.6), angle: -90)
        NSGraphicsContext.restoreGraphicsState()

        // Chrome rims at both ends of the tube, dark terminal with a chrome edge.
        metal(NSRect(x: tube.minX, y: tube.minY, width: 2.3, height: tube.height), radius: 1)
        metal(NSRect(x: tube.maxX - 2.3, y: tube.minY, width: 2.3, height: tube.height), radius: 1)
        let terminal = NSBezierPath(roundedRect: NSRect(x: tube.maxX + 0.2, y: tube.midY - 3, width: 3, height: 6),
                                    xRadius: 1, yRadius: 1)
        NSGradient(colors: [NSColor(white: 0.55, alpha: 1), NSColor(white: 0.15, alpha: 1), NSColor(white: 0.35, alpha: 1)])?
            .draw(in: terminal, angle: -90)
        NSColor.black.withAlphaComponent(0.5).setStroke()
        terminal.lineWidth = 0.5
        terminal.stroke()
        // Glass edges: bright rim inside, dark hairline outside so it reads on light menu bars.
        NSColor.white.withAlphaComponent(0.55).setStroke()
        tubePath.lineWidth = 0.7
        tubePath.stroke()
        NSColor.black.withAlphaComponent(0.3).setStroke()
        let outerEdge = NSBezierPath(roundedRect: tube.insetBy(dx: -0.45, dy: -0.45), xRadius: 2.6, yRadius: 2.6)
        outerEdge.lineWidth = 0.5
        outerEdge.stroke()

        drawLabel(l, showPercent, in: tube)
    }

    // MARK: 1. Glass (frosted shell, gradient fill, gloss)

    private static func drawGlass(_ l: BatteryLevel, _ showPercent: Bool) {
        let body = NSRect(x: 1.5, y: 1.5, width: 31, height: 15)
        let colors = tint(l)
        let shell = drawFrostedShell(body, radius: 4.8, tint: colors[0])

        let inner = body.insetBy(dx: 2, dy: 2)
        if fraction(l) > 0 {
            let r = NSRect(x: inner.minX, y: inner.minY, width: max(3, inner.width * fraction(l)), height: inner.height)
            let fill = NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3)
            NSGradient(colors: colors)?.draw(in: fill, angle: 0)
            NSGraphicsContext.saveGraphicsState()
            fill.addClip()
            NSGradient(colors: [NSColor.white.withAlphaComponent(0), NSColor.white.withAlphaComponent(0.25)])?
                .draw(in: NSRect(x: r.maxX - 6, y: r.minY, width: 6, height: r.height), angle: 0)
            NSGraphicsContext.restoreGraphicsState()
        }
        gloss(shell, body)
        drawFrostedRim(shell, body, radius: 4.8)
        drawGlassNub(body)
        drawLabel(l, showPercent, in: body)
    }

    // MARK: 2. Cells (frosted shell holding 5 glossy charge cells)

    private static func drawCells(_ l: BatteryLevel, _ showPercent: Bool) {
        let body = NSRect(x: 1.5, y: 1.5, width: 31, height: 15)
        let color = cellTint(l)
        let shell = drawFrostedShell(body, radius: 4.8, tint: color)

        let inner = body.insetBy(dx: 2.2, dy: 2.2)
        let count = 5
        let gap: CGFloat = 1.1
        let cellW = (inner.width - gap * CGFloat(count - 1)) / CGFloat(count)
        let filled = fraction(l) * CGFloat(count)
        for i in 0..<count {
            let cell = NSRect(x: inner.minX + CGFloat(i) * (cellW + gap), y: inner.minY, width: cellW, height: inner.height)
            let path = NSBezierPath(roundedRect: cell, xRadius: 1.8, yRadius: 1.8)
            NSColor.white.withAlphaComponent(0.13).setFill()
            path.fill()
            let f = min(max(filled - CGFloat(i), 0), 1)
            guard f > 0 else { continue }
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            let lit = NSRect(x: cell.minX, y: cell.minY, width: cell.width * f, height: cell.height)
            NSGradient(colors: [lighter(color, 0.35), color, darker(color, 0.25)])?.draw(in: lit, angle: -90)
            // Rounded-top highlight on each cell, like the reference's stacked pucks.
            NSColor.white.withAlphaComponent(0.35).setFill()
            NSRect(x: lit.minX, y: lit.maxY - 1.6, width: lit.width, height: 0.9).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        gloss(shell, body, alpha: 0.4)
        drawFrostedRim(shell, body, radius: 4.8)
        drawGlassNub(body)
        drawLabel(l, showPercent, in: body)
    }

    // MARK: 3. Cylinder (chrome caps, smoked-glass tube, liquid fill)

    private static func metal(_ rect: NSRect, radius: CGFloat) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        let colors = [NSColor(white: 0.55, alpha: 1), NSColor(white: 0.97, alpha: 1),
                      NSColor(white: 0.72, alpha: 1), NSColor(white: 0.38, alpha: 1)]
        NSGradient(colors: colors, atLocations: [0, 0.3, 0.6, 1], colorSpace: .deviceRGB)?.draw(in: path, angle: -90)
        NSColor.black.withAlphaComponent(0.35).setStroke()
        path.lineWidth = 0.5
        path.stroke()
    }

    private static func drawCylinder(_ l: BatteryLevel, _ showPercent: Bool) {
        let color = tint(l)[1]
        let tube = NSRect(x: 4.2, y: 2, width: 26.6, height: 14)

        // Soft shadow under the whole cell.
        NSGraphicsContext.saveGraphicsState()
        shadow(NSColor.black.withAlphaComponent(0.4), blur: 1.6, y: -0.6).set()
        NSColor.black.withAlphaComponent(0.3).setFill()
        NSBezierPath(roundedRect: NSRect(x: 1, y: 1.5, width: 33, height: 15), xRadius: 2.5, yRadius: 2.5).fill()
        NSGraphicsContext.restoreGraphicsState()

        // Smoked-glass tube.
        let tubePath = NSBezierPath(rect: tube)
        NSGradient(colors: [NSColor(white: 0.25, alpha: 0.75), NSColor(white: 0.05, alpha: 0.9),
                            NSColor(white: 0.15, alpha: 0.85)])?.draw(in: tubePath, angle: -90)

        // Liquid: cylindrical shading top→bottom.
        if fraction(l) > 0 {
            let liquid = NSRect(x: tube.minX, y: tube.minY, width: max(2, tube.width * fraction(l)), height: tube.height)
            NSGradient(colors: [lighter(color, 0.55), lighter(color, 0.15), color, darker(color, 0.45)],
                       atLocations: [0, 0.25, 0.55, 1], colorSpace: .deviceRGB)?
                .draw(in: NSBezierPath(rect: liquid), angle: -90)
            // Meniscus at the liquid surface.
            NSColor.white.withAlphaComponent(0.35).setFill()
            NSRect(x: liquid.maxX - 0.8, y: liquid.minY + 1, width: 0.8, height: liquid.height - 2).fill()
        }
        // Specular stripe along the top of the tube.
        NSGradient(colors: [NSColor.white.withAlphaComponent(0.7), NSColor.white.withAlphaComponent(0)])?
            .draw(in: NSRect(x: tube.minX, y: tube.maxY - 4, width: tube.width, height: 3), angle: -90)

        // Chrome caps + terminal.
        metal(NSRect(x: 1, y: 1.5, width: 3.6, height: 15), radius: 1.6)
        metal(NSRect(x: 30.4, y: 1.5, width: 3.2, height: 15), radius: 1.4)
        metal(NSRect(x: 33.4, y: 6, width: 3.2, height: 6), radius: 1.3)

        drawLabel(l, showPercent, in: tube)
    }

    // MARK: 4. Outline (monochrome template; double contour like the reference)

    private static func drawOutline(_ l: BatteryLevel, _ showPercent: Bool) {
        NSColor.black.setStroke()
        NSColor.black.setFill()
        let x0: CGFloat = showPercent ? 25 : 1.5
        let body = NSRect(x: x0, y: 2, width: 31, height: 14)

        let outer = NSBezierPath(roundedRect: body, xRadius: 4.6, yRadius: 4.6)
        outer.lineWidth = 1.3
        outer.stroke()
        // Second, inner contour: faint, gives the double-line look at menu bar size.
        let innerLine = NSBezierPath(roundedRect: body.insetBy(dx: 1.6, dy: 1.6), xRadius: 3.2, yRadius: 3.2)
        innerLine.lineWidth = 0.5
        NSColor.black.withAlphaComponent(0.35).setStroke()
        innerLine.stroke()

        let inner = body.insetBy(dx: 2.6, dy: 2.6)
        if fraction(l) > 0 {
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: inner.minX, y: inner.minY, width: max(2.5, inner.width * fraction(l)),
                                             height: inner.height), xRadius: 2.2, yRadius: 2.2).fill()
        }
        NSColor.black.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: NSRect(x: body.maxX + 1, y: body.midY - 2.8, width: 2.4, height: 5.6),
                     xRadius: 1.1, yRadius: 1.1).fill()

        // Charging bolt knocked out of the battery so it reads in any tint.
        if l.charging || l.pluggedIn, let glyph = symbol(l.charging ? "bolt.fill" : "powerplug.fill", size: 10, color: .black) {
            let r = NSRect(x: body.midX - glyph.size.width / 2, y: body.midY - glyph.size.height / 2,
                           width: glyph.size.width, height: glyph.size.height)
            glyph.draw(in: r.insetBy(dx: -1.2, dy: -1.2), from: .zero, operation: .destinationOut, fraction: 1)
            glyph.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1)
            glyph.draw(in: r.insetBy(dx: 0.6, dy: 0.6), from: .zero, operation: .destinationOut, fraction: 1)
        }
        if showPercent {
            let text = NSAttributedString(string: "\(l.percent)%", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.black,
            ])
            let size = text.size()
            text.draw(at: NSPoint(x: x0 - 2 - size.width, y: 9 - size.height / 2))
        }
    }

    // MARK: 5. Neon (dark capsule, glowing outline and charge)

    private static func drawNeon(_ l: BatteryLevel, _ showPercent: Bool) {
        let color = tint(l)[1]
        let body = NSRect(x: 2, y: 2, width: 30, height: 14)
        let capsule = NSBezierPath(roundedRect: body, xRadius: 7, yRadius: 7)

        // Transparent body: just a whisper of the neon colour so the empty part still reads as glass.
        color.withAlphaComponent(0.08).setFill()
        capsule.fill()

        let inner = body.insetBy(dx: 2.3, dy: 2.3)
        if fraction(l) > 0 {
            let r = NSRect(x: inner.minX, y: inner.minY, width: max(inner.height, inner.width * fraction(l)), height: inner.height)
            let fill = NSBezierPath(roundedRect: r, xRadius: inner.height / 2, yRadius: inner.height / 2)
            NSGraphicsContext.saveGraphicsState()
            shadow(color.withAlphaComponent(0.9), blur: 3).set()
            NSGradient(colors: [darker(color, 0.2), lighter(color, 0.25)])?.draw(in: fill, angle: 0)
            NSGraphicsContext.restoreGraphicsState()
        }

        NSGraphicsContext.saveGraphicsState()
        shadow(color, blur: 2.5).set()
        color.setStroke()
        capsule.lineWidth = 1.1
        capsule.stroke()
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: body.maxX + 1.4, y: body.midY - 2.5, width: 2.2, height: 5),
                     xRadius: 1, yRadius: 1).fill()
        NSGraphicsContext.restoreGraphicsState()

        drawLabel(l, showPercent, in: body, color: .white, glow: shadow(color, blur: 2), fontSize: 9.5)
    }
}
