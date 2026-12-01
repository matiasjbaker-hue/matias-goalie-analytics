import Foundation

// The website's game page, ported: computeGameReportData, computeGameMetrics, goPriorAggregate,
// buildPeriodDetail, the shot-zone classifier, puck playing and the film shot timing
// (index.html). Same inputs, same rules, so the app and the site always show the same numbers.

// MARK: - Extra tables

/// "Period Stats": shots, saves and goals per period, entered with the game.
struct PeriodStatRow: Decodable, Hashable {
    let gameId: String?
    let period: String?
    let shotsAgainst: Int
    let saves: Int
    let goalsAgainst: Int
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        gameId = c.flexString(AnyKey("game_id"))
        period = c.flexString(AnyKey("period")) ?? c.flexString(AnyKey("period_number"))
        // Website renderPeriods: shots || shots_against || shots_faced, goals_against || goals || ga.
        shotsAgainst = [c.flexInt(AnyKey("shots")), c.flexInt(AnyKey("shots_against")), c.flexInt(AnyKey("shots_faced"))].compactMap { $0 }.first { $0 != 0 } ?? 0
        saves = c.flexInt(AnyKey("saves")) ?? 0
        goalsAgainst = [c.flexInt(AnyKey("goals_against")), c.flexInt(AnyKey("goals")), c.flexInt(AnyKey("ga"))].compactMap { $0 }.first { $0 != 0 } ?? 0
    }
}

/// "puck_playing": rims and passes, with per-kind columns (rims_faced_forehand_ice ...).
struct PuckRow: Decodable, Hashable {
    let gameId: String?
    let values: [String: Double]
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        gameId = c.flexString(AnyKey("game_id"))
        var v: [String: Double] = [:]
        for k in c.allKeys where k.stringValue.hasPrefix("rims_") || k.stringValue.hasPrefix("pass") {
            if let d = c.flexDouble(k) { v[k.stringValue] = d }
        }
        values = v
    }
    func n(_ key: String) -> Double { values[key] ?? 0 }
}

// MARK: - Shot helpers (website: shotBoolean, isHighDanger, shotZoneFromPin ...)

