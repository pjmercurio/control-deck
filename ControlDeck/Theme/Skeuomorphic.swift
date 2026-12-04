import SwiftUI

// MARK: - Theme setting + environment

enum PanelTheme: String, CaseIterable, Identifiable {
    case standard, skeuomorphic, wood   // "skeuomorphic" raw value kept for saved settings (= metal)
    var id: String { rawValue }
    var title: String {
        switch self {
        case .standard:     return "Standard"
        case .skeuomorphic: return "Skeuomorphic – Brushed Metal"
        case .wood:         return "Skeuomorphic – Wood"
        }
    }
    var skin: PanelSkin {
        switch self {
        case .standard:     return .standard
        case .skeuomorphic: return .metal
        case .wood:         return .wood
        }
    }
}

enum PanelSkin {
    case standard, metal, wood

    /// Text/colour scheme that reads on this surface.
    var colorScheme: ColorScheme? {
        switch self {
        case .standard: return nil
        case .metal:    return .light
        case .wood:     return .dark
        }
    }
}

private struct PanelSkinKey: EnvironmentKey {
    static let defaultValue = PanelSkin.standard
}

extension EnvironmentValues {
    var panelSkin: PanelSkin {
        get { self[PanelSkinKey.self] }
        set { self[PanelSkinKey.self] = newValue }
    }
    /// Any textured (non-standard) theme.
    var skeuomorphic: Bool { panelSkin != .standard }
}

/// Deterministic pseudo-random numbers so textures don't shimmer between redraws.
private struct SeededRandom {
    var seed: UInt64
    mutating func next() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 33) / Double(UInt32.max)
    }
}

// MARK: - Panel surfaces

struct PanelBackground: View {
    @Environment(\.panelSkin) private var skin

    var body: some View {
        switch skin {
        case .standard: Color.clear
        case .metal:    BrushedMetalSurface()
        case .wood:     WalnutSurface()
        }
    }
}

/// Brushed aluminium: vertical falloff, fine horizontal grain, diagonal sheen, bevelled edge.
struct BrushedMetalSurface: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.86), Color(white: 0.78), Color(white: 0.83), Color(white: 0.74)],
                           startPoint: .top, endPoint: .bottom)
            Canvas { ctx, size in
                var rng = SeededRandom(seed: 0x9E3779B97F4A7C15)
                var y: CGFloat = 0
                while y < size.height {
                    let alpha = 0.03 + rng.next() * 0.07
                    let light = rng.next() > 0.5
                    ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.5)),
                             with: .color(light ? Color.white.opacity(alpha * 1.6) : Color.black.opacity(alpha)))
                    y += 0.5 + CGFloat(rng.next()) * 1.2
                }
            }
            LinearGradient(colors: [.clear, Color.white.opacity(0.28), .clear],
                           startPoint: UnitPoint(x: 0, y: 0.15), endPoint: UnitPoint(x: 1, y: 0.55))
                .blendMode(.screen)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.9), Color.black.opacity(0.35)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
        }
    }
}

/// Oiled walnut: warm base, long wavy grain lines with light/dark streaks, a couple of soft
/// figure patches, satin varnish sheen and a bevelled edge.
struct WalnutSurface: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.40, green: 0.23, blue: 0.13),
                                    Color(red: 0.31, green: 0.17, blue: 0.09),
                                    Color(red: 0.36, green: 0.20, blue: 0.11),
                                    Color(red: 0.26, green: 0.14, blue: 0.07)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { ctx, size in
                var rng = SeededRandom(seed: 0xC0FFEE1234)
                // Grain: wavy near-horizontal lines.
                var y: CGFloat = -4
                while y < size.height + 4 {
                    var path = Path()
                    let amplitude = 1.5 + CGFloat(rng.next()) * 3.5
                    let wavelength = 90 + CGFloat(rng.next()) * 140
                    let phase = CGFloat(rng.next()) * .pi * 2
                    path.move(to: CGPoint(x: 0, y: y + sin(phase) * amplitude))
                    var x: CGFloat = 4
                    while x <= size.width {
                        path.addLine(to: CGPoint(x: x, y: y + sin(x / wavelength * .pi * 2 + phase) * amplitude))
                        x += 4
                    }
                    let dark = rng.next() > 0.35
                    let alpha = dark ? 0.10 + rng.next() * 0.22 : 0.04 + rng.next() * 0.08
                    let width = 0.4 + CGFloat(rng.next()) * 1.4
                    ctx.stroke(path, with: .color(dark ? Color(red: 0.12, green: 0.05, blue: 0.02).opacity(alpha)
                                                       : Color(red: 1, green: 0.8, blue: 0.55).opacity(alpha)),
                               lineWidth: width)
                    y += 1.2 + CGFloat(rng.next()) * 3.2
                }
                // Figure: a few soft darker patches.
                for _ in 0..<4 {
                    let w = 60 + CGFloat(rng.next()) * 120
                    let rect = CGRect(x: CGFloat(rng.next()) * size.width - w / 2,
                                      y: CGFloat(rng.next()) * size.height, width: w, height: w * 0.35)
                    ctx.fill(Path(ellipseIn: rect),
                             with: .color(Color(red: 0.15, green: 0.06, blue: 0.02).opacity(0.18)))
                }
            }
            .blur(radius: 0.3)
            // Satin varnish
            LinearGradient(colors: [Color.white.opacity(0.10), .clear, Color.white.opacity(0.06), .clear],
                           startPoint: .top, endPoint: .bottom)
                .blendMode(.screen)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(LinearGradient(colors: [Color(red: 0.75, green: 0.5, blue: 0.3).opacity(0.7),
                                                      Color.black.opacity(0.6)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
        }
    }
}

