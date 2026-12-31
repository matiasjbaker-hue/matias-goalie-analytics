import SwiftUI
import Charts

// The website's season tabs (Period Breakdown, Shot Situations, Rebound Control, Skill Trends,
// Puck Playing), same calculations and labels, in the Figma card style. All follow the season
// picked in the app.

// MARK: - Shared pieces

private struct SectionScreen<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: GoalieStore
    var body: some View {
        VStack(spacing: 0) {
            AppBar(title: title, onBack: { dismiss() }) { SeasonPicker() }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(subtitle).font(.sora(14)).foregroundStyle(.white.opacity(0.65)).padding(.top, 4)
                    content
                }
                .padding(.horizontal, NX.margin).padding(.bottom, 40)
            }
        }
        .nxScreen()
    }
}

private struct Tile: View {
    let label: String
    let value: String
    var note: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FGCardLabel(text: label)
            Text(value).font(.sora(28, .light)).foregroundStyle(.white).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            if let note { Text(note).font(.sora(11)).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true) }
        }
        .fgCard(padding: 16, radius: 22)
    }
}

private func grid2<C: View>(@ViewBuilder _ c: () -> C) -> some View {
    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12, content: c)
}

private func pct(_ v: Double?, _ d: Int = 1) -> String { v.map { String(format: "%.\(d)f%%", $0) } ?? "—" }
private func signed2(_ v: Double?) -> String { v.map { Fmt.signed($0, digits: 2) } ?? "—" }

private func sectionTitle(_ t: String, _ sub: String? = nil) -> some View {
    VStack(alignment: .leading, spacing: 4) {
        Text(t).font(.fgSection).foregroundStyle(.white)
        if let sub { Text(sub).font(.sora(13)).foregroundStyle(.white.opacity(0.6)) }
    }
    .padding(.top, 10)
}

private func barChart(_ items: [(String, Double)], color: Color = NX.ice, format: @escaping (Double) -> String = { String(Int($0)) }, height: CGFloat = 150) -> some View {
    Chart(Array(items.enumerated()), id: \.offset) { _, it in
        BarMark(x: .value("x", it.0), y: .value("y", it.1))
            .foregroundStyle(LinearGradient(colors: [FG.litTop, FG.barBottom], startPoint: .top, endPoint: .bottom))
            .cornerRadius(5)
            .annotation(position: .top) { Text(format(it.1)).font(.sora(11, .semibold)).foregroundStyle(.white.opacity(0.8)) }
    }
    .chartYAxis(.hidden)
    .chartXAxis { AxisMarks { _ in AxisValueLabel().foregroundStyle(NX.textMuted).font(.sora(11)) } }
    .frame(height: height)
}

// MARK: - Period Breakdown (website renderPeriods + period detail)

