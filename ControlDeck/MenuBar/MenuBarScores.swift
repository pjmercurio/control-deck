import AppKit

/// Games pinned from the Sports section, for the menu bar label. Each team is its logo with its
/// score below; the game's status (clock, "Half", "Final", start time) sits between them.
enum MenuBarScores {
    /// `fontSize` is the status text's size; scores are drawn a little larger and bold.
    static func image(_ games: [SportsScores.Game], logos: [URL: NSImage], fontSize: CGFloat) -> NSImage? {
        guard !games.isEmpty else { return nil }
        let scoreFont = NSFont.monospacedDigitSystemFont(ofSize: fontSize + 0.5, weight: .bold)
        let statusFont = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .medium)
        let height: CGFloat = 22
        let logoSize: CGFloat = 15
        let gap: CGFloat = 5, gameGap: CGFloat = 11

        func text(_ s: String, _ f: NSFont, _ c: NSColor) -> NSAttributedString {
            NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c])
        }

        /// A team's logo (or abbreviation, until the logo loads) over its score.
        struct Side {
            let logo: NSImage?
            let abbreviation: NSAttributedString
            let score: NSAttributedString?
            var width: CGFloat {
                max(logo != nil ? 15 : ceil(abbreviation.size().width), ceil(score?.size().width ?? 0))
            }
        }

        struct Layout {
            let away: Side
            let home: Side
            let status: NSAttributedString
            let live: Bool
            var middle: CGFloat { ceil(status.size().width) }
        }

        func side(_ team: SportsScores.Team, _ game: SportsScores.Game) -> Side {
            let dim = game.phase == .final && !team.isWinner && (game.away.isWinner || game.home.isWinner)
            return Side(logo: team.logo.flatMap { logos[$0] },
                        abbreviation: text(team.abbreviation, statusFont, .labelColor),
                        score: game.phase == .scheduled ? nil
                            : text(team.score ?? "0", scoreFont, dim ? .secondaryLabelColor : .labelColor))
        }

        let layouts = games.map { game -> Layout in
            let status: String
            switch game.phase {
            case .scheduled: status = game.start.formatted(date: .omitted, time: .shortened)
            default:
                let detail = game.detail.replacingOccurrences(of: " - ", with: " ")
                status = detail.caseInsensitiveCompare("Halftime") == .orderedSame ? "Half" : detail
            }
            let live = game.phase == .live
            return Layout(away: side(game.away, game), home: side(game.home, game),
                          status: text(status, statusFont, live ? .labelColor : .secondaryLabelColor),
                          live: live)
        }

        let total = layouts.reduce(0) { $0 + $1.away.width + gap + $1.middle + gap + $1.home.width }
            + gameGap * CGFloat(layouts.count - 1)

        func draw(_ s: Side, at x: CGFloat) {
            let w = s.width
            // Logo on the top half, score on the bottom; with no score yet, the logo is centred.
            let logoTop: CGFloat = s.score == nil ? (height + logoSize) / 2 : height + 1
            if let logo = s.logo {
                let rect = NSRect(x: x + (w - logoSize) / 2, y: logoTop - logoSize, width: logoSize, height: logoSize)
                logo.draw(in: rect)
            } else {
                let size = s.abbreviation.size()
                s.abbreviation.draw(at: NSPoint(x: x + (w - size.width) / 2, y: logoTop - logoSize / 2 - size.height / 2))
            }
            if let score = s.score {
                let size = score.size()
                score.draw(at: NSPoint(x: x + (w - size.width) / 2, y: -1.5))
            }
        }

        let image = NSImage(size: NSSize(width: ceil(total), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for l in layouts {
                draw(l.away, at: x)
                x += l.away.width + gap

                let size = l.status.size()
                l.status.draw(at: NSPoint(x: x, y: (height - size.height) / 2))
                x += l.middle + gap

                draw(l.home, at: x)
                x += l.home.width + gameGap
            }
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = games.map {
            "\($0.away.abbreviation) \($0.away.score ?? "") \($0.home.abbreviation) \($0.home.score ?? "") \($0.detail)"
        }.joined(separator: ", ")
        return image
    }
}
