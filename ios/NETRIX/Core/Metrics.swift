import Foundation

/// Numbers shown in the app, computed the same way the website computes them
/// (index.html: computeGoalieSummary, calculateAdvancedForShots, computeGoalieReboundSummary).
/// Every figure traces back to a tagged shot or the game's own totals; nothing is estimated.
struct GameMetrics: Hashable {
    let game: Game
    let shotsAgainst: Int
    let saves: Int
    let goals: Int
    let minutes: Double?
    let taggedShots: Int
    let xGA: Double?
    let highDangerShots: Int
    let highDangerSaves: Int
    let reboundGood: Int
    let reboundTracked: Int
    let gradeCounts: [String: (shots: Int, saves: Int)]
    /// Goals against that were tagged from the film, in order: (film id, start second, period).
    let goalClips: [(videoId: String, start: Double, period: String?)]

    static func == (l: GameMetrics, r: GameMetrics) -> Bool { l.game.id == r.game.id }
    func hash(into h: inout Hasher) { h.combine(game.id) }

    var svPct: Double? { shotsAgainst > 0 ? Double(saves) / Double(shotsAgainst) * 100 : nil }
    /// Minutes scaled to a 60-minute game (website: gameRateMinutes). A goalie in a league with
    /// shorter periods (e.g. 10/12/12) isn't penalised on GAA or shots per 60.
    var rateMinutes: Double {
        let length = (game.gameLength ?? 0) > 0 ? game.gameLength! : 60
        return (minutes ?? 60) * 60 / length
    }
    var gaa: Double? { rateMinutes > 0 ? Double(goals) / rateMinutes * 60 : nil }
    /// Goals saved above expected: expected goals from tagged shots minus actual goals on them.
    var gsax: Double? {
        guard let xGA, taggedShots > 0 else { return nil }
        let taggedGoals = taggedGoalsCount
        return xGA - Double(taggedGoals)
    }
    private(set) var taggedGoalsCount: Int = 0
    var expectedSvPct: Double? {
        guard let xGA, taggedShots > 0 else { return nil }
        return (1 - xGA / Double(taggedShots)) * 100
    }
    var highDangerSvPct: Double? { highDangerShots > 0 ? Double(highDangerSaves) / Double(highDangerShots) * 100 : nil }
    var reboundGoodPct: Double? { reboundTracked > 0 ? Double(reboundGood) / Double(reboundTracked) * 100 : nil }
    var shotsPer60: Double? { rateMinutes > 0 && shotsAgainst > 0 ? Double(shotsAgainst) / rateMinutes * 60 : nil }

    /// Website rule (shutout: sa > 0 && ga === 0), or the game form's Shutout box.
    var isShutout: Bool { (shotsAgainst > 0 && goals == 0) || game.shutoutFlag }

    enum Outcome { case win, loss, otOrTie }
    /// Website: W / win, L / loss, OTL / OT / tie count as the record's third number.
    var outcome: Outcome? {
        switch (game.result ?? "").trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ") {
        case "w", "win": return .win
        case "l", "loss": return .loss
        case "otl", "ot", "overtime loss", "t", "tie", "tied": return .otOrTie
        default: return nil
        }
    }
    /// Goals on tagged shots, by shot grade.
    func goals(grade: String) -> Int { gradeCounts[grade].map { $0.shots - $0.saves } ?? 0 }

    init(game: Game, shots: [Shot], rebounds: [ReboundControl]) {
        self.game = game
        let tagged = shots
        let taggedGoals = tagged.filter(\.isGoal).count
        let fromGame = game.shotsAgainst ?? 0
        // Prefer the game's own totals; fall back to tagged shots when totals weren't entered.
        let sa = fromGame > 0 ? fromGame : tagged.count
        let ga = game.goalsAgainst ?? (fromGame > 0 ? max(0, fromGame - (game.saves ?? fromGame)) : taggedGoals)
        shotsAgainst = sa
        goals = ga
        saves = game.saves ?? max(0, sa - ga)
        minutes = game.minutesPlayed
        taggedShots = tagged.count
        taggedGoalsCount = taggedGoals
        let xgs = tagged.compactMap(\.xg)
        xGA = xgs.isEmpty ? nil : xgs.reduce(0, +)
        let hd = tagged.filter(\.isHighDanger)
        highDangerShots = hd.count
        highDangerSaves = hd.filter { !$0.isGoal }.count
        // Every rebound row for the game counts (website: reboundGoodPctForRows).
        reboundGood = rebounds.reduce(0) { $0 + $1.good }
        reboundTracked = rebounds.reduce(0) { $0 + $1.good + $1.bad }
        var grades: [String: (Int, Int)] = [:]
        for s in tagged {
            let g = s.grade ?? "—"
            let cur = grades[g] ?? (0, 0)
            grades[g] = (cur.0 + 1, cur.1 + (s.isGoal ? 0 : 1))
        }
        gradeCounts = grades.mapValues { (shots: $0.0, saves: $0.1) }
        goalClips = tagged.filter { $0.isGoal }.compactMap { s in
            guard let v = s.gameVideoId, let t = s.clipStart else { return nil }
            return (videoId: v, start: t, period: s.period)
        }.sorted { $0.start < $1.start }
    }
}

enum StatPeriod: String, CaseIterable, Identifiable {
    case week = "Week", month = "Month", season = "Season"
    var id: String { rawValue }
}

/// Totals over a set of games (a season, a month...).
struct SummaryMetrics {
    let games: [GameMetrics]