struct PeriodBreakdownView: View {
    @EnvironmentObject private var store: GoalieStore
    var body: some View {
        let groups = periodTotals()
        let detail = GameReport.periodDetail(store.seasonShots)
        SectionScreen(title: "Period breakdown", subtitle: "How you perform in each period of the game, \(store.seasonTitle).") {
            grid2 {
                ForEach(["1", "2", "3", "OT"], id: \.self) { k in
                    Tile(label: k == "OT" ? "OT SV%" : "\(label(k)) period SV%", value: groups[k].map { $0.shots > 0 ? pct($0.sv) : "—" } ?? "—")
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                FGCardLabel(text: "Goals against by period")
                barChart(["1", "2", "3", "OT"].map { (label($0), Double(groups[$0]?.goals ?? 0)) })
            }.fgCard(padding: 16)
            VStack(alignment: .leading, spacing: 10) {
                FGCardLabel(text: "SV% by period")
                barChart(["1", "2", "3", "OT"].compactMap { k in groups[k].flatMap { $0.shots > 0 ? (label(k), $0.sv ?? 0) : nil } },
                         format: { String(format: "%.1f%%", $0) })
            }.fgCard(padding: 16)
            TableCard(title: "Period statistics", headers: ["Period", "Shots", "Saves", "GA", "SV%"],
                      rows: ["1", "2", "3", "OT"].map { k in let g = groups[k]; return [label(k), "\(g?.shots ?? 0)", "\(g?.saves ?? 0)", "\(g?.goals ?? 0)", g.map { $0.shots > 0 ? pct($0.sv) : "—" } ?? "—"] },
                      svColumn: 4, svValues: ["1", "2", "3", "OT"].map { groups[$0]?.sv })
            if !detail.isEmpty {
                sectionTitle("Shot maps by period", "Where shots came from in each period this season, as seen from your net. Dashed ring = goal against.")
                grid2 {
                    ForEach(detail) { d in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(d.label) period").font(.sora(13, .semibold)).foregroundStyle(.white)
                            ShotMapView(shots: d.list, showLabels: false).clipShape(RoundedRectangle(cornerRadius: 8))
                            Text("\(d.adv.shots) shots · \(d.adv.goals) GA · SV% \(pct(d.adv.actualSV)) · \(d.pinned) of \(d.adv.shots) pinned")
                                .font(.sora(10)).foregroundStyle(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
                        }
                        .fgCard(padding: 12, radius: 20)
                    }
                }
                ShotMapLegend()
                TableCard(title: "Expected goals by period", headers: ["Period", "Shots", "GA", "SV%", "Exp SV%", "xGA", "GSAx"],
                          rows: detail.map { [$0.label, "\($0.adv.shots)", "\($0.adv.goals)", pct($0.adv.actualSV), pct($0.adv.expectedSV), String(format: "%.2f", $0.adv.xGA), Fmt.signed($0.adv.gsax, digits: 2)] },
                          svColumn: 3, svValues: detail.map { $0.adv.actualSV })
                TableCard(title: "Shot quality by period", headers: ["Period", "A+", "A", "B", "C", "HD SV%"],
                          rows: detail.map { d in [d.label, "\(d.adv.grades["A+"] ?? 0)", "\(d.adv.grades["A"] ?? 0)", "\(d.adv.grades["B"] ?? 0)", "\(d.adv.grades["C"] ?? 0)", d.hdShots > 0 ? "\(pct(d.hdSV)) (\(d.hdShots))" : "—"] })
                TableCard(title: "Strength by period", headers: ["Period", "Even", "Penalty kill", "Power play"],
                          rows: detail.map { d in [d.label, cell(d.even), cell(d.outnumbered), cell(d.advantage)] })
            }
        }
    }
    private func cell(_ c: (shots: Int, sv: Double?)) -> String { c.shots > 0 ? "\(c.shots) · \(pct(c.sv))" : "—" }
    private func label(_ k: String) -> String { ["1": "1st", "2": "2nd", "3": "3rd", "OT": "OT"][k]! }

    struct Totals { var shots = 0, saves = 0, goals = 0; var sv: Double? { shots > 0 ? Double(saves) / Double(shots) * 100 : nil } }
    private func periodTotals() -> [String: Totals] {
        var r: [String: Totals] = [:]
        for row in store.seasonPeriods {
            var p = ShotRules.norm(row.period)
            if p == "1st" { p = "1" }; if p == "2nd" { p = "2" }; if p == "3rd" { p = "3" }; if p == "overtime" || p == "ot" { p = "OT" }
            guard ["1", "2", "3", "OT"].contains(p) else { continue }
            var t = r[p] ?? Totals()
            t.shots += row.shotsAgainst; t.saves += row.saves; t.goals += row.goalsAgainst
            r[p] = t
        }
        // Website: saves recorded as 0 with shots means saves weren't entered.
        for (k, var t) in r where t.saves == 0 && t.shots > 0 { t.saves = max(0, t.shots - t.goals); r[k] = t }
        return r
    }
}

// MARK: - Shot Situations (website renderSituational)

struct ShotSituationsView: View {
    @EnvironmentObject private var store: GoalieStore
    @State private var detail: Shot?
    @State private var laneResult = "all"
    @State private var laneType = "all"
    @State private var laneFrom = ""
    @State private var laneGame = ""
    @State private var mapType = ""
    @State private var mapSituation = ""

