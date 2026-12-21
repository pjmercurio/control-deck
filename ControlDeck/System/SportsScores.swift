import AppKit
import Combine

/// Today's games for the leagues chosen in the Sports section, from ESPN's public scoreboard feed
/// (no account or key). Fetched only while the section is open in a visible panel: every 30 s
/// while a game is live, otherwise every 5 minutes.
final class SportsScores: ObservableObject {
    static let shared = SportsScores()

    enum League: String, CaseIterable, Identifiable {
        case nfl, nba, mlb, nhl, wnba, mls, premierLeague, laLiga, bundesliga, serieA, championsLeague
        case collegeFootball, collegeBasketball, womensCollegeBasketball

        var id: String { rawValue }

        var name: String {
            switch self {
            case .nfl: return "NFL"
            case .nba: return "NBA"
            case .mlb: return "MLB"
            case .nhl: return "NHL"
            case .wnba: return "WNBA"
            case .mls: return "MLS"
            case .premierLeague: return "Premier League"
            case .laLiga: return "La Liga"
            case .bundesliga: return "Bundesliga"
            case .serieA: return "Serie A"
            case .championsLeague: return "Champions League"
            case .collegeFootball: return "College Football"
            case .collegeBasketball: return "Men's College Basketball"
            case .womensCollegeBasketball: return "Women's College Basketball"
            }
        }

        /// ESPN's sport/league path.
        fileprivate var path: String {
            switch self {
            case .nfl: return "football/nfl"
            case .nba: return "basketball/nba"
            case .mlb: return "baseball/mlb"
            case .nhl: return "hockey/nhl"
            case .wnba: return "basketball/wnba"
            case .mls: return "soccer/usa.1"
            case .premierLeague: return "soccer/eng.1"
            case .laLiga: return "soccer/esp.1"
            case .bundesliga: return "soccer/ger.1"
            case .serieA: return "soccer/ita.1"
            case .championsLeague: return "soccer/uefa.champions"
            case .collegeFootball: return "football/college-football"
            case .collegeBasketball: return "basketball/mens-college-basketball"
            case .womensCollegeBasketball: return "basketball/womens-college-basketball"
            }
        }

        var symbol: String {
            switch self {
            case .nfl, .collegeFootball: return "football.fill"
            case .nba, .wnba, .collegeBasketball, .womensCollegeBasketball: return "basketball.fill"
            case .mlb: return "baseball.fill"
            case .nhl: return "hockey.puck.fill"
            default: return "soccerball"
            }
        }

        /// Groups for the settings menu.
        static let groups: [(String, [League])] = [
            ("US Leagues", [.nfl, .nba, .mlb, .nhl, .wnba, .mls]),
            ("Soccer", [.premierLeague, .laLiga, .bundesliga, .serieA, .championsLeague]),
            ("College", [.collegeFootball, .collegeBasketball, .womensCollegeBasketball]),
        ]
    }

    struct Team: Hashable {
        let id: String
        let abbreviation: String
        let name: String
        let fullName: String
        let score: String?
        let logo: URL?
        let isWinner: Bool
        /// Overall record, e.g. "8-3" or "4-6-4".
        let record: String?
        /// Score by period (quarters, innings, periods, halves).
        let periods: [String]
        let color: NSColor?
        /// Game leaders where the feed has them (basketball): stat, value, player.
        let leaders: [Leader]
    }

    struct Leader: Hashable {
        let stat: String
        let value: String
        let player: String
    }

    /// A goal or red card in a soccer match.
    struct Moment: Hashable {
        enum Kind { case goal, ownGoal, penalty, redCard }
        let kind: Kind
        let minute: String
        let player: String
        let teamID: String
    }

    struct Game: Identifiable, Hashable {
        enum Phase { case scheduled, live, final }
        let id: String
        let start: Date
        let phase: Phase
        /// ESPN's short status: "2:20 - 4th", "Final", "Halftime"…
        let detail: String
        let away: Team
        let home: Team
        let link: URL?
        /// The longer status: "12:17 - 3rd Quarter", "Final/OT", "Sun, December 6th at 4:25 PM EST".
        let longDetail: String
        let venue: String?
        let broadcast: String?
        let attendance: Int?
        let headline: String?
        let lastPlay: String?
        let moments: [Moment]
        /// Where the ball is, in a live football game while a team has it (not at halftime).
        let field: FieldState?
        /// The scoreboard date (yyyyMMdd) it was listed under, which pins refresh from.
        var day = ""