enum ShotRules {
    static func norm(_ s: String?) -> String {
        (s ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    // Rink geometry in feet (website SHOT_MAP).
    static let halfWidth = 42.5, blueLineY = 64.0, creaseR = 6.0, circleR = 15.0, dotX = 22.0, dotY = 20.0
    static let pointSplit = 14.0
    static let landmarks: [(String, Double, Double)] = [
        ("Low slot", 0, 11), ("High slot", 0, 29), ("Hashmark", 10, 20),
        ("Dot", 22, 20), ("Bottom of circle", 24, 9), ("Top of circle", 22, 31),
    ]
    static let sidedBases = ["hashmark", "dot", "bottom of circle", "top of circle", "wall", "goal line"]
    static let zoneOrder = [
        "Crease", "Low slot", "High slot", "Left goal line", "Right goal line",
        "Left bottom of circle", "Right bottom of circle", "Left dot", "Right dot",
        "Left hashmark", "Right hashmark", "Left top of circle", "Right top of circle",
        "Left wall", "Right wall", "Left point", "Middle point", "Right point",
    ]

    static func classify(x: Double, y: Double) -> String {
        let ax = abs(x)
        if y >= 42 { return "Point" }
        if ax >= 33 { return "Wall" }
        if y >= 0 && hypot(x, y) <= creaseR { return "Crease" }
        if y < 6 { return "Goal line" }
        return landmarks.min { hypot(ax - $0.1, y - $0.2) < hypot(ax - $1.1, y - $1.2) }?.0 ?? "Low slot"
    }

    static func sided(_ base: String, x: Double) -> String {
        let key = base.lowercased()
        if key == "point" { return x < -pointSplit ? "Left point" : (x > pointSplit ? "Right point" : "Middle point") }
        if sidedBases.contains(key) { return (x < 0 ? "Left " : "Right ") + key }
        return base
    }

    static func zoneFromPin(_ x: Double, _ y: Double) -> String { sided(classify(x: x, y: y), x: x) }

    /// Label shown for one shot: sided when pinned, otherwise the label it was saved with.
    static func zoneDisplay(_ s: Shot) -> String {
        if let x = s.locX, let y = s.locY { return zoneFromPin(x, y) }
        return s.location ?? ""
    }

    static func periodKey(_ p: String?) -> String? {
        var raw = (p ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        if raw.hasPrefix("p") { raw.removeFirst() }
        switch raw {
        case "1", "1st": return "1"
        case "2", "2nd": return "2"
        case "3", "3rd": return "3"
        case "ot", "overtime": return "OT"
        default: return nil
        }
    }

    enum Strength { case even, outnumbered, advantage, untagged }
    static func strength(_ s: String?) -> Strength {
        let parts = (s ?? "").split(separator: "v").compactMap { Int($0) }
        guard parts.count == 2, (3...6).contains(parts[0]), (3...6).contains(parts[1]), (s ?? "").count == 3 else { return .untagged }
        if parts[0] == parts[1] { return .even }
        return parts[0] < parts[1] ? .outnumbered : .advantage
    }

    static let releaseLabel = [
        "one_timer": "One-timer", "catch_and_release": "Catch and release",
        "quick_release": "Quick release", "extended_possession": "Extended possession (over 2 s)",
    ]
}

/// Totals for a list of tagged shots (website: calculateAdvancedForShots).
struct ShotAdvanced {
    let shots: Int, goals: Int, xGA: Double
    var saves: Int { max(0, shots - goals) }
    var actualSV: Double { shots > 0 ? Double(saves) / Double(shots) * 100 : 0 }
    var expectedSV: Double { shots > 0 ? (1 - xGA / Double(shots)) * 100 : 0 }
    var gsax: Double { xGA - Double(goals) }
    let grades: [String: Int]
    init(_ list: [Shot]) {
        shots = list.count
        goals = list.filter(\.isGoal).count
        xGA = list.reduce(0) { $0 + ($1.xg ?? 0) }
        var g = ["A+": 0, "A": 0, "B": 0, "C": 0]
        for s in list { g[s.grade ?? "C", default: 0] += 1 }
        grades = g
    }
}

struct BreakdownRow: Identifiable, Hashable {
    var id: String { label }
    let label: String
    let shots: Int
    let saves: Int?
    let goals: Int
    var svPct: Double? { shots > 0 ? Double(shots - goals) / Double(shots) * 100 : nil }
}

struct PeriodDetail: Identifiable {
    var id: String { key }
    let key: String
    let label: String
    let list: [Shot]
    let adv: ShotAdvanced
    let hdShots: Int
    let hdSV: Double?
    let pinned: Int
    let even: (shots: Int, sv: Double?)
    let outnumbered: (shots: Int, sv: Double?)
    let advantage: (shots: Int, sv: Double?)
}

struct ReboundZoneRow: Identifiable { var id: String { label }; let label: String; let held: Int; let reb: Int; let goals: Int
    var ctrlPct: Double? { held + reb > 0 ? Double(held) / Double(held + reb) * 100 : nil } }

struct PuckSummary {
    struct Row: Identifiable { var id: String { label }; let label: String; let a: Int; let b: Int
        var pct: Double? { a > 0 ? Double(b) / Double(a) * 100 : nil } }
    let rimsFaced: Int, rimsStopped: Int, passAttempts: Int, passesCompleted: Int
    let rimRows: [Row]
    let passRows: [Row]

    static let rimKinds: [(String, String, Bool)] = [
        ("forehand_ice", "Forehand, on the ice", false), ("backhand_ice", "Backhand, on the ice", false),
        ("forehand_high", "Forehand, up high", true), ("backhand_high", "Backhand, up high", true),
    ]
    static let passKinds: [(String, String)] = [("forehand", "Forehand"), ("backhand", "Backhand"), ("stretch", "Stretch pass")]

    /// Website: puckBreakdown + puckRimDisplayRows + puckPassDisplayRows.
    init?(_ rows: [PuckRow]) {
        guard !rows.isEmpty else { return nil }
        func sum(_ k: String) -> Int { Int(rows.reduce(0) { $0 + $1.n(k) }.rounded()) }
        rimsFaced = sum("rims_faced"); rimsStopped = sum("rims_stopped")
        passAttempts = sum("pass_attempts"); passesCompleted = sum("passes_completed")
        let rims = Self.rimKinds.map { (k, label, high) in (label, high, sum("rims_faced_" + k), sum("rims_stopped_" + k)) }
        var rr = rims.filter { !$0.1 || $0.2 > 0 || $0.3 > 0 }.map { Row(label: $0.0, a: $0.2, b: $0.3) }
        let typedF = rims.reduce(0) { $0 + $1.2 }, typedS = rims.reduce(0) { $0 + $1.3 }
        let untypedF = max(0, rimsFaced - typedF), untypedS = max(0, rimsStopped - typedS)
        if untypedF > 0 || untypedS > 0 { rr.append(Row(label: "Not broken down (older entries)", a: untypedF, b: untypedS)) }
        rimRows = rr
        var passes = Self.passKinds.map { (k, label) in (label, sum("pass_attempts_" + k), sum("passes_completed_" + k)) }
        let typedA = passes.reduce(0) { $0 + $1.1 }, typedC = passes.reduce(0) { $0 + $1.2 }
        // Passes with no recorded type count as forehand.
        passes[0].1 += max(0, passAttempts - typedA); passes[0].2 += max(0, passesCompleted - typedC)
        passRows = passes.filter { $0.1 > 0 || $0.2 > 0 }.map { Row(label: $0.0, a: $0.1, b: $0.2) }
    }
}

// MARK: - One game's report

struct GameReport {
    let metrics: GameMetrics
    let shots: [Shot]
    let adv: ShotAdvanced?
    let periodRows: [BreakdownRow]
    let situationRows: [BreakdownRow]
    let shotTypeRows: [BreakdownRow]
    let locationRows: [BreakdownRow]
    let gradeRows: [BreakdownRow]
    let reboundZones: [ReboundZoneRow]
    let reboundSample: Int
    let reboundGood: Int
    let reboundGoodPct: Double?
    let puck: PuckSummary?
    let periodDetail: [PeriodDetail]
    let hdShots: Int
    let hdSV: Double?

    var svAboveExpected: Double? { adv.map { $0.actualSV - $0.expectedSV } }

    init(metrics m: GameMetrics, shots: [Shot], periods: [PeriodStatRow], rebounds: [ReboundControl], puck: [PuckRow]) {
        metrics = m
        self.shots = shots
        adv = shots.isEmpty ? nil : ShotAdvanced(shots)

        // By period (from Period Stats)
        var groups: [String: (Int, Int, Int)] = [:]
        for r in periods {
            var p = ShotRules.norm(r.period)
            if p == "1st" { p = "1" }; if p == "2nd" { p = "2" }; if p == "3rd" { p = "3" }; if p == "ot" { p = "OT" }
            if !["1", "2", "3", "OT"].contains(p) { p = "?" }
            let g = groups[p] ?? (0, 0, 0)
            groups[p] = (g.0 + r.shotsAgainst, g.1 + r.saves, g.2 + r.goalsAgainst)
        }
        periodRows = ["1", "2", "3", "OT", "?"].compactMap { p in
            guard let g = groups[p] else { return nil }
            let label = p == "?" ? "Unspecified" : (p == "OT" ? "OT" : p + (p == "1" ? "st" : p == "2" ? "nd" : "rd"))
            return BreakdownRow(label: label, shots: g.0, saves: g.1, goals: g.2)
        }

        func row(_ label: String, _ list: [Shot]) -> BreakdownRow? {
            list.isEmpty ? nil : BreakdownRow(label: label, shots: list.count, saves: nil, goals: list.filter(\.isGoal).count)
        }
        situationRows = [
            row("Rush", shots.filter(\.rush)), row("Rebound", shots.filter(\.isReboundShot)),
            row("Screened", shots.filter(\.screened)), row("Breakaway", shots.filter(\.breakaway)),
            row("Royal Road", shots.filter(\.crossIce)), row("Deflection", shots.filter(\.deflection)),
        ].compactMap { $0 }.sorted { $0.shots > $1.shots }
        shotTypeRows = ["Wrist", "Slap", "Snap", "Flick", "Backhand", "Deke", "Wraparound"].compactMap { label in
            let k = label.lowercased()
            return row(label, shots.filter { $0.shotType == k || $0.shotType == k + " shot" })
        }.sorted { $0.shots > $1.shots }
        gradeRows = ["A+", "A", "B", "C"].compactMap { g in row(g, shots.filter { ($0.grade ?? "C") == g }) }

        // Sided zones: pinned shots by position; unpinned sided labels alternate left / right.
        var counters: [String: Int] = [:], zones: [String: (Int, Int)] = [:]
        for s in shots {
            var label: String
            if let x = s.locX, let y = s.locY { label = ShotRules.zoneFromPin(x, y) }
            else {
                let raw = (s.location ?? "").trimmingCharacters(in: .whitespaces)
                let key = raw.lowercased()
                if raw.isEmpty { label = "Unknown" }
                else if key == "point" { label = "Middle point" }
                else if ShotRules.sidedBases.contains(key) {
                    let ck = key + "|" + (s.isGoal ? "goal" : "save")
                    let n = counters[ck] ?? 0; counters[ck] = n + 1
                    label = (n % 2 == 0 ? "Left " : "Right ") + key
                } else { label = raw }
            }
            let z = zones[label] ?? (0, 0)
            zones[label] = (z.0 + 1, z.1 + (s.isGoal ? 1 : 0))
        }
        locationRows = zones.map { BreakdownRow(label: $0.key, shots: $0.value.0, saves: nil, goals: $0.value.1) }
            .sorted { $0.shots > $1.shots }

        // Rebound control by zone (sum of every row for the game)
        func s(_ k: KeyPath<ReboundControl, Int>) -> Int { rebounds.reduce(0) { $0 + $1[keyPath: k] } }
        reboundZones = [
            ReboundZoneRow(label: "Glove", held: s(\.gloveCaught), reb: s(\.gloveRebound), goals: s(\.gloveGoal)),
            ReboundZoneRow(label: "Blocker", held: s(\.blockerGood), reb: s(\.blockerBad), goals: s(\.blockerGoal)),
            ReboundZoneRow(label: "Midsection", held: s(\.midsectionGood), reb: s(\.midsectionBad), goals: s(\.midsectionGoal)),
            ReboundZoneRow(label: "Pads / Stick", held: s(\.padStickGood), reb: s(\.padStickBad), goals: s(\.padStickGoal)),
        ].filter { $0.held + $0.reb + $0.goals > 0 }
        let good = s(\.good), bad = s(\.bad)
        reboundSample = good + bad
        reboundGood = good
        reboundGoodPct = good + bad > 0 ? Double(good) / Double(good + bad) * 100 : nil
        self.puck = PuckSummary(puck)

        // High-danger by location / distance (website isHighDanger)
        let hd = shots.filter(\.isHighDangerByLocation)
        hdShots = hd.count
        hdSV = hd.isEmpty ? nil : Double(hd.count - hd.filter(\.isGoal).count) / Double(hd.count) * 100

        periodDetail = GameReport.periodDetail(shots)
    }
}


extension GameReport {
    /// Website buildPeriodDetail: per-period shots, xG, grades, strength (high danger here = A+ / A grade).
    static func periodDetail(_ shots: [Shot]) -> [PeriodDetail] {
        func sv(_ l: [Shot]) -> Double? { l.isEmpty ? nil : Double(l.count - l.filter(\.isGoal).count) / Double(l.count) * 100 }
        return ["1", "2", "3", "OT"].compactMap { key in
            let list = shots.filter { ShotRules.periodKey($0.period) == key }
            guard !list.isEmpty else { return nil }
            let high = list.filter { $0.grade == "A+" || $0.grade == "A" }
            let ev = list.filter { ShotRules.strength($0.strength) == .even }
            let pk = list.filter { ShotRules.strength($0.strength) == .outnumbered }
            let pp = list.filter { ShotRules.strength($0.strength) == .advantage }
            return PeriodDetail(key: key, label: ["1": "1st", "2": "2nd", "3": "3rd", "OT": "OT"][key]!, list: list, adv: ShotAdvanced(list),
                                hdShots: high.count, hdSV: sv(high), pinned: list.filter { $0.locX != nil && $0.locY != nil }.count,
                                even: (ev.count, sv(ev)), outnumbered: (pk.count, sv(pk)), advantage: (pp.count, sv(pp)))
        }
    }
}

/// Shots / goals / SV% / xGA / GSAx for a list of shots (website subsetStats + strengthRowStats).
struct SubsetStats {
    let shots: Int, goals: Int
    let xga: Double?
    var sv: Double? { shots > 0 ? Double(shots - goals) / Double(shots) * 100 : nil }
    var gsax: Double? { xga.map { $0 - Double(goals) } }
    init(_ list: [Shot]) {
        shots = list.count
        goals = list.filter(\.isGoal).count
        xga = list.isEmpty ? nil : list.reduce(0) { $0 + ($1.xg ?? 0) }
    }
}

// MARK: - KPI deltas (website GO_METRICS)

struct GameKPI {
    enum Better { case higher, lower, none }
    let key: String, label: String, better: Better, flat: Double
    let fmt: (Double) -> String
    let dfmt: (Double) -> String

    static let all: [GameKPI] = [
        GameKPI(key: "svPct", label: "SV%", better: .higher, flat: 0.05, fmt: { String(format: "%.1f%%", $0) }, dfmt: { Fmt.signed($0) + " pts" }),
        GameKPI(key: "gsax", label: "GSAx", better: .higher, flat: 0.05, fmt: { Fmt.signed($0, digits: 2) }, dfmt: { Fmt.signed($0) }),
        GameKPI(key: "svAboveExpected", label: "SV% vs Expected", better: .higher, flat: 0.05, fmt: { Fmt.signed($0) + " pts" }, dfmt: { Fmt.signed($0) + " pts" }),
        GameKPI(key: "gaa", label: "GAA", better: .lower, flat: 0.005, fmt: { String(format: "%.2f", $0) }, dfmt: { Fmt.signed($0, digits: 2) }),
        GameKPI(key: "hdSV", label: "High-Danger SV%", better: .higher, flat: 0.05, fmt: { String(format: "%.1f%%", $0) }, dfmt: { Fmt.signed($0) + " pts" }),
        GameKPI(key: "reboundGoodPct", label: "Rebound Control", better: .higher, flat: 0.05, fmt: { String(format: "%.1f%%", $0) }, dfmt: { Fmt.signed($0) + " pts" }),
        GameKPI(key: "expectedSV", label: "Expected SV%", better: .none, flat: 0.05, fmt: { String(format: "%.1f%%", $0) }, dfmt: { Fmt.signed($0) + " pts" }),
        GameKPI(key: "shotsAgainst", label: "Shots Against", better: .none, flat: 0.5, fmt: { String(Int($0.rounded())) }, dfmt: { ($0 > 0 ? "+" : "") + String(Int($0.rounded())) }),
    ]
    static func kpi(_ key: String) -> GameKPI { all.first { $0.key == key }! }

    /// "up" = good for the goalie, "down" = bad, "flat" = no real change or no direction.
    enum Tone { case up, down, flat }
    func tone(_ d: Double) -> Tone {
        guard abs(d) > flat, better != .none else { return .flat }
        return (better == .higher ? d > 0 : d < 0) ? .up : .down
    }
}

extension GameReport {
    func value(_ key: String) -> Double? {
        switch key {
        case "svPct": return metrics.svPct
        case "gsax": return adv?.gsax
        case "svAboveExpected": return svAboveExpected
        case "gaa": return metrics.gaa
        case "hdSV": return hdSV
        case "reboundGoodPct": return reboundGoodPct
        case "expectedSV": return adv?.expectedSV
        case "shotsAgainst": return Double(metrics.shotsAgainst)
        default: return nil
        }
    }
}

/// Season-to-date numbers before a game (website goPriorAggregate): totals, not averages of percentages.
struct PriorAggregate {
    let values: [String: Double]
    init?(_ reports: [GameReport]) {
        guard !reports.isEmpty else { return nil }
        var v: [String: Double] = [:]
        let shots = reports.reduce(0) { $0 + $1.metrics.shotsAgainst }
        let saves = reports.reduce(0) { $0 + $1.metrics.saves }
        let goals = reports.reduce(0) { $0 + $1.metrics.goals }
        let mins = reports.reduce(0) { $0 + $1.metrics.rateMinutes }
        if shots > 0 { v["svPct"] = Double(saves) / Double(shots) * 100 }
        if mins > 0 { v["gaa"] = Double(goals) / mins * 60 }
        let rows = reports.flatMap(\.shots)
        if !rows.isEmpty {
            let a = ShotAdvanced(rows)
            v["gsax"] = a.gsax / Double(max(1, reports.filter { !$0.shots.isEmpty }.count))
            v["svAboveExpected"] = a.actualSV - a.expectedSV
            v["expectedSV"] = a.expectedSV
            let hd = rows.filter(\.isHighDangerByLocation)
            if !hd.isEmpty { v["hdSV"] = Double(hd.count - hd.filter(\.isGoal).count) / Double(hd.count) * 100 }
        }
        let good = reports.reduce(0) { $0 + $1.reboundGood }
        let total = reports.reduce(0) { $0 + $1.reboundSample }
        if total > 0 { v["reboundGoodPct"] = Double(good) / Double(total) * 100 }
        v["shotsAgainst"] = Double(shots) / Double(reports.count)
        values = v
    }
}

// MARK: - Film timing (website goFilmShotTime)

enum FilmTiming {
    /// Where a shot sits in a full game video, in seconds, or nil if it isn't linked to that video.
    static func time(of shot: Shot, in full: GameVideo, clips: [String: GameVideo]) -> Double? {
        if let known = full.publishedTimes[shot.shotKey] { return known }
        if shot.gameVideoId == full.id.value, let start = shot.clipStart { return start + 4 }
        if let v = shot.gameVideoId, let clip = clips[v], let path = clip.storagePath,
           let m = path.range(of: #"_(\d+)_(\d+(?:\.\d+)?)s\.mp4$"#, options: .regularExpression) {
            let parts = path[m].dropFirst().dropLast(5).split(separator: "_")
            if parts.count == 2, String(parts[0]) == full.id.value, let sec = Double(parts[1]) { return sec + 4 }
        }
        return nil
    }
}