    /// Website shot map filters.
    private static let mapTypes = [("", "All shot types"), ("wrist", "Wrist"), ("slap", "Slap"), ("snap", "Snap"), ("flick", "Flick"),
                                   ("backhand", "Backhand"), ("deke", "Deke"), ("wraparound", "Wraparound")]
    private static let mapSituations: [(String, String, (Shot) -> Bool)] = [
        ("", "All situations", { _ in true }), ("rush", "Rush", { $0.rush }), ("rebound", "Rebound", { $0.isReboundShot }),
        ("screened", "Screened", { $0.screened }), ("breakaway", "Breakaway", { $0.breakaway }), ("onetimer", "One-timer", { $0.isOneTimer }),
        ("royal", "Royal road", { $0.isRoyalRoad }), ("double", "Double royal road", { $0.doubleRoyalRoad }),
        ("lowhigh", "Low-to-high", { $0.passLowToHigh }), ("deflection", "Deflection", { $0.deflection }),
        ("extended", "Extended possession", { $0.releaseCategory == "extended" }), ("quick", "Quick release", { $0.releaseCategory == "quick" }),
        ("turnover", "Off a turnover", { $0.turnoverShot }), ("draw", "Off a draw", { $0.drawShot }),
    ]

    private func shotMapCard(_ shots: [Shot]) -> some View {
        let filtered = !mapType.isEmpty || !mapSituation.isEmpty
        let test = Self.mapSituations.first { $0.0 == mapSituation }?.2 ?? { _ in true }
        let list = shots.filter { (mapType.isEmpty || $0.shotType == mapType || $0.shotType == mapType + " shot") && test($0) }
        let pinned = list.filter { $0.locX != nil }.count, goals = list.filter(\.isGoal).count
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                FGCardLabel(text: "Shot map")
                Spacer()
                if filtered {
                    Button("Reset") { Haptics.select(); mapType = ""; mapSituation = "" }
                        .font(.sora(12, .semibold)).foregroundStyle(NX.ice)
                        .padding(.vertical, 12).contentShape(Rectangle()).padding(.vertical, -12)
                        .accessibilityLabel("Reset shot map filters")
                }
            }
            Text("Every pinned shot this season, as seen from your net.").font(.nxCaption).foregroundStyle(NX.textMuted)
            HStack(spacing: 8) {
                filterMenu("Shot type", $mapType, Self.mapTypes)
                filterMenu("Situation", $mapSituation, Self.mapSituations.map { ($0.0, $0.1) })
            }
            ShotMapView(shots: list, onTap: { detail = $0 }).clipShape(RoundedRectangle(cornerRadius: 10))
            ShotMapLegend()
            Text(filtered
                 ? (list.isEmpty ? "No shots match those filters."
                    : "\(list.count) shot\(list.count == 1 ? "" : "s") match, \(goals) goal\(goals == 1 ? "" : "s") against, SV% \(pct(SubsetStats(list).sv)). \(pinned) \(pinned == 1 ? "has" : "have") a pinned location.")
                 : pinned == 0 ? "No pinned shots yet. Shots tagged on the rink map appear here. Older shots were tagged by zone only, so they can't be plotted."
                 : "\(pinned) of \(shots.count) shots have a pinned location\(pinned < shots.count ? " (older shots were tagged by zone only, so they aren't plotted)." : ".") Tap a dot for details.")
                .font(.nxCaption).foregroundStyle(NX.textMuted)
        }
        .fgCard(padding: 16)
    }