        /// Whether `team` has the ball right now (live football only).
        func hasBall(_ team: Team) -> Bool { field?.possessionTeamID == team.id }
    }

    /// A live football game's ball position and down.
    struct FieldState: Hashable {
        /// Yards from the home team's goal line (0…100).
        let yardLine: Int
        /// Yards to go for a first down; nil for "& Goal".
        let distance: Int?
        let downText: String     // "2nd & 10"
        let ballOn: String       // "MIA 41"
        let possessionTeamID: String
        let isRedZone: Bool
    }

    static let leaguesKey = "sportsLeagues"
    static let defaultLeagues = "nfl,nba"

    @Published private(set) var games: [League: [Game]] = [:]
    @Published private(set) var failed: Set<League> = []
    @Published private(set) var logos: [URL: NSImage] = [:]

    /// The leagues chosen in settings, in menu order.
    var leagues: [League] {
        let raw = UserDefaults.standard.string(forKey: Self.leaguesKey) ?? Self.defaultLeagues
        let ids = Set(raw.split(separator: ",").map(String.init))
        return League.allCases.filter { ids.contains($0.rawValue) }
    }

    var liveCount: Int { leagues.reduce(0) { $0 + (games[$1]?.filter { $0.phase == .live }.count ?? 0) } }

    var sectionShown = false { didSet { if sectionShown != oldValue { update() } } }
    private var panelVisible = false { didSet { if panelVisible != oldValue { update() } } }

