import SwiftUI

/// Today's scores for each league chosen in the section's settings menu. Clicking a game opens
/// it on ESPN.
/// How the Sports section lays out a league's games.
enum SportsLayout: String, CaseIterable {
    case vertical, horizontal
    static let key = "sportsLayout"

    var name: String { self == .vertical ? "Vertical List" : "Horizontal Cards" }
    var symbol: String { self == .vertical ? "list.bullet" : "rectangle.split.3x1" }
}

struct SportsContent: View {
    @ObservedObject var scores: SportsScores
    @AppStorage(SportsScores.leaguesKey) private var leaguesRaw = SportsScores.defaultLeagues
    @AppStorage(SportsLayout.key) private var layout: SportsLayout = .vertical

    /// How far the card strip reaches into the panel's 14 pt side margins.
    private static let bleed: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let leagues = scores.leagues
            if leagues.isEmpty {
                Text("Choose leagues with the gear button.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            // Only the Sports menu bar item leads with its pinned games' details.
            ForEach(DetachableSection.sports.isDetached ? scores.pinnedEntries : [], id: \.game.id) { entry in
                PinnedGame(game: entry.game, league: entry.league, logos: scores.logos)
            }
            ForEach(leagues) { league in
                leagueBlock(league)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { scores.sectionShown = true }
        .onDisappear { scores.sectionShown = false }
    }

    @ViewBuilder
    private func leagueBlock(_ league: SportsScores.League) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: league.symbol).font(.system(size: 9))
                Text(league.name.uppercased()).font(.system(size: 9.5, weight: .semibold))
            }
            .foregroundStyle(.secondary)
            .padding(.bottom, 1)

            if let all = scores.games[league] {
                // In the Sports menu bar item, games shown at the top aren't repeated below.
                let games = DetachableSection.sports.isDetached ? all.filter { !scores.isPinned($0) } : all
                if all.isEmpty {
                    note("No games today")
                }
                if layout == .horizontal, !games.isEmpty {
                    // Scrolls sideways with a trackpad, or Shift + scroll wheel.
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(games) { game in
                                GameCard(game: game, league: league, logos: scores.logos)
                            }
                        }
                        .padding(.vertical, 1)
                        // Starts and ends in line with the column, so no card sits under a fade.
                        .padding(.horizontal, Self.bleed)
                    }
                    // Runs out into the panel's side margins, where the ends fade, so cards
                    // scroll out of sight there instead of being clipped at the column's edge.
                    .frame(width: ControlPanelView.contentWidth + 2 * Self.bleed)
                    .mask(EdgeFade(width: Self.bleed))
                    .padding(.horizontal, -Self.bleed)
                } else {
                    ForEach(games) { game in
                        GameRow(game: game, league: league, logos: scores.logos)
                    }
                }
            } else if scores.failed.contains(league) {
                note("Couldn't load scores")
            } else {
                note("Loading…")
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.tertiary).padding(.leading, 2)
    }
}

private struct GameRow: View {
    let game: SportsScores.Game
    let league: SportsScores.League
    let logos: [URL: NSImage]
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            side(game.away)
            Text("@").font(.system(size: 9)).foregroundStyle(.tertiary).frame(width: 16)
            side(game.home)
            Spacer(minLength: 6)
            status
        }
        .padding(.horizontal, 4)
        .frame(height: 20)
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(hovering ? 0.08 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .modifier(OpensGameDetails(game: game, league: league, logos: logos))
    }

    private func side(_ team: SportsScores.Team) -> some View {
        TeamLine(team: team, game: game, logos: logos)
    }

    private var status: some View { GameStatus(game: game) }
}

/// Logo, abbreviation and score; in a finished game the loser dims (a tie leaves both alike).
private struct TeamLine: View {
    let team: SportsScores.Team
    let game: SportsScores.Game
    let logos: [URL: NSImage]