    var body: some View {
        let shots = store.seasonShots
        let situations: [(String, [Shot])] = [
            ("Rush / transition", shots.filter(\.rush)), ("Breakaways", shots.filter(\.breakaway)),
            ("Rebound shots", shots.filter(\.isReboundShot)), ("Screened shots", shots.filter(\.screened)),
            ("Deflections", shots.filter(\.deflection)),
        ]
        let pass: [(String, (Shot) -> Bool)] = [
            ("Low-to-high pass", { $0.passLowToHigh }), ("Royal road", { $0.crossIce }), ("Double royal road", { $0.doubleRoyalRoad }),
            ("One-timers", { $0.isOneTimer }), ("Extended possession (shot in stride)", { $0.releaseCategory == "extended" }),
            ("Quick release", { $0.releaseCategory == "quick" }), ("Off a turnover", { $0.turnoverShot }), ("Off a draw", { $0.drawShot }),
        ]
        let passTagged = shots.filter { s in pass.contains { $0.1(s) } }.count
        SectionScreen(title: "Shot situations", subtitle: "Find the situations, shot qualities and play types that give you the most room to improve.") {
            shotMapCard(shots)

            sectionTitle("Situation-specific performance", "Use these breakdowns to identify technical or tactical situations that deserve more practice.")
            grid2 { ForEach(situations, id: \.0) { situationCard($0.0, SubsetStats($0.1)) } }

            sectionTitle("Pass & possession", passTagged > 0 ? "\(passTagged) of \(shots.count) shots carry a pass/possession tag." : "No shots have pass/possession tags yet. They are added while tagging a game.")
            grid2 { ForEach(pass, id: \.0) { p in situationCard(p.0, SubsetStats(shots.filter(p.1)), gsax: true) } }

            lanesCard(shots)
            strengthCard(shots)

            VStack(alignment: .leading, spacing: 8) {
                FGCardLabel(text: "Development priority")
                Text(priority(situations + pass.map { ($0.0, shots.filter($0.1)) })).font(.sora(14)).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            }
            .fgCard(padding: 16)
        }
        .sheet(item: Binding(get: { detail.map { IdentShot(shot: $0) } }, set: { detail = $0?.shot })) { d in
            ShotDetailSheet(shot: d.shot, t: nil, onWatchClip: {})
        }
    }

    struct IdentShot: Identifiable { let id = UUID(); let shot: Shot }