    private var timer: Timer?
    private var lastFetch: Date?
    private var loadingLogos: Set<URL> = []
    private var defaultsObserver: AnyCancellable?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.pinsKey),
           let saved = try? JSONDecoder().decode([Pin].self, from: data) {
            pins = saved
        }
        refreshPins()
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                               object: nil, queue: .main) { [weak self] note in
            guard let window = note.object as? NSWindow, PanelCoordinator.isMenuBarPanel(window) else { return }
            self?.panelVisible = window.isVisible && window.occlusionState.contains(.visible)
        }
        // Choosing a league in settings fetches it straight away.
        var last = UserDefaults.standard.string(forKey: Self.leaguesKey)
        defaultsObserver = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                let now = UserDefaults.standard.string(forKey: Self.leaguesKey)
                guard now != last else { return }
                last = now
                self?.objectWillChange.send()
                self?.fetch()
            }
    }

    private var isActive: Bool { sectionShown && panelVisible }

    private func update() {
        timer?.invalidate()
        timer = nil
        guard isActive else { return }
        if let lastFetch, Date().timeIntervalSince(lastFetch) < 20 { scheduleNext() } else { fetch() }
    }

    private func scheduleNext() {
        timer?.invalidate()
        guard isActive else { return }
        let interval: TimeInterval = liveCount > 0 ? 30 : 300
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in self?.fetch() }
    }

    func fetch() {
        let leagues = self.leagues
        lastFetch = Date()
        let now = Date()
        let day = Self.dayFormatter.string(from: now)
        // Until early morning, yesterday's scoreboard too: a game still going past midnight is
        // listed under the day it started.
        let yesterday = Calendar.current.component(.hour, from: now) < 6
            ? Calendar.current.date(byAdding: .day, value: -1, to: now).map(Self.dayFormatter.string(from:)) : nil
        let group = DispatchGroup()
        var results: [League: [Game]] = [:]
        var carried: [League: [Game]] = [:]
        var failures: Set<League> = []
        let lock = NSLock()
        for league in leagues {
            group.enter()
            Self.load(league, day: day) { games in
                lock.withLock { if let games { results[league] = games } else { failures.insert(league) } }
                group.leave()
            }
            if let yesterday {
                group.enter()
                Self.load(league, day: yesterday) { games in
                    let live = (games ?? []).filter { $0.phase == .live }
                    lock.withLock { carried[league] = live }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            // Keep the last good scores for a league whose fetch failed this time.
            var merged = self.games.filter { leagues.contains($0.key) }
            for (league, list) in results {
                let late = (carried[league] ?? []).filter { game in !list.contains { $0.id == game.id } }
                merged[league] = late + list
            }
            self.games = merged
            self.failed = failures.subtracting(results.keys)
            // The panel's fetch also brings pinned games up to date, and corrects the date of a
            // pin saved under the wrong one (so its own refresh finds it again).
            var pins = self.pins
            for i in pins.indices {
                if let league = League(rawValue: pins[i].league),
                   let game = merged[league]?.first(where: { $0.id == pins[i].eventID }) {
                    self.pinnedGames[game.id] = game
                    if pins[i].day != game.day { pins[i].day = game.day }
                }
            }
            if pins != self.pins { self.pins = pins }
            self.notePinnedFinals()
            self.loadLogos()
            self.scheduleNext()
        }
    }

    // MARK: Menu bar pins

    /// A game shown in the menu bar. `day` is the scoreboard date it was found on; `endedAt` is
    /// set when it's first seen final, and the pin goes an hour after that.
    struct Pin: Codable, Hashable {
        let league: String
        let eventID: String
        var day: String
        var endedAt: Date?
    }

    static let pinsKey = "sportsPinnedGames"
    static let pinLifetimeAfterEnd: TimeInterval = 3600

    @Published private(set) var pins: [Pin] = [] { didSet { savePins() } }
    /// Latest state of each pinned game, by event id.
    @Published private(set) var pinnedGames: [String: Game] = [:]
    private var pinTimer: Timer?

    func isPinned(_ game: Game) -> Bool { pins.contains { $0.eventID == game.id } }

    func togglePin(_ game: Game, league: League) {
        if isPinned(game) {
            pins.removeAll { $0.eventID == game.id }
            pinnedGames[game.id] = nil
        } else {
            pins.append(Pin(league: league.rawValue, eventID: game.id,
                            day: game.day.isEmpty ? Self.dayFormatter.string(from: Date()) : game.day,
                            endedAt: game.phase == .final ? Date() : nil))
            pinnedGames[game.id] = game
        }
        schedulePinRefresh()
    }

    /// Pinned games in pin order, for the menu bar.
    var menuBarGames: [Game] { pins.compactMap { pinnedGames[$0.eventID] } }

    /// Pinned games with their leagues, in pin order.
    var pinnedEntries: [(game: Game, league: League)] {
        pins.compactMap { pin in
            guard let game = pinnedGames[pin.eventID], let league = League(rawValue: pin.league) else { return nil }
            return (game, league)
        }
    }

    private func savePins() {
        if let data = try? JSONEncoder().encode(pins) { UserDefaults.standard.set(data, forKey: Self.pinsKey) }
    }

    /// Stamps games that just went final, and drops pins whose game ended over an hour ago
    /// (or that are two days old and never turned up in the feed).
    private func notePinnedFinals() {
        let now = Date()
        var updated = pins
        for i in updated.indices where updated[i].endedAt == nil && pinnedGames[updated[i].eventID]?.phase == .final {
            updated[i].endedAt = now
        }
        updated.removeAll { pin in
            if let ended = pin.endedAt { return now.timeIntervalSince(ended) > Self.pinLifetimeAfterEnd }
            if let day = Self.dayFormatter.date(from: pin.day) { return now.timeIntervalSince(day) > 2 * 86_400 }
            return false
        }
        if updated != pins {
            let kept = Set(updated.map(\.eventID))
            pins = updated
            pinnedGames = pinnedGames.filter { kept.contains($0.key) }
        }
    }

    /// Fetches the scoreboards of pinned games, whether or not the panel is open.
    private func refreshPins() {
        notePinnedFinals()
        let groups = Dictionary(grouping: pins.filter { $0.endedAt == nil }) { "\($0.league)|\($0.day)" }
        guard !groups.isEmpty else { schedulePinRefresh(); return }
        let group = DispatchGroup()
        var found: [String: Game] = [:]
        let lock = NSLock()
        for pins in groups.values {
            guard let first = pins.first, let league = League(rawValue: first.league) else { continue }
            group.enter()
            Self.load(league, day: first.day) { games in
                lock.withLock {
                    for game in games ?? [] where pins.contains(where: { $0.eventID == game.id }) { found[game.id] = game }
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            for (id, game) in found where self.pins.contains(where: { $0.eventID == id }) { self.pinnedGames[id] = game }
            self.notePinnedFinals()
            self.loadLogos()
            self.schedulePinRefresh()
        }
    }

    /// Every 30 s while a pinned game is live or about to start, every 5 minutes before that,
    /// and every 10 minutes once all have ended (just to let them expire).
    private func schedulePinRefresh() {
        pinTimer?.invalidate()
        pinTimer = nil
        guard !pins.isEmpty else { return }
        let soon = Date().addingTimeInterval(10 * 60)
        let active = pins.filter { $0.endedAt == nil }.compactMap { pinnedGames[$0.eventID] }
        let interval: TimeInterval
        if active.contains(where: { $0.phase == .live || ($0.phase == .scheduled && $0.start < soon) }) { interval = 30 }
        else if !active.isEmpty || pins.contains(where: { $0.endedAt == nil }) { interval = 300 }
        else { interval = 600 }
        pinTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in self?.refreshPins() }
    }

    private static func load(_ league: League, day: String, completion: @escaping ([Game]?) -> Void) {
        guard let url = URL(string: "https://site.api.espn.com/apis/site/v2/sports/\(league.path)/scoreboard?dates=\(day)") else {
            completion(nil); return
        }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        URLSession.shared.dataTask(with: request) { data, _, _ in
            completion(data.flatMap(parse)?.map { game in
                var game = game
                game.day = day
                return game
            })
        }.resume()
    }

    // MARK: Logos

    private func loadLogos() {
        let all = games.values.flatMap { $0 } + pinnedGames.values
        let urls = Set(all.flatMap { [$0.away.logo, $0.home.logo] }.compactMap { $0 })
        for url in urls where logos[url] == nil && !loadingLogos.contains(url) {
            loadingLogos.insert(url)
            URLSession.shared.dataTask(with: url) { data, _, _ in
                let image = data.flatMap(NSImage.init(data:)).map(Self.thumbnail)
                DispatchQueue.main.async { [weak self] in
                    self?.loadingLogos.remove(url)
                    if let image { self?.logos[url] = image }
                }
            }.resume()
        }
    }

    /// ESPN logos are 500 px; keep a small copy, drawn once into its own 72 px (36 pt @2x)
    /// bitmap so the full-size image can be let go.
    private static func thumbnail(_ image: NSImage) -> NSImage {
        let side = 72
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return image }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        rep.size = NSSize(width: 36, height: 36)
        let small = NSImage(size: rep.size)
        small.addRepresentation(rep)
        return small
    }

    // MARK: Parsing

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        return f
    }()

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        if let d = isoFormatter.date(from: s) { return d }
        // ESPN often leaves out the seconds: "2026-12-06T20:30Z".
        return isoFormatter.date(from: s.replacingOccurrences(of: "Z", with: ":00Z"))
    }

    private static func color(hex: String) -> NSColor? {
        guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat(v >> 16 & 0xff) / 255, green: CGFloat(v >> 8 & 0xff) / 255,
                       blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    private static func parse(_ data: Data) -> [Game]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let events = root["events"] as? [[String: Any]] else { return nil }
        return events.compactMap { event -> Game? in
            guard let id = event["id"] as? String,
                  let competition = (event["competitions"] as? [[String: Any]])?.first,
                  let competitors = competition["competitors"] as? [[String: Any]] else { return nil }
            func team(_ side: String) -> Team? {
                guard let c = competitors.first(where: { $0["homeAway"] as? String == side }),
                      let t = c["team"] as? [String: Any] else { return nil }
                let periods = (c["linescores"] as? [[String: Any]] ?? []).map { line -> String in
                    if let shown = line["displayValue"] as? String { return shown }
                    if let value = line["value"] as? Double { return String(Int(value)) }
                    return "–"
                }
                let leaders = (c["leaders"] as? [[String: Any]] ?? []).compactMap { group -> Leader? in
                    guard let top = (group["leaders"] as? [[String: Any]])?.first,
                          let value = top["displayValue"] as? String,
                          let player = (top["athlete"] as? [String: Any])?["shortName"] as? String else { return nil }
                    let stat = group["shortDisplayName"] as? String ?? group["abbreviation"] as? String ?? ""
                    return Leader(stat: stat, value: value, player: player)
                }
                return Team(id: t["id"] as? String ?? "",
                            abbreviation: t["abbreviation"] as? String ?? "?",
                            name: t["shortDisplayName"] as? String ?? t["displayName"] as? String ?? "",
                            fullName: t["displayName"] as? String ?? t["shortDisplayName"] as? String ?? "",
                            score: c["score"] as? String,
                            logo: (t["logo"] as? String).flatMap(URL.init(string:)),
                            isWinner: c["winner"] as? Bool ?? false,
                            record: ((c["records"] as? [[String: Any]])?.first?["summary"] as? String),
                            periods: periods,
                            color: (t["color"] as? String).flatMap(Self.color(hex:)),
                            leaders: Array(leaders.prefix(3)))
            }
            guard let away = team("away"), let home = team("home") else { return nil }
            let status = (event["status"] as? [String: Any])?["type"] as? [String: Any]
            let phase: Game.Phase
            switch status?["state"] as? String {
            case "in": phase = .live
            case "post": phase = .final
            default: phase = .scheduled
            }
            let venue = competition["venue"] as? [String: Any]
            let address = venue?["address"] as? [String: Any]
            let place = [venue?["fullName"] as? String,
                         [address?["city"] as? String, address?["state"] as? String].compactMap { $0 }
                            .joined(separator: ", ")]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            let broadcast = (competition["broadcasts"] as? [[String: Any]] ?? [])
                .flatMap { $0["names"] as? [String] ?? [] }
            let headline = (competition["headlines"] as? [[String: Any]])?.first
            let situation = competition["situation"] as? [String: Any]
            let lastPlay = situation?["lastPlay"] as? [String: Any]
            var field: FieldState?
            if phase == .live, status?["name"] as? String != "STATUS_HALFTIME",
               let situation, let yard = situation["yardLine"] as? Int,
               let possession = situation["possession"] as? String,
               let downText = situation["shortDownDistanceText"] as? String {
                let distance = situation["distance"] as? Int
                field = FieldState(yardLine: yard,
                                   distance: downText.localizedCaseInsensitiveContains("goal") ? nil : distance,
                                   downText: downText,
                                   ballOn: situation["possessionText"] as? String ?? "",
                                   possessionTeamID: possession,
                                   isRedZone: situation["isRedZone"] as? Bool ?? false)
            }
            let moments = (competition["details"] as? [[String: Any]] ?? []).compactMap { d -> Moment? in
                let kind: Moment.Kind
                if d["ownGoal"] as? Bool == true { kind = .ownGoal }
                else if d["penaltyKick"] as? Bool == true, d["scoringPlay"] as? Bool == true { kind = .penalty }
                else if d["scoringPlay"] as? Bool == true { kind = .goal }
                else if d["redCard"] as? Bool == true { kind = .redCard }
                else { return nil }
                let player = ((d["athletesInvolved"] as? [[String: Any]])?.first?["shortName"] as? String) ?? ""
                return Moment(kind: kind,
                              minute: (d["clock"] as? [String: Any])?["displayValue"] as? String ?? "",
                              player: player,
                              teamID: (d["team"] as? [String: Any])?["id"] as? String ?? "")
            }
            let link = ((event["links"] as? [[String: Any]])?.first?["href"] as? String).flatMap(URL.init(string:))
            return Game(id: id, start: date(event["date"] as? String) ?? .distantFuture, phase: phase,
                        detail: status?["shortDetail"] as? String ?? "",
                        away: away, home: home, link: link,
                        longDetail: status?["detail"] as? String ?? status?["shortDetail"] as? String ?? "",
                        venue: place.isEmpty ? nil : place,
                        broadcast: broadcast.isEmpty ? nil : Array(NSOrderedSet(array: broadcast)).compactMap { $0 as? String }.joined(separator: ", "),
                        attendance: (competition["attendance"] as? Int).flatMap { $0 > 0 ? $0 : nil },
                        headline: (headline?["description"] as? String) ?? (headline?["shortLinkText"] as? String),
                        lastPlay: phase == .live ? (lastPlay?["text"] as? String)?.trimmingCharacters(in: .whitespaces) : nil,
                        moments: moments,
                        field: field)
        }
        // Live first, then upcoming by start time, then finished.
        .sorted { a, b in
            func rank(_ p: Game.Phase) -> Int { p == .live ? 0 : p == .scheduled ? 1 : 2 }
            return rank(a.phase) != rank(b.phase) ? rank(a.phase) < rank(b.phase) : a.start < b.start
        }
    }
}