/// Machined (metal) or routed (wood) groove. Falls back to a normal Divider.
struct GrooveDivider: View {
    @Environment(\.panelSkin) private var skin

    var body: some View {
        switch skin {
        case .standard:
            Divider()
        case .metal:
            VStack(spacing: 0) {
                Rectangle().fill(Color.black.opacity(0.28)).frame(height: 1)
                Rectangle().fill(Color.white.opacity(0.75)).frame(height: 1)
            }
        case .wood:
            VStack(spacing: 0) {
                Rectangle().fill(Color.black.opacity(0.55)).frame(height: 1)
                Rectangle().fill(Color(red: 0.8, green: 0.55, blue: 0.35).opacity(0.35)).frame(height: 1)
            }
        }
    }
}

/// Recessed well behind each fader column — a channel strip on a mixing desk.
struct ChannelWell: ViewModifier {
    @Environment(\.panelSkin) private var skin

    func body(content: Content) -> some View {
        switch skin {
        case .standard:
            content
        case .metal:
            content
                .padding(.vertical, 6).padding(.horizontal, 2)
                .background(well(fill: [Color(white: 0.62), Color(white: 0.74)],
                                 rim: [Color.black.opacity(0.45), Color.white.opacity(0.7)]))
        case .wood:
            content
                .padding(.vertical, 6).padding(.horizontal, 2)
                .background(well(fill: [Color(red: 0.14, green: 0.07, blue: 0.03), Color(red: 0.22, green: 0.12, blue: 0.06)],
                                 rim: [Color.black.opacity(0.8), Color(red: 0.85, green: 0.6, blue: 0.38).opacity(0.4)]))
        }
    }

    private func well(fill: [Color], rim: [Color]) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(LinearGradient(colors: fill, startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(LinearGradient(colors: rim, startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }
}

// MARK: - Engraved / inlaid text

struct Engraved: ViewModifier {
    @Environment(\.panelSkin) private var skin

    func body(content: Content) -> some View {
        switch skin {
        case .standard:
            content
        case .metal:
            // Cut into aluminium: dark, with a highlight on the lower lip.
            content
                .foregroundStyle(Color(white: 0.22))
                .shadow(color: .white.opacity(0.85), radius: 0, x: 0, y: 1)
        case .wood:
            // Cream lettering inlaid in walnut: light, with a dark shadow.
            content
                .foregroundStyle(Color(red: 0.96, green: 0.9, blue: 0.78))
                .shadow(color: .black.opacity(0.7), radius: 0, x: 0, y: 1)
        }
    }
}

extension View {
    func engraved() -> some View { modifier(Engraved()) }
    func channelWell() -> some View { modifier(ChannelWell()) }
}

// MARK: - Hardware controls

struct LED: View {
    let isOn: Bool
    var color: Color = .green
    var size: CGFloat = 5

    var body: some View {
        Circle()
            .fill(isOn
                  ? AnyShapeStyle(RadialGradient(colors: [Color.white, color, color.opacity(0.8)],
                                                 center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: size))
                  : AnyShapeStyle(RadialGradient(colors: [Color(white: 0.45), Color(white: 0.15)],
                                                 center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: size)))
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.4), lineWidth: 0.5))
            .shadow(color: isOn ? color.opacity(0.9) : .clear, radius: isOn ? 3 : 0)
    }
}