    private func situationCard(_ title: String, _ s: SubsetStats, gsax: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.sora(14, .semibold)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            row("Shots", "\(s.shots)")
            row("SV%", pct(s.sv), color: s.sv.map { $0 >= 92 ? NX.success : ($0 < 88 ? NX.error : .white) } ?? .white)
            row("Goals", "\(s.goals)")
            if gsax { row("GSAx", signed2(s.gsax)) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .fgCard(padding: 14, radius: 20)
    }

    private func row(_ k: String, _ v: String, color: Color = .white) -> some View {
        HStack { Text(k).font(.sora(12)).foregroundStyle(.white.opacity(0.6)); Spacer(); Text(v).font(.sora(14, .semibold)).foregroundStyle(color).monospacedDigit() }
    }

    /// Website renderPassLanes with its filters.
    private func lanesCard(_ shots: [Shot]) -> some View {
        let base = shots.filter { ShotMapView.passOrigin($0) != nil }
        let types: [String: (Shot) -> Bool] = [
            "royal": { $0.isRoyalRoad }, "double": { $0.doubleRoyalRoad },
            "lowhigh": { $0.passLowToHigh },
        ]
        let list = base.filter { s in
            (laneResult == "all" || (laneResult == "goal") == s.isGoal) && (laneType == "all" || types[laneType]!(s))
                && (laneFrom.isEmpty || s.prePassLocation == laneFrom) && (laneGame.isEmpty || s.gameId == laneGame)
        }
        let gameIds = Array(Set(base.compactMap(\.gameId))).sorted()
        return VStack(alignment: .leading, spacing: 10) {
            FGCardLabel(text: "Passing lanes before the shot")
            HStack(spacing: 8) {
                filterMenu("Result", $laneResult, [("all", "All"), ("goal", "Goals"), ("save", "Saves")])
                filterMenu("Pass", $laneType, [("all", "All passes"), ("royal", "Royal road (any)"), ("double", "Double royal road"), ("lowhigh", "Low-to-high")])
            }
            HStack(spacing: 8) {
                filterMenu("From", $laneFrom, [("", "From anywhere")] + ShotMapView.passAnchors.keys.sorted().map { ($0, ShotMapView.passLabels[$0] ?? $0) })
                filterMenu("Game", $laneGame, [("", "All games")] + gameIds.map { id in
                    (id, store.games.first { $0.game.id.value == id }.map { "\($0.game.dateString ?? "") vs \($0.game.opponentName)" } ?? "Game \(id)")
                })
            }
            ShotMapView(shots: list, showLabels: false, lanes: true).clipShape(RoundedRectangle(cornerRadius: 10))
            Text(base.isEmpty ? "No passing lanes yet. Tag a pass location and pin the shot on the map and the lane shows up here."
                 : list.isEmpty ? "No shots match those filters."
                 : "Showing \(list.count) of \(base.count) shot\(base.count == 1 ? "" : "s") with a pass location tagged. Each arrow runs from where the pass came from to where the shot was taken; lanes are approximate.")
                .font(.nxCaption).foregroundStyle(NX.textMuted)
        }
        .fgCard(padding: 16)
    }

    private func filterMenu(_ title: String, _ sel: Binding<String>, _ options: [(String, String)]) -> some View {
        Menu {
            Picker(title, selection: sel) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }
        } label: {
            HStack(spacing: 4) {
                Text(options.first { $0.0 == sel.wrappedValue }?.1 ?? title).font(.sora(12, .semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(.white).padding(.horizontal, 12).frame(height: 32).frame(maxWidth: .infinity)
            .background(Capsule().fill(Color.white.opacity(0.08))).overlay(Capsule().stroke(NX.borderSubtle))
        }
    }

    /// Website renderStrengthBreakdown.
    private func strengthCard(_ shots: [Shot]) -> some View {
        let order = ["5v5", "4v4", "3v3", "4v5", "3v5", "3v4", "5v6", "5v4", "5v3", "4v3"]
        let cats: [(ShotRules.Strength, String)] = [(.even, "Even strength"), (.outnumbered, "Penalty kill (outnumbered)"), (.advantage, "Power play (we have the advantage)")]
        var rows: [[String]] = []
        var headings: Set<Int> = []
        for (c, label) in cats {
            let list = shots.filter { ShotRules.strength($0.strength) == c }
            guard !list.isEmpty else { continue }
            // Category rows are headings only; the numbers live on the exact-skater rows.
            headings.insert(rows.count)
            rows.append([label])
            let rank = { (st: String) in order.firstIndex(of: st) ?? 99 }
            for (st, sub) in Dictionary(grouping: list, by: { $0.strength ?? "" }).sorted(by: { (rank($0.key), $0.key) < (rank($1.key), $1.key) }) {
                rows.append(r("   " + st, SubsetStats(sub)))
            }
        }
        let untagged = shots.filter { ShotRules.strength($0.strength) == .untagged }
        if !untagged.isEmpty { rows.append(r("Not tagged", SubsetStats(untagged))) }
        if !shots.isEmpty { rows.append(r("All shots", SubsetStats(shots))) }
        return TableCard(title: "Game strength", headers: ["Strength", "Shots", "GA", "SV%", "xGA", "GSAx"], rows: rows,
                         note: rows.isEmpty ? "No shots yet." : "Strength is tagged on each shot (5v5, 4v5...). Penalty kill = your team is short-handed.", headingRows: headings)
    }
    private func r(_ label: String, _ s: SubsetStats) -> [String] {
        [label, "\(s.shots)", "\(s.goals)", pct(s.sv), s.xga.map { String(format: "%.2f", $0) } ?? "—", signed2(s.gsax)]
    }

    /// Website situationalPriority.
    private func priority(_ situations: [(String, [Shot])]) -> String {
        let names = ["Royal road": "royal road shots", "Rush / transition": "rush chances", "Rebound shots": "rebound shots",
                     "Screened shots": "screened shots", "One-timers": "one-timers", "Deflections": "deflections"]
        let c = situations.compactMap { s -> (String, Double, Int)? in
            guard let n = names[s.0] else { return nil }
            let st = SubsetStats(s.1)
            guard let sv = st.sv, st.shots >= 3 else { return nil }
            return (n, sv, st.shots)
        }.sorted { $0.1 < $1.1 }
        guard let p = c.first else { return "You need at least 3 tracked shots in a situation before this identifies it as a potential development priority." }
        return "Current area to investigate: \(p.0) are currently your lowest-performing tracked situation at \(String(format: "%.1f", p.1))% SV. This should not automatically be treated as a weakness. Use video to find whether the issue is positioning, tracking, depth, movement, rebound control or execution."
    }
}

// MARK: - Rebound Control (website renderReboundControl + renderReboundReview)

struct ReboundControlView: View {
    @EnvironmentObject private var store: GoalieStore
    @State private var kind = "problems"
    @State private var zone = ""
    @State private var clip: FilmCue?

    var body: some View {
        let rows = store.seasonRebounds
        let sum = { (k: KeyPath<ReboundControl, Int>) -> Int in rows.reduce(0) { $0 + $1[keyPath: k] } }
        let dirs: [(String, Int, Int, Int)] = [
            ("Glove", sum(\.gloveCaught), sum(\.gloveRebound), sum(\.gloveGoal)),
            ("Blocker", sum(\.blockerGood), sum(\.blockerBad), sum(\.blockerGoal)),
            ("Body", sum(\.midsectionGood), sum(\.midsectionBad), sum(\.midsectionGoal)),
            ("Pad / Stick", sum(\.padStickGood), sum(\.padStickBad), sum(\.padStickGoal)),
        ]
        let good = dirs.reduce(0) { $0 + $1.1 }, bad = dirs.reduce(0) { $0 + $1.2 }
        let total = good + bad
        SectionScreen(title: "Rebound control", subtitle: "Dedicated analysis of directional rebound-control execution, \(store.seasonTitle).") {
            grid2 {
                Tile(label: "Total events", value: "\(total)")
                Tile(label: "Good rebounds", value: "\(good)")
                Tile(label: "Bad rebounds", value: "\(bad)")
                Tile(label: "Good rebound %", value: total > 0 ? pct(Double(good) / Double(total) * 100) : "—")
            }
            VStack(alignment: .leading, spacing: 10) {
                FGCardLabel(text: "Good vs bad rebounds")
                barChart([("Good", Double(good)), ("Bad", Double(bad))])
            }.fgCard(padding: 16)
            VStack(alignment: .leading, spacing: 10) {
                FGCardLabel(text: "Good vs bad by direction")
                Chart {
                    ForEach(dirs, id: \.0) { d in
                        BarMark(x: .value("Direction", d.0), y: .value("Count", d.1)).foregroundStyle(by: .value("Type", "Good")).position(by: .value("Type", "Good")).cornerRadius(4)
                        BarMark(x: .value("Direction", d.0), y: .value("Count", d.2)).foregroundStyle(by: .value("Type", "Bad")).position(by: .value("Type", "Bad")).cornerRadius(4)
                    }
                }
                .chartForegroundStyleScale(["Good": NX.success, "Bad": NX.error])
                .chartLegend(position: .top, alignment: .leading)
                .chartXAxis { AxisMarks { _ in AxisValueLabel().foregroundStyle(NX.textMuted).font(.sora(11)) } }
                .chartYAxis { AxisMarks(position: .leading) { _ in AxisGridLine().foregroundStyle(Color.white.opacity(0.07)); AxisValueLabel().foregroundStyle(NX.textMuted).font(.nxCaption) } }
                .frame(height: 170)
            }.fgCard(padding: 16)
            VStack(alignment: .leading, spacing: 10) {
                FGCardLabel(text: "Goal-associated outcomes by direction")
                barChart(dirs.map { ($0.0, Double($0.3)) })
            }.fgCard(padding: 16)
            TableCard(title: "Directional breakdown", headers: ["Direction", "Good", "Bad", "Total", "Good %", "Goals"],
                      rows: dirs.map { d in [d.0, "\(d.1)", "\(d.2)", "\(d.1 + d.2)", d.1 + d.2 > 0 ? pct(Double(d.1) / Double(d.1 + d.2) * 100) : "—", "\(d.3)"] })
            review
        }
        .fullScreenCover(item: $clip) { FilmPlayerView(cue: $0) }
    }

    private var review: some View {
        let all = store.seasonShots
        let list = all.filter { s in
            if kind == "second" { return s.isReboundShot }
            guard let k = s.reboundKind else { return false }
            if !zone.isEmpty && s.reboundZone != zone { return false }
            if kind == "bad" { return k == "bad" }
            if kind == "goals" { return k == "goal" }
            return k == "bad" || k == "goal"
        }
        let labels = ["glove_caught": "Glove Caught", "glove_rebound": "Glove Rebound", "glove_goal": "Glove Goal",
                      "blocker_good": "Blocker Good", "blocker_bad": "Blocker Bad", "blocker_goal": "Blocker Goal",
                      "midsection_good": "Midsection Good", "midsection_bad": "Midsection Bad", "midsection_goal": "Midsection Goal",
                      "pad_stick_good": "Pad/Stick Good", "pad_stick_bad": "Pad/Stick Bad", "pad_stick_goal": "Pad/Stick Goal"]
        let tagged = all.contains { $0.reboundKind != nil }
        return VStack(alignment: .leading, spacing: 10) {
            FGCardLabel(text: "Rebound review")
            Text("Every shot with a tagged rebound outcome, with its clip.").font(.nxCaption).foregroundStyle(NX.textMuted)
            HStack(spacing: 8) {
                menu($kind, [("problems", "Bad rebounds and goals"), ("bad", "Bad rebounds only"), ("goals", "Goals only"), ("second", "Rebound chances against")])
                menu($zone, [("", "Any body part"), ("glove", "Glove"), ("blocker", "Blocker"), ("midsection", "Midsection"), ("pad_stick", "Pads / stick")])
            }
            if list.isEmpty {
                Text(kind != "second" && !tagged ? "No shots have a rebound outcome tagged yet." : "Nothing matches this filter.")
                    .font(.sora(13)).foregroundStyle(.white.opacity(0.6)).padding(.vertical, 6)
            } else {
                Text("\(list.count) shot\(list.count == 1 ? "" : "s").").font(.sora(12)).foregroundStyle(.white.opacity(0.5))
                ForEach(Array(list.prefix(60).enumerated()), id: \.offset) { _, s in
                    let g = store.games.first { $0.game.id.value == s.gameId }
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind == "second" ? "Rebound chance" : (labels[s.reboundTag ?? ""] ?? "—")).font(.sora(13, .semibold)).foregroundStyle(.white)
                            Text("\(g?.game.dateString ?? "—") · vs \(g?.game.opponentName ?? "—") · P\(s.period ?? "?")").font(.sora(11)).foregroundStyle(.white.opacity(0.55))
                        }
                        Spacer()
                        Text(s.isGoal ? "Goal" : "Save").font(.sora(11, .semibold)).foregroundStyle(s.isGoal ? NX.error : NX.success)
                        Button {
                            if let v = s.gameVideoId { clip = FilmCue(videoId: v, start: s.clipStart ?? 0, title: s.isGoal ? "Goal" : "Save") }
                        } label: {
                            Image(systemName: "play.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 30, height: 30).background(Circle().fill(Color.white.opacity(s.gameVideoId == nil ? 0.03 : 0.1)))
                        }
                        .disabled(s.gameVideoId == nil)
                        .accessibilityLabel(s.gameVideoId == nil ? "No clip" : "Watch clip")
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .fgCard(padding: 16)
    }

    private func menu(_ sel: Binding<String>, _ options: [(String, String)]) -> some View {
        Menu {
            Picker("", selection: sel) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }
        } label: {
            HStack(spacing: 4) {
                Text(options.first { $0.0 == sel.wrappedValue }?.1 ?? "").font(.sora(12, .semibold)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(.white).padding(.horizontal, 12).frame(height: 32).frame(maxWidth: .infinity)
            .background(Capsule().fill(Color.white.opacity(0.08))).overlay(Capsule().stroke(NX.borderSubtle))
        }
    }
}

// MARK: - Puck Playing (website renderPuckPlaying)

struct PuckPlayingView: View {
    @EnvironmentObject private var store: GoalieStore
    var body: some View {
        let rows = store.seasonPuck
        let p = PuckSummary(rows)
        let rf = p?.rimsFaced ?? 0, rs = p?.rimsStopped ?? 0, pa = p?.passAttempts ?? 0, pc = p?.passesCompleted ?? 0
        SectionScreen(title: "Puck playing", subtitle: "Track how effectively you stop rims and turn puck touches into controlled passes.") {
            grid2 {
                Tile(label: "Rims stopped", value: rf > 0 ? "\(rs)" : "—", note: "Rimmed pucks stopped and controlled.")
                Tile(label: "Rim stop %", value: rf > 0 ? pct(Double(rs) / Double(rf) * 100) : "—", note: "Rims stopped ÷ rims faced.")
                Tile(label: "Pass completion %", value: pa > 0 ? pct(Double(pc) / Double(pa) * 100) : "—", note: "Completed ÷ attempts.")
                Tile(label: "Passes completed", value: pa > 0 ? "\(pc)" : "—", note: pa > 0 ? "\(pc) / \(pa) attempts" : "No pass data")
            }
            VStack(alignment: .leading, spacing: 10) {
                FGCardLabel(text: "Puck-playing breakdown")
                Text("Game-by-game puck-playing execution for the current season.").font(.nxCaption).foregroundStyle(NX.textMuted)
                ScrollView(.horizontal, showsIndicators: false) {
                    MiniTable(headers: ["Date", "Opponent", "Rims faced", "Rims stopped", "Rim stop %", "Pass att.", "Passes comp.", "Converted %"],
                              rows: store.seasonGames.compactMap { g in
                                  let r = store.puckByGame[g.game.id.value] ?? []
                                  guard !r.isEmpty else { return nil }
                                  let f = Int(r.reduce(0) { $0 + $1.n("rims_faced") }), s = Int(r.reduce(0) { $0 + $1.n("rims_stopped") })
                                  let a = Int(r.reduce(0) { $0 + $1.n("pass_attempts") }), c = Int(r.reduce(0) { $0 + $1.n("passes_completed") })
                                  return [g.game.dateString ?? "—", g.game.opponentName, "\(f)", "\(s)", f > 0 ? pct(Double(s) / Double(f) * 100) : "—",
                                          "\(a)", "\(c)", a > 0 ? pct(Double(c) / Double(a) * 100) : "—"]
                              })
                    .frame(minWidth: 560)
                }
                Text("Rim stop % = rims stopped ÷ rims faced. Passes converted % = completed passes ÷ pass attempts.").font(.nxCaption).foregroundStyle(NX.textMuted)
            }
            .fgCard(padding: 16)
            if let p {
                TableCard(title: "Rims by side and height", headers: ["Rim", "Faced", "Stopped", "Stop %"],
                          rows: p.rimRows.map { [$0.label, "\($0.a)", "\($0.b)", pct($0.pct)] } + [["All rims", "\(rf)", "\(rs)", rf > 0 ? pct(Double(rs) / Double(rf) * 100) : "—"]],
                          note: "Rims off the forecheck against.")
                TableCard(title: "Passes by type", headers: ["Pass", "Attempts", "Completed", "Converted %"],
                          rows: p.passRows.map { [$0.label, "\($0.a)", "\($0.b)", pct($0.pct)] } + [["All passes", "\(pa)", "\(pc)", pa > 0 ? pct(Double(pc) / Double(pa) * 100) : "—"]],
                          note: "Converted % = completed passes divided by attempts.")
            } else {
                Text("No puck-playing data yet this season.").font(.sora(13)).foregroundStyle(.white.opacity(0.6)).fgCard(padding: 16)
            }
            VStack(alignment: .leading, spacing: 8) {
                FGCardLabel(text: "How to read this")
                Text("Rim stop % measures your ability to get to rimmed pucks and stop them before they continue around the boards. Passes converted % measures how often your puck touches turn into completed passes. Use both together to judge puck-playing execution rather than simply counting touches.")
                    .font(.sora(13)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            }
            .fgCard(padding: 16)
        }
    }
}