    var body: some View {
        let dim = game.phase == .final && !team.isWinner && (game.away.isWinner || game.home.isWinner)
        HStack(spacing: 4) {
            Group {
                if let url = team.logo, let image = logos[url] {
                    Image(nsImage: image).resizable().interpolation(.high)
                } else {
                    Circle().fill(Color.secondary.opacity(0.2))
                }
            }
            .frame(width: 14, height: 14)
            HStack(spacing: 3) {
                Text(team.abbreviation)
                    .font(.system(size: 11, weight: .medium))
                if game.hasBall(team) { FootballMark().frame(width: 8, height: 5) }
            }
            .frame(width: 38, alignment: .leading)
            Text(game.phase == .scheduled ? "" : (team.score ?? ""))
                .font(.system(size: 11.5, weight: dim ? .regular : .bold).monospacedDigit())
                .frame(width: 22, alignment: .trailing)
        }
        .foregroundStyle(dim ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
    }
}

/// Live clock with a red dot, the final result, or the local start time.
private struct GameStatus: View {
    let game: SportsScores.Game

    var body: some View {
        switch game.phase {
        case .live:
            HStack(spacing: 3) {
                Circle().fill(Color.red).frame(width: 5, height: 5)
                Text(game.detail)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.red)
            .lineLimit(1)
        case .final:
            Text(game.detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
        case .scheduled:
            Text(game.start == .distantFuture ? game.detail : game.start.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// One game as a small card: status on top, then away and home teams with their scores.
private struct GameCard: View {
    let game: SportsScores.Game
    let league: SportsScores.League
    let logos: [URL: NSImage]
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            GameStatus(game: game)
                .frame(maxWidth: .infinity, alignment: .leading)
            TeamLine(team: game.away, game: game, logos: logos)
            TeamLine(team: game.home, game: game, logos: logos)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(width: 96, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(Color.primary.opacity(hovering ? 0.11 : 0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(game.phase == .live ? Color.red.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 0.75)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .modifier(OpensGameDetails(game: game, league: league, logos: logos))
    }
}

/// Fades the ends of the card strip, hinting there's more to scroll to.
private struct EdgeFade: View {
    let width: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: width)
            Rectangle()
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: width)
        }
    }
}

/// Shown on the collapsed header: how many games are live.
struct SportsBadge: View {
    @ObservedObject var scores: SportsScores

    var body: some View {
        let live = scores.liveCount
        if live > 0 {
            HStack(spacing: 3) {
                Circle().fill(Color.red).frame(width: 5, height: 5)
                Text("\(live) live").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
            }
        }
    }
}

/// The section's settings: which leagues to show. Only reads its own setting, so score updates
/// don't rebuild (and close) the menu while it's open.
struct SportsLeagueMenu: View {
    @AppStorage(SportsScores.leaguesKey) private var leaguesRaw = SportsScores.defaultLeagues
    @AppStorage(SportsLayout.key) private var layout: SportsLayout = .vertical

    var body: some View {
        Picker("Layout", selection: $layout) {
            ForEach(SportsLayout.allCases, id: \.self) { option in
                Label(option.name, systemImage: option.symbol).tag(option)
            }
        }
        .pickerStyle(.inline)
        ForEach(SportsScores.League.groups, id: \.0) { group in
            Section(group.0) {
                ForEach(group.1) { league in
                    Toggle(league.name, isOn: binding(league))
                }
            }
        }
    }

    private func binding(_ league: SportsScores.League) -> Binding<Bool> {
        Binding {
            leaguesRaw.split(separator: ",").contains(Substring(league.rawValue))
        } set: { on in
            var ids = Set(leaguesRaw.split(separator: ",").map(String.init))
            if on { ids.insert(league.rawValue) } else { ids.remove(league.rawValue) }
            leaguesRaw = SportsScores.League.allCases.map(\.rawValue).filter(ids.contains).joined(separator: ",")
        }
    }
}

// MARK: - Details popover

/// Clicking a game opens its details in a popover beside it.
private struct OpensGameDetails: ViewModifier {
    let game: SportsScores.Game
    let league: SportsScores.League
    let logos: [URL: NSImage]
    @State private var shown = false
    /// Observed so the context menu's Show/Remove item follows pin changes made elsewhere.
    @ObservedObject private var scores = SportsScores.shared

    func body(content: Content) -> some View {
        content
            .onTapGesture { shown.toggle() }
            .help("\(game.away.name) at \(game.home.name) — click for details")
            .popover(isPresented: $shown, arrowEdge: .leading) {
                GameDetails(game: game, league: league, logos: logos)
            }
            .contextMenu {
                if scores.isPinned(game) {
                    Button("Remove from Menu Bar") { scores.togglePin(game, league: league) }
                } else {
                    Button("Show in Menu Bar") { scores.togglePin(game, league: league) }
                }
                if let link = game.link {
                    Divider()
                    Button("Open on ESPN") { NSWorkspace.shared.open(link) }
                }
            }
    }
}

/// A game shown in the menu bar, with its full details at the top of the section.
private struct PinnedGame: View {
    let game: SportsScores.Game
    let league: SportsScores.League
    let logos: [URL: NSImage]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: "menubar.rectangle").font(.system(size: 9))
                Text("IN MENU BAR · \(league.name.uppercased())").font(.system(size: 9.5, weight: .semibold))
                Spacer()
                Button { SportsScores.shared.togglePin(game, league: league) } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                }
                .buttonStyle(.plain)
                .help("Remove from Menu Bar")
            }
            .foregroundStyle(.secondary)
            .padding(.bottom, 1)