    var count: Int { games.count }
    var shotsAgainst: Int { games.reduce(0) { $0 + $1.shotsAgainst } }
    var saves: Int { games.reduce(0) { $0 + $1.saves } }
    var goals: Int { games.reduce(0) { $0 + $1.goals } }
    var svPct: Double? { shotsAgainst > 0 ? Double(saves) / Double(shotsAgainst) * 100 : nil }
    /// Same as the website: total goals per 60 scaled minutes.
    var rateMinutes: Double { games.reduce(0) { $0 + $1.rateMinutes } }
    var gaa: Double? { count > 0 && rateMinutes > 0 ? Double(goals) / rateMinutes * 60 : nil }
    var shotsPer60: Double? { count > 0 && rateMinutes > 0 ? Double(shotsAgainst) / rateMinutes * 60 : nil }
    var goalsPerGame: Double? { count > 0 ? Double(goals) / Double(count) : nil }
    var shotsPerGame: Double? { count > 0 ? Double(shotsAgainst) / Double(count) : nil }
    var savesPerGame: Double? { count > 0 ? Double(saves) / Double(count) : nil }
    var gsax: Double? {
        let vals = games.compactMap(\.gsax)
        return vals.isEmpty ? nil : vals.reduce(0, +)
    }
    var highDangerSvPct: Double? {
        let s = games.reduce(0) { $0 + $1.highDangerShots }
        let v = games.reduce(0) { $0 + $1.highDangerSaves }
        return s > 0 ? Double(v) / Double(s) * 100 : nil
    }
    var reboundGoodPct: Double? {
        let t = games.reduce(0) { $0 + $1.reboundTracked }
        let g = games.reduce(0) { $0 + $1.reboundGood }
        return t > 0 ? Double(g) / Double(t) * 100 : nil
    }
    var expectedSvPct: Double? {
        let tagged = games.reduce(0) { $0 + $1.taggedShots }
        let xga = games.compactMap(\.xGA).reduce(0, +)
        return tagged > 0 ? (1 - xga / Double(tagged)) * 100 : nil
    }
    var taggedShots: Int { games.reduce(0) { $0 + $1.taggedShots } }

    // Website Season Overview extras
    var record: (w: Int, l: Int, ot: Int) {
        games.reduce((0, 0, 0)) { r, g in
            switch g.outcome { case .win: (r.0 + 1, r.1, r.2); case .loss: (r.0, r.1 + 1, r.2); case .otOrTie: (r.0, r.1, r.2 + 1); case nil: r }
        }
    }
    var shutouts: Int { games.filter(\.isShutout).count }
    var recordText: String { count > 0 ? "\(record.w)-\(record.l)-\(record.ot)" : "—" }
    var xGA: Double? { let v = games.compactMap(\.xGA); return v.isEmpty ? nil : v.reduce(0, +) }
    /// Actual SV% on tagged shots minus expected SV% (website: overviewSVDelta).
    var svDeltaVsExpected: Double? {
        let tagged = taggedShots
        guard tagged > 0, let xga = xGA else { return nil }
        let goals = games.reduce(0) { $0 + $1.taggedGoalsCount }
        return Double(tagged - goals) / Double(tagged) * 100 - (1 - xga / Double(tagged)) * 100
    }
    /// Games per .020 save-percentage band (website: svDistributionChart).
    static let svBands: [(label: String, min: Double, max: Double)] = [
        ("<.880", -.infinity, 0.880), (".880", 0.880, 0.900), (".900", 0.900, 0.920),
        (".920", 0.920, 0.940), (".940", 0.940, 0.960), (".960+", 0.960, .infinity),
    ]
    var svDistribution: [(label: String, count: Int)] {
        Self.svBands.map { band in
            (band.label, games.filter { g in
                guard g.shotsAgainst > 0 else { return false }
                let p = Double(g.saves) / Double(g.shotsAgainst)
                return p >= band.min && p < band.max
            }.count)
        }
    }
    /// Games by goals allowed, 0 up to the most (at least 0–4), website: gaDistributionChart.
    var gaDistribution: [(goals: Int, count: Int)] {
        let maxGA = games.map(\.goals).max() ?? 0
        return (0...max(4, maxGA)).map { n in (n, games.filter { $0.goals == n }.count) }
    }
    /// Goals on tagged shots by grade (website: goalsByGradeChart).
    var goalsByGrade: [(grade: String, goals: Int)] {
        ["A+", "A", "B", "C"].map { gr in (gr, games.reduce(0) { $0 + $1.goals(grade: gr) }) }
    }
}

// MARK: - Formatting

enum Fmt {
    static func pct(_ v: Double?, digits: Int = 1) -> String {
        guard let v else { return "—" }
        return String(format: "%.\(digits)f", v)
    }
    static func signed(_ v: Double?, digits: Int = 1) -> String {
        guard let v else { return "—" }
        let r = (v * pow(10, Double(digits))).rounded() / pow(10, Double(digits))
        return (r > 0 ? "+" : "") + String(format: "%.\(digits)f", r)
    }
    static func num(_ v: Double?, digits: Int = 1) -> String {
        guard let v else { return "—" }
        return String(format: "%.\(digits)f", v)
    }
    static let shortDate: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEE d MMM"; return f
    }()
    static let longDate: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEE d MMM yyyy"; return f
    }()
    static let monthYear: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MMMM yyyy"; return f
    }()
    static let dayMonth: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "d MMM"; return f
    }()
    static let isoDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func relative(_ d: Date?) -> String {
        guard let d else { return "" }
        let f = RelativeDateTimeFormatter(); f.unitsStyle = .full
        return f.localizedString(for: d, relativeTo: Date())
    }
}