/// Face colours for raised hardware: brushed aluminium, or polished brass on the wood theme.
private func keyFace(_ skin: PanelSkin, pressed: Bool) -> [Color] {
    switch skin {
    case .wood:
        return pressed ? [Color(red: 0.62, green: 0.47, blue: 0.22), Color(red: 0.80, green: 0.64, blue: 0.34)]
                       : [Color(red: 0.96, green: 0.83, blue: 0.52), Color(red: 0.70, green: 0.53, blue: 0.25)]
    default:
        return pressed ? [Color(white: 0.68), Color(white: 0.86)]
                       : [Color(white: 0.95), Color(white: 0.72)]
    }
}

private func keyInk(_ skin: PanelSkin) -> Color {
    skin == .wood ? Color(red: 0.25, green: 0.15, blue: 0.05) : Color(white: 0.22)
}

/// Round push button (used small, for the collapsed Dark Mode toggle).
struct MetalButtonFace: View {
    let isOn: Bool
    var diameter: CGFloat = 38
    @Environment(\.panelSkin) private var skin

    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors: skin == .wood
                                         ? [Color(red: 1, green: 0.9, blue: 0.62), Color(red: 0.45, green: 0.32, blue: 0.12)]
                                         : [Color(white: 0.98), Color(white: 0.5)],
                                         startPoint: .top, endPoint: .bottom))
            Circle()
                .inset(by: diameter * 0.08)
                .fill(LinearGradient(colors: keyFace(skin, pressed: isOn), startPoint: .top, endPoint: .bottom))
            Circle()
                .inset(by: diameter * 0.08)
                .strokeBorder(Color.black.opacity(isOn ? 0.35 : 0.15), lineWidth: isOn ? 1.2 : 0.5)
        }
        .frame(width: diameter, height: diameter)
        .shadow(color: .black.opacity(isOn ? 0.15 : 0.4), radius: isOn ? 0.5 : 1.5, y: isOn ? 0.5 : 1.5)
    }
}

/// Wide rectangular hardware key with an LED in the corner — fills a toggle column
/// (Dark Mode / Night Shift / True Tone). Looks pressed in when on.
struct HardwareKey: View {
    let symbol: String
    let title: String
    let isOn: Bool
    var ledColor: Color = .green
    @Environment(\.panelSkin) private var skin

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .textCase(.uppercase)
                .tracking(0.3)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(keyInk(skin))
        .shadow(color: .white.opacity(skin == .wood ? 0.35 : 0.7), radius: 0, y: 1)
        .frame(maxWidth: .infinity)
        .frame(height: 46)
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(LinearGradient(colors: keyFace(skin, pressed: isOn), startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(LinearGradient(colors: isOn ? [Color.black.opacity(0.45), Color.white.opacity(0.3)]
                                                              : [Color.white.opacity(0.8), Color.black.opacity(0.35)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .shadow(color: .black.opacity(isOn ? 0.1 : 0.45), radius: isOn ? 0.5 : 1.5, y: isOn ? 0.5 : 2)
        }
        .overlay(alignment: .topLeading) {
            LED(isOn: isOn, color: ledColor, size: 5).padding(5)
        }
        .offset(y: isOn ? 1 : 0)
        .animation(.easeOut(duration: 0.08), value: isOn)
    }
}

/// Small raised key for chips ("Auto" / "Set…"): plastic on metal, ivory on wood; backlit amber when on.
struct PlasticKey: View {
    let title: String
    let isOn: Bool
    @Environment(\.panelSkin) private var skin

    private var faceOff: [Color] {
        skin == .wood ? [Color(red: 0.97, green: 0.93, blue: 0.82), Color(red: 0.82, green: 0.74, blue: 0.58)]
                      : [Color(white: 0.97), Color(white: 0.78)]
    }

    var body: some View {
        Text(title)
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .textCase(.uppercase)
            .tracking(0.4)
            .foregroundStyle(isOn ? Color(red: 1, green: 0.78, blue: 0.3)
                                  : (skin == .wood ? Color(red: 0.3, green: 0.2, blue: 0.1) : Color(white: 0.25)))
            .shadow(color: isOn ? Color.orange.opacity(0.9) : .white.opacity(0.7), radius: isOn ? 2 : 0, y: isOn ? 0 : 1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(LinearGradient(colors: isOn ? [Color(white: 0.25), Color(white: 0.12)] : faceOff,
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.4), lineWidth: 0.6))
                    .shadow(color: .black.opacity(0.4), radius: 0.8, y: 1)
            }
    }
}