            GameDetails(game: game, league: league, logos: logos, width: nil, padding: 10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
                .contextMenu {
                    Button("Remove from Menu Bar") { SportsScores.shared.togglePin(game, league: league) }
                    if let link = game.link {
                        Divider()
                        Button("Open on ESPN") { NSWorkspace.shared.open(link) }
                    }
                }
        }
    }
}

private struct GameDetails: View {
    let game: SportsScores.Game
    let league: SportsScores.League
    let logos: [URL: NSImage]
    var width: CGFloat? = 300
    var padding: CGFloat = 14

    var body: some View {
        VStack(spacing: 12) {
            statusLine
            scoreboard
            if let field = game.field { FieldGraphic(game: game, field: field, logos: logos) }
            if !game.away.periods.isEmpty || !game.home.periods.isEmpty { lineScore }
            if !game.moments.isEmpty { moments }
            if let play = game.lastPlay, !play.isEmpty { titled("Last Play") { Text(play) } }
            if !game.away.leaders.isEmpty || !game.home.leaders.isEmpty { leaders }
            if let headline = game.headline { Text(headline).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading) }
            info
        }
        .padding(padding)
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil)
    }

    // MARK: Header

    @ViewBuilder
    private var statusLine: some View {
        HStack(spacing: 4) {
            if game.phase == .live { Circle().fill(Color.red).frame(width: 6, height: 6) }
            Text(game.phase == .scheduled && game.start != .distantFuture
                 ? game.start.formatted(.dateTime.weekday(.wide).hour().minute())
                 : game.longDetail)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(game.phase == .live ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
        .frame(maxWidth: .infinity)
    }

    private var scoreboard: some View {
        HStack(alignment: .center, spacing: 6) {
            teamColumn(game.away)
            Group {
                if game.phase == .scheduled {
                    Text("@").font(.system(size: 16, weight: .medium)).foregroundStyle(.tertiary)
                } else {
                    HStack(spacing: 8) {
                        score(game.away)
                        Text("–").foregroundStyle(.tertiary)
                        score(game.home)
                    }
                    .font(.system(size: 24, weight: .bold).monospacedDigit())
                }
            }
            .fixedSize()
            teamColumn(game.home)
        }
    }

    private func isDimmed(_ team: SportsScores.Team) -> Bool {
        game.phase == .final && !team.isWinner && (game.away.isWinner || game.home.isWinner)
    }

    private func score(_ team: SportsScores.Team) -> some View {
        Text(team.score ?? "0").foregroundStyle(isDimmed(team) ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
    }

    private func teamColumn(_ team: SportsScores.Team) -> some View {
        VStack(spacing: 3) {
            logo(team, size: 34)
                .overlay(alignment: .bottomTrailing) {
                    if game.hasBall(team) {
                        FootballMark().frame(width: 13, height: 8).offset(x: 9, y: 1)
                    }
                }
            Text(team.fullName)
                .font(.system(size: 11, weight: .semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let record = team.record {
                Text(record).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func logo(_ team: SportsScores.Team, size: CGFloat) -> some View {
        if let url = team.logo, let image = logos[url] {
            Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
        } else {
            Circle().fill(Color.secondary.opacity(0.2)).frame(width: size, height: size)
        }
    }

    // MARK: Line score

    /// Periods in regulation; later ones are labelled as overtime.
    private var regulation: Int {
        switch league {
        case .mlb: return 9
        case .nhl: return 3
        case .collegeBasketball: return 2
        case .mls, .premierLeague, .laLiga, .bundesliga, .serieA, .championsLeague: return 2
        default: return 4
        }
    }

    private func periodLabel(_ i: Int) -> String {
        if league == .mlb || i < regulation { return String(i + 1) }
        let extra = i - regulation + 1
        return extra == 1 ? "OT" : "\(extra)OT"
    }

    private var lineScore: some View {
        let count = max(game.away.periods.count, game.home.periods.count)
        return Grid(horizontalSpacing: 0, verticalSpacing: 3) {
            GridRow {
                Text("").frame(maxWidth: .infinity, alignment: .leading)
                ForEach(0..<count, id: \.self) { i in cell(periodLabel(i)) }
                cell("T")
            }
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.secondary)
            Divider()
            ForEach([game.away, game.home], id: \.id) { team in
                GridRow {
                    HStack(spacing: 4) {
                        logo(team, size: 12)
                        Text(team.abbreviation)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(0..<count, id: \.self) { i in
                        cell(i < team.periods.count ? team.periods[i] : "")
                            .foregroundStyle(.secondary)
                    }
                    cell(team.score ?? "", bold: true)
                }
                .font(.system(size: 11).monospacedDigit())
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.05)))
    }

    private func cell(_ text: String, bold: Bool = false) -> some View {
        Text(text).fontWeight(bold ? .bold : nil).frame(width: 22)
    }

    // MARK: Soccer goals and red cards

    private var moments: some View {
        titled("Goals & Red Cards") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(game.moments.enumerated()), id: \.offset) { _, moment in
                    let team = moment.teamID == game.home.id ? game.home : game.away
                    HStack(spacing: 6) {
                        Text(moment.minute).font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(.secondary).frame(width: 30, alignment: .trailing)
                        momentIcon(moment.kind)
                        logo(team, size: 12)
                        Text(moment.player + suffix(moment.kind)).font(.system(size: 11))
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func momentIcon(_ kind: SportsScores.Moment.Kind) -> some View {
        if kind == .redCard {
            RoundedRectangle(cornerRadius: 1.5).fill(Color.red).frame(width: 8, height: 11)
        } else {
            Image(systemName: "soccerball").font(.system(size: 10)).frame(width: 12)
        }
    }

    private func suffix(_ kind: SportsScores.Moment.Kind) -> String {
        switch kind {
        case .ownGoal: return " (OG)"
        case .penalty: return " (pen)"
        default: return ""
        }
    }

    // MARK: Leaders

    private var leaders: some View {
        // Before a game the feed's leaders are season totals ("220/361, 2241 YDS, 16 TD, 6 INT").
        titled(game.phase == .scheduled ? "Season Leaders" : "Leaders") {
            HStack(alignment: .top, spacing: 12) {
                leaderColumn(game.away)
                leaderColumn(game.home)
            }
        }
    }

    private func leaderColumn(_ team: SportsScores.Team) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                logo(team, size: 12)
                Text(team.abbreviation).font(.system(size: 10, weight: .semibold))
            }
            ForEach(team.leaders, id: \.self) { leader in
                if leader.value.contains(",") {
                    // A stat line: the player on top, the numbers below in smaller text.
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            statLabel(leader.stat)
                            Text(leader.player).font(.system(size: 11, weight: .medium)).lineLimit(1)
                        }
                        Text(Self.statLine(leader.value))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 30)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        statLabel(leader.stat)
                        Text(leader.value).font(.system(size: 11, weight: .bold).monospacedDigit())
                        Text(leader.player).font(.system(size: 11)).lineLimit(1)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statLabel(_ stat: String) -> some View {
        Text(stat.uppercased())
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .frame(width: 26, alignment: .leading)
    }

    /// "220/361, 2241 YDS, 16 TD, 6 INT" → "2,241 YDS · 16 TD · 6 INT": drops attempt counts and
    /// separates the rest with dots.
    private static func statLine(_ value: String) -> String {
        value.components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.contains("/") && !$0.isEmpty }
            .map { part in
                let words = part.split(separator: " ", maxSplits: 1).map(String.init)
                guard let n = Int(words[0]) else { return part }
                let unit = words.count > 1 ? words[1] : ""
                return "\(n.formatted()) \(unit)".trimmingCharacters(in: .whitespaces)
            }
            .joined(separator: " · ")
    }

    // MARK: Venue, TV, link

    private var info: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider().padding(.bottom, 2)
            if let venue = game.venue { infoRow("mappin.and.ellipse", venue) }
            if let tv = game.broadcast { infoRow("tv", tv) }
            if let crowd = game.attendance { infoRow("person.3", "\(crowd.formatted()) attendance") }
            if let link = game.link {
                Button {
                    NSWorkspace.shared.open(link)
                } label: {
                    HStack(spacing: 3) {
                        Text("Open on ESPN")
                        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11))
                }
                .buttonStyle(.link)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func infoRow(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).frame(width: 14).foregroundStyle(.secondary)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11))
    }

    private func titled<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            content().font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Football field

/// A flat field with the away end zone on the left and home on the right: the line of scrimmage
/// in blue, the first-down line in yellow, and the team with the ball marked above it by its
/// logo, pointing the way it's going.
private struct FieldGraphic: View {
    let game: SportsScores.Game
    let field: SportsScores.FieldState
    let logos: [URL: NSImage]

    private let fieldHeight: CGFloat = 46
    private let markerHeight: CGFloat = 26

    private var offense: SportsScores.Team {
        field.possessionTeamID == game.home.id ? game.home : game.away
    }
    /// Home attacks the left (away) end zone; away attacks the right.
    private var direction: CGFloat { field.possessionTeamID == game.home.id ? -1 : 1 }
    /// Ball position in yards from the away goal line.
    private var ball: CGFloat { CGFloat(100 - field.yardLine) }
    private var firstDown: CGFloat? {
        field.distance.map { min(100, max(0, ball + direction * CGFloat($0))) }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                stat("Down", field.downText)
                Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 24)
                stat("Ball On", field.ballOn)
            }
            GeometryReader { geo in
                let w = geo.size.width
                let endZone = w * 0.085
                let play = w - 2 * endZone
                let x = { (yards: CGFloat) in endZone + play * yards / 100 }
                ZStack(alignment: .topLeading) {
                    turf(width: w, endZone: endZone, play: play)
                        .offset(y: markerHeight)
                    marker(at: x(ball))
                }
                .overlay(alignment: .topLeading) { yardNumbers(endZone: endZone, play: play) }
            }
            .frame(height: markerHeight + fieldHeight + 12)
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 1) {
            Text(title.uppercased()).font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 13, weight: .semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity)
    }

    private func teamColor(_ team: SportsScores.Team) -> Color {
        team.color.map(Color.init(nsColor:)) ?? .gray
    }

    private func turf(width w: CGFloat, endZone: CGFloat, play: CGFloat) -> some View {
        Canvas { ctx, size in
            let h = size.height
            let x = { (yards: CGFloat) in endZone + play * yards / 100 }
            let rounded = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6)
            ctx.clip(to: rounded)

            // Grass in 10-yard bands.
            for band in 0..<10 {
                let shade = band % 2 == 0 ? 0.36 : 0.40
                ctx.fill(Path(CGRect(x: x(CGFloat(band) * 10), y: 0, width: play / 10 + 0.5, height: h)),
                         with: .color(Color(hue: 0.37, saturation: 0.55, brightness: shade)))
            }
            // End zones in team colours.
            ctx.fill(Path(CGRect(x: 0, y: 0, width: endZone, height: h)), with: .color(teamColor(game.away)))
            ctx.fill(Path(CGRect(x: w - endZone, y: 0, width: endZone, height: h)), with: .color(teamColor(game.home)))

            // Yard lines every 5, with hash marks between.
            for yard in stride(from: 0, through: 100, by: 5) {
                let lx = x(CGFloat(yard))
                var line = Path()
                line.move(to: CGPoint(x: lx, y: 0)); line.addLine(to: CGPoint(x: lx, y: h))
                ctx.stroke(line, with: .color(.white.opacity(yard % 10 == 0 ? 0.55 : 0.25)), lineWidth: yard == 50 ? 1.2 : 0.75)
            }
            for yard in 1..<100 where yard % 5 != 0 {
                let lx = x(CGFloat(yard))
                for y in [h * 0.36, h * 0.64] {
                    ctx.fill(Path(CGRect(x: lx - 0.25, y: y - 1.5, width: 0.5, height: 3)), with: .color(.white.opacity(0.3)))
                }
            }

            // End zone names, turned to read along the end line.
            for (team, cx, angle) in [(game.away, endZone / 2, -90.0), (game.home, w - endZone / 2, 90.0)] {
                var c = ctx
                c.translateBy(x: cx, y: h / 2)
                c.rotate(by: .degrees(angle))
                c.draw(Text(team.abbreviation).font(.system(size: 10, weight: .heavy)).foregroundColor(.white.opacity(0.9)),
                       at: .zero)
            }

            // First-down line, then the line of scrimmage on top.
            if let firstDown {
                var line = Path()
                line.move(to: CGPoint(x: x(firstDown), y: 0)); line.addLine(to: CGPoint(x: x(firstDown), y: h))
                ctx.stroke(line, with: .color(Color(red: 1, green: 0.85, blue: 0.1)), lineWidth: 2)
            }
            var scrimmage = Path()
            scrimmage.move(to: CGPoint(x: x(ball), y: 0)); scrimmage.addLine(to: CGPoint(x: x(ball), y: h))
            ctx.stroke(scrimmage, with: .color(Color(red: 0.3, green: 0.6, blue: 1)), lineWidth: 2)

            // The ball, on the line, angled the way the offence is going.
            let ballRect = CGRect(x: x(ball) - 5, y: h / 2 - 3, width: 10, height: 6)
            ctx.fill(Path(ellipseIn: ballRect), with: .color(Color(red: 0.55, green: 0.3, blue: 0.15)))
            var lace = Path()
            lace.move(to: CGPoint(x: x(ball) - 2, y: h / 2)); lace.addLine(to: CGPoint(x: x(ball) + 2, y: h / 2))
            ctx.stroke(lace, with: .color(.white), lineWidth: 0.8)
        }
        .frame(width: w, height: fieldHeight)
    }

    /// The offence's logo above the ball, with an arrow beside it showing which way it's driving.
    private func marker(at x: CGFloat) -> some View {
        ZStack {
            ZStack {
                Circle().fill(Color(nsColor: .windowBackgroundColor))
                Circle().strokeBorder(teamColor(offense), lineWidth: 1.5)
                if let url = offense.logo, let image = logos[url] {
                    Image(nsImage: image).resizable().interpolation(.high).padding(3)
                } else {
                    Text(offense.abbreviation).font(.system(size: 7, weight: .bold))
                }
            }
            .frame(width: 22, height: 22)
            .position(x: x, y: 11)
            // A short stem from the logo down to the line of scrimmage.
            Rectangle().fill(teamColor(offense)).frame(width: 1.5, height: markerHeight - 22)
                .position(x: x, y: 22 + (markerHeight - 22) / 2)
            arrow.position(x: x + direction * 17, y: 11)
        }
    }

    private var arrow: some View {
        Image(systemName: direction > 0 ? "arrowtriangle.right.fill" : "arrowtriangle.left.fill")
            .font(.system(size: 7))
            .foregroundStyle(.secondary)
    }

    private func yardNumbers(endZone: CGFloat, play: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(1..<10, id: \.self) { i in
                Text("\(i <= 5 ? i * 10 : 100 - i * 10)")
                    .font(.system(size: 8, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .position(x: endZone + play * CGFloat(i) / 10, y: markerHeight + fieldHeight + 7)
            }
        }
    }
}

/// A small football, marking the team that has the ball.
struct FootballMark: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                Ellipse().fill(Color(red: 0.6, green: 0.33, blue: 0.16))
                Rectangle().fill(Color.white).frame(width: w * 0.42, height: max(0.7, h * 0.13))
            }
            .frame(width: w, height: h)
            .rotationEffect(.degrees(-25))
        }
        .accessibilityLabel("Has the ball")
    }
}
