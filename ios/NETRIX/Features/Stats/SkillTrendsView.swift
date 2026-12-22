import SwiftUI
import Charts

/// The website's Skill Trends tab (renderIncremental, renderRecentForm, renderBaselineTrend,
/// renderPeerComparison): same windows, thresholds and wording.
struct SkillTrendsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: GoalieStore
    @State private var peers: PeerData?
    @State private var peerMessage: String?

    var body: some View {
        let sorted = store.chronologicalSeasonGames
        VStack(spacing: 0) {
            AppBar(title: "Skill trends", onBack: { dismiss() }) { SeasonPicker() }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("How your game is developing over time, \(store.seasonTitle).").font(.sora(14)).foregroundStyle(.white.opacity(0.65)).padding(.top, 4)
                    recentForm(sorted)
                    baseline(sorted)
                    peerCard
                    stopping
                    factors(sorted)
                    seasonLong(sorted)
                    focus
                }
                .padding(.horizontal, NX.margin).padding(.bottom, 40)
            }
        }
        .nxScreen()
        .task(id: store.seasonTitle) { await loadPeers() }
    }

    // MARK: Context (website baselineContext / computeFormWindow)

    struct Ctx {
        let games: [GameMetrics]
        let shots: [Shot]
        let rebound: [ReboundControl]
        let puck: [PuckRow]
        var shotsAgainst: Int { games.reduce(0) { $0 + $1.shotsAgainst } }
        var saves: Int { games.reduce(0) { $0 + $1.saves } }
        var goals: Int { games.reduce(0) { $0 + $1.goals } }
        var minutes: Double { games.reduce(0) { $0 + $1.rateMinutes } }
    }
    private func ctx(_ g: [GameMetrics]) -> Ctx {
        Ctx(games: g, shots: g.flatMap { store.shotsByGame[$0.game.id.value] ?? [] },
            rebound: g.flatMap { store.reboundsByGame[$0.game.id.value] ?? [] }, puck: g.flatMap { store.puckByGame[$0.game.id.value] ?? [] })
    }

    struct Def {
        let group: String, label: String
        let fmt: (Double) -> String
        let pts: Bool, thr: Double, minN: Int, noun: String
        var lowerIsBetter = false, inlineOnly = false
        let calc: (Ctx) -> (Double?, Int)
    }
    private static let pctF: (Double) -> String = { String(format: "%.1f%%", $0) }

    /// Website baselineStatDefs.
    private var defs: [Def] {
        func shotSV(_ group: String, _ label: String, _ test: @escaping (Shot) -> Bool, _ thr: Double = 5, _ minN: Int = 6) -> Def {
            Def(group: group, label: label, fmt: Self.pctF, pts: true, thr: thr, minN: minN, noun: "shots") { c in let s = SubsetStats(c.shots.filter(test)); return (s.sv, s.shots) }
        }
        func rz(_ label: String, _ g: KeyPath<ReboundControl, Int>, _ b: KeyPath<ReboundControl, Int>) -> Def {
            Def(group: "Rebound control", label: label, fmt: Self.pctF, pts: true, thr: 8, minN: 5, noun: "rebounds") { c in
                let gg = c.rebound.reduce(0) { $0 + $1[keyPath: g] }, bb = c.rebound.reduce(0) { $0 + $1[keyPath: b] }
                return (gg + bb > 0 ? Double(gg) / Double(gg + bb) * 100 : nil, gg + bb)
            }
        }
        func puck(_ label: String, _ noun: String, _ thr: Double = 10, _ minN: Int = 5, _ pick: @escaping (Ctx) -> (Double, Double)) -> Def {
            Def(group: "Puck playing", label: label, fmt: Self.pctF, pts: true, thr: thr, minN: minN, noun: noun) { c in let (n, d) = pick(c); return (d > 0 ? n / d * 100 : nil, Int(d)) }
        }
        func sum(_ c: Ctx, _ k: String) -> Double { c.puck.reduce(0) { $0 + $1.n(k) } }
        func grade(_ g: String) -> (Shot) -> Bool { { ($0.grade ?? "C") == g } }
        func type(_ t: String) -> (Shot) -> Bool { { $0.shotType == t } }
        func strength(_ s: ShotRules.Strength) -> (Shot) -> Bool { { ShotRules.strength($0.strength) == s } }
        // Passes with no recorded type count as forehand (website puckBreakdown).
        func forehandPasses(_ c: Ctx) -> (Double, Double) {
            let att = sum(c, "pass_attempts_forehand") + max(0, sum(c, "pass_attempts") - sum(c, "pass_attempts_forehand") - sum(c, "pass_attempts_backhand") - sum(c, "pass_attempts_stretch"))
            let comp = sum(c, "passes_completed_forehand") + max(0, sum(c, "passes_completed") - sum(c, "passes_completed_forehand") - sum(c, "passes_completed_backhand") - sum(c, "passes_completed_stretch"))
            return (comp, att)
        }
        return [
            Def(group: "Overall", label: "Save %", fmt: Self.pctF, pts: true, thr: 1, minN: 20, noun: "shots") { c in (c.shotsAgainst > 0 ? Double(c.saves) / Double(c.shotsAgainst) * 100 : nil, c.shotsAgainst) },
            Def(group: "Overall", label: "GAA", fmt: { String(format: "%.2f", $0) }, pts: false, thr: 0.15, minN: 1, noun: "games", lowerIsBetter: true) { c in (c.minutes > 0 ? Double(c.goals) / c.minutes * 60 : nil, c.games.count) },
            Def(group: "Overall", label: "SV% above expected", fmt: { Fmt.signed($0) + "%" }, pts: true, thr: 1, minN: 20, noun: "shots") { c in let a = ShotAdvanced(c.shots); return (a.shots > 0 ? a.actualSV - a.expectedSV : nil, a.shots) },
            Def(group: "Overall", label: "GSAx per 60", fmt: { Fmt.signed($0, digits: 2) }, pts: false, thr: 0.3, minN: 20, noun: "shots") { c in let a = ShotAdvanced(c.shots); return (a.shots > 0 && c.minutes > 0 ? a.gsax / c.minutes * 60 : nil, a.shots) },
            Def(group: "Overall", label: "Quality start %", fmt: Self.pctF, pts: true, thr: 10, minN: 3, noun: "games") { c in let svs = c.games.compactMap(\.svPct); return (svs.isEmpty ? nil : Double(svs.filter { $0 >= 91.5 }.count) / Double(svs.count) * 100, svs.count) },
            Def(group: "Workload", label: "Goals per 60", fmt: { String(format: "%.2f", $0) }, pts: false, thr: 0.3, minN: 1, noun: "games", lowerIsBetter: true, inlineOnly: true) { c in (c.minutes > 0 ? Double(c.goals) / c.minutes * 60 : nil, c.games.count) },
            Def(group: "Workload", label: "Shots per 60", fmt: { String(format: "%.1f", $0) }, pts: false, thr: 2, minN: 1, noun: "games", inlineOnly: true) { c in (c.minutes > 0 ? Double(c.shotsAgainst) / c.minutes * 60 : nil, c.games.count) },
            Def(group: "Workload", label: "Shots per game", fmt: { String(format: "%.1f", $0) }, pts: false, thr: 2, minN: 1, noun: "games", inlineOnly: true) { c in (c.games.isEmpty ? nil : Double(c.shotsAgainst) / Double(c.games.count), c.games.count) },
            shotSV("Shot danger", "High-danger SV%", { $0.isHighDangerByLocation }, 4, 5),
            shotSV("Shot danger", "A+ shots SV%", grade("A+"), 8, 4), shotSV("Shot danger", "A shots SV%", grade("A"), 6, 5),
            shotSV("Shot danger", "B shots SV%", grade("B"), 4, 6), shotSV("Shot danger", "C shots SV%", grade("C"), 2, 10),
            shotSV("Situations", "Rush SV%", { $0.rush }), shotSV("Situations", "Rebound-shot SV%", { $0.isReboundShot }),
            shotSV("Situations", "Screened SV%", { $0.screened }), shotSV("Situations", "Breakaway SV%", { $0.breakaway }, 10, 3),
            shotSV("Situations", "Royal road SV%", { $0.crossIce }), shotSV("Situations", "Deflection SV%", { $0.deflection }),
            shotSV("Release", "One-timer SV%", { $0.isOneTimer }), shotSV("Release", "Quick-release SV%", { $0.releaseCategory == "quick" }),
            shotSV("Release", "Extended-possession SV%", { $0.releaseCategory == "extended" }),
            shotSV("Shot type", "Wrist SV%", type("wrist")), shotSV("Shot type", "Slap SV%", type("slap")), shotSV("Shot type", "Snap SV%", type("snap")),
            shotSV("Shot type", "Flick SV%", type("flick")), shotSV("Shot type", "Backhand SV%", type("backhand")), shotSV("Shot type", "Deke SV%", type("deke")),
            shotSV("Shot type", "Wraparound SV%", type("wraparound")),
            shotSV("Strength", "Even strength SV%", strength(.even), 3, 10), shotSV("Strength", "Power play (against) SV%", strength(.advantage), 5, 5),
            shotSV("Strength", "Penalty kill SV%", strength(.outnumbered), 5, 5),
            Def(group: "Rebound control", label: "Good rebound %", fmt: Self.pctF, pts: true, thr: 5, minN: 8, noun: "rebounds") { c in
                let g = c.rebound.reduce(0) { $0 + $1.good }, b = c.rebound.reduce(0) { $0 + $1.bad }
                return (g + b > 0 ? Double(g) / Double(g + b) * 100 : nil, g + b)
            },
            rz("Glove rebound control", \.gloveCaught, \.gloveRebound), rz("Blocker rebound control", \.blockerGood, \.blockerBad),
            rz("Midsection rebound control", \.midsectionGood, \.midsectionBad), rz("Pad / stick rebound control", \.padStickGood, \.padStickBad),
            puck("Rim stop %", "rims") { c in (sum(c, "rims_stopped"), sum(c, "rims_faced")) },
            puck("Forehand rim stop %", "rims") { c in (sum(c, "rims_stopped_forehand_ice") + sum(c, "rims_stopped_forehand_high"), sum(c, "rims_faced_forehand_ice") + sum(c, "rims_faced_forehand_high")) },
            puck("Backhand rim stop %", "rims") { c in (sum(c, "rims_stopped_backhand_ice") + sum(c, "rims_stopped_backhand_high"), sum(c, "rims_faced_backhand_ice") + sum(c, "rims_faced_backhand_high")) },
            puck("Pass completion %", "passes") { c in (sum(c, "passes_completed"), sum(c, "pass_attempts")) },
            puck("Forehand pass %", "passes") { c in forehandPasses(c) },
            puck("Backhand pass %", "passes") { c in (sum(c, "passes_completed_backhand"), sum(c, "pass_attempts_backhand")) },
            puck("Stretch pass %", "passes", 15, 4) { c in (sum(c, "passes_completed_stretch"), sum(c, "pass_attempts_stretch")) },
        ]
    }

    private func classify(_ d: Double, _ thr: Double, _ lower: Bool) -> GameKPI.Tone {
        let e = lower ? -d : d
        return e > thr ? .up : (e < -thr ? .down : .flat)
    }

    private func windowSize(_ total: Int) -> Int { total >= 10 ? 5 : max(2, total / 2) }

    // MARK: Recent form

    @ViewBuilder private func recentForm(_ sorted: [GameMetrics]) -> some View {
        let total = sorted.count
        VStack(alignment: .leading, spacing: 12) {
            if total < 4 {
                HStack { FGCardLabel(text: "Recent form"); Spacer(); badge("NOT ENOUGH DATA", nil) }
                Text("Log at least 4 games this season to see a recent-form trend (currently \(total) logged).").font(.sora(13)).foregroundStyle(.white.opacity(0.7))
            } else {
                let w = windowSize(total)
                let recentG = Array(sorted.suffix(w))
                let priorG = total >= w * 2 ? Array(sorted.suffix(w * 2).prefix(w)) : Array(sorted.prefix(total - w))
                let r = ctx(recentG), p = ctx(priorG)
                let signals = formSignals(r, p)
                let up = signals.filter { $0.tone == .up }.count, down = signals.filter { $0.tone == .down }.count
                let verdict = up > down && up > 0 ? "IMPROVING" : (down > up && down > 0 ? "DECLINING" : "STEADY")
                HStack { FGCardLabel(text: "Recent form"); Spacer(); badge(verdict, verdict == "IMPROVING" ? true : verdict == "DECLINING" ? false : nil) }
                let movers = signals.filter { $0.tone != .flat }
                Text(movers.isEmpty ? "Performance has stayed roughly flat over your last \(recentG.count) games compared to the \(priorG.count) before that — no clear trend yet."
                     : "Comparing your last \(recentG.count) games to the \(priorG.count) before that: " + movers.map { "\($0.label) \($0.tone == .up ? "improved" : "dropped") (\($0.fmt($0.prior)) → \($0.fmt($0.recent)))" }.joined(separator: "; ") + ".")
                    .font(.sora(13)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(signals, id: \.label) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            StatName(text: s.label, font: .sora(11), color: .white.opacity(0.6))
                            Text("\(s.tone == .up ? "▲ IMPROVING" : s.tone == .down ? "▼ DECLINING" : "– STEADY")").font(.sora(10, .bold))
                                .foregroundStyle(s.tone == .up ? NX.success : s.tone == .down ? NX.error : .white.opacity(0.6))
                            Text(s.fmt(s.recent)).font(.sora(20, .light)).foregroundStyle(.white).monospacedDigit()
                            Text("was \(s.fmt(s.prior)) in the previous \(priorG.count) games").font(.sora(10)).foregroundStyle(.white.opacity(0.5))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.05)))
                    }
                }
                formChart(sorted, recent: Set(recentG.map(\.game.id.value)), prior: Set(priorG.map(\.game.id.value)))
                Text("Bright bars = the last \(recentG.count) games used above. Muted bars = the \(priorG.count) games compared against.").font(.nxCaption).foregroundStyle(NX.textMuted)
            }
        }
        .fgCard(padding: 16)
    }

    struct Signal { let label: String; let fmt: (Double) -> String; let recent: Double; let prior: Double; let tone: GameKPI.Tone }
    private func formSignals(_ r: Ctx, _ p: Ctx) -> [Signal] {
        let ra = ShotAdvanced(r.shots), pa = ShotAdvanced(p.shots)
        let rhd = SubsetStats(r.shots.filter(\.isHighDangerByLocation)), phd = SubsetStats(p.shots.filter(\.isHighDangerByLocation))
        let rg = r.rebound.reduce(0) { $0 + $1.good }, rb = r.rebound.reduce(0) { $0 + $1.bad }
        let pg = p.rebound.reduce(0) { $0 + $1.good }, pb = p.rebound.reduce(0) { $0 + $1.bad }
        let shotOK = r.shots.count >= 10 && p.shots.count >= 10
        var out: [Signal] = []
        func add(_ label: String, _ f: @escaping (Double) -> String, _ thr: Double, _ lower: Bool, _ rv: Double?, _ pv: Double?, _ ok: Bool = true) {
            guard ok, let rv, let pv else { return }
            out.append(Signal(label: label, fmt: f, recent: rv, prior: pv, tone: classify(rv - pv, thr, lower)))
        }
        add("Save %", Self.pctF, 1, false, r.shotsAgainst > 0 ? Double(r.saves) / Double(r.shotsAgainst) * 100 : nil, p.shotsAgainst > 0 ? Double(p.saves) / Double(p.shotsAgainst) * 100 : nil)
        add("GAA", { String(format: "%.2f", $0) }, 0.15, true, r.minutes > 0 ? Double(r.goals) / r.minutes * 60 : nil, p.minutes > 0 ? Double(p.goals) / p.minutes * 60 : nil)
        add("SV% Above Expected", { Fmt.signed($0) + "%" }, 1, false, ra.shots > 0 ? ra.actualSV - ra.expectedSV : nil, pa.shots > 0 ? pa.actualSV - pa.expectedSV : nil, shotOK)
        add("GSAx / 60", { Fmt.signed($0, digits: 2) }, 0.3, false, ra.shots > 0 && r.minutes > 0 ? ra.gsax / r.minutes * 60 : nil, pa.shots > 0 && p.minutes > 0 ? pa.gsax / p.minutes * 60 : nil, shotOK)
        add("High-Danger SV%", Self.pctF, 2, false, rhd.sv, phd.sv, rhd.shots >= 5 && phd.shots >= 5)
        add("Good Rebound %", Self.pctF, 5, false, rg + rb > 0 ? Double(rg) / Double(rg + rb) * 100 : nil, pg + pb > 0 ? Double(pg) / Double(pg + pb) * 100 : nil, rg + rb >= 5 && pg + pb >= 5)
        return out
    }

    private func formChart(_ sorted: [GameMetrics], recent: Set<String>, prior: Set<String>) -> some View {
        let window = Array(sorted.suffix(10))
        let lo = max(0, ((window.compactMap(\.svPct).min() ?? 85) - 5).rounded(.down))
        return Chart(Array(window.enumerated()), id: \.offset) { i, g in
            BarMark(x: .value("Game", "\(i + 1). \(g.game.opponentName.prefix(8))"), yStart: .value("Base", lo), yEnd: .value("SV%", max(lo, g.svPct ?? lo)))
                .foregroundStyle(recent.contains(g.game.id.value) ? NX.success : prior.contains(g.game.id.value) ? Color.white.opacity(0.35) : Color.white.opacity(0.12))
                .cornerRadius(4)
        }
        .chartYScale(domain: lo...100)
        .chartXAxis { AxisMarks { _ in AxisValueLabel().foregroundStyle(NX.textMuted).font(.sora(9)) } }
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in AxisGridLine().foregroundStyle(Color.white.opacity(0.07)); AxisValueLabel().foregroundStyle(NX.textMuted).font(.nxCaption) } }
        .frame(height: 160)
    }

    private func badge(_ t: String, _ good: Bool?) -> some View {
        let c = good == nil ? Color.white.opacity(0.7) : (good! ? NX.success : NX.error)
        return Text(t).font(.sora(10, .bold)).tracking(0.8).foregroundStyle(c)
            .padding(.horizontal, 8).padding(.vertical, 4).background(Capsule().fill(c.opacity(0.14)))
    }

    // MARK: Trend vs season baseline

    @ViewBuilder private func baseline(_ sorted: [GameMetrics]) -> some View {
        let total = sorted.count
        VStack(alignment: .leading, spacing: 10) {
            FGCardLabel(text: "Trend vs season baseline")
            if total < 4 {
                Text("Log at least 4 games this season to compare recent games with your season baseline (currently \(total) logged).")
                    .font(.sora(13)).foregroundStyle(.white.opacity(0.7))
            } else {
                let w = windowSize(total)
                let rc = ctx(Array(sorted.suffix(w))), sc = ctx(sorted)
                let rows = defs.filter { !$0.inlineOnly }.compactMap { d -> (Def, (Double?, Int), (Double?, Int))? in
                    let s = d.calc(sc); guard s.0 != nil, s.1 > 0 else { return nil }
                    return (d, s, d.calc(rc))
                }
                let improving = rows.filter { r in r.2.0 != nil && r.2.1 >= r.0.minN && classify(r.2.0! - r.1.0!, r.0.thr, r.0.lowerIsBetter) == .up }.map(\.0.label)
                let declining = rows.filter { r in r.2.0 != nil && r.2.1 >= r.0.minN && classify(r.2.0! - r.1.0!, r.0.thr, r.0.lowerIsBetter) == .down }.map(\.0.label)
                Text(improving.isEmpty && declining.isEmpty ? "Over your last \(w) games, nothing has moved meaningfully away from your season baseline yet."
                     : "Over your last \(w) games vs your full season. " + (improving.isEmpty ? "" : "Improving: \(improving.joined(separator: ", ")). ") + (declining.isEmpty ? "" : "Needs attention: \(declining.joined(separator: ", "))."))
                    .font(.sora(13)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(Dictionary(grouping: rows, by: \.0.group).sorted { a, b in (rows.firstIndex { $0.0.group == a.key } ?? 0) < (rows.firstIndex { $0.0.group == b.key } ?? 0) }), id: \.key) { group, items in
                    Text(group).font(.sora(12, .bold)).foregroundStyle(.white).padding(.top, 6)
                    ForEach(items, id: \.0.label) { d, s, r in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                StatName(text: d.label, font: .sora(12), color: .white.opacity(0.8))
                                Text("Season \(d.fmt(s.0!)) (\(s.1) \(d.noun))").font(.sora(10)).foregroundStyle(.white.opacity(0.45))
                            }
                            Spacer()
                            if let rv = r.0, r.1 >= d.minN {
                                let delta = rv - s.0!, tone = classify(delta, d.thr, d.lowerIsBetter)
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("\(d.fmt(rv))").font(.sora(13, .semibold)).foregroundStyle(.white).monospacedDigit()
                                    Text("\(tone == .up ? "▲" : tone == .down ? "▼" : "–") \(delta >= 0 ? "+" : "−")\(String(format: d.pts ? "%.1f" : "%.2f", abs(delta)))\(d.pts ? " pts" : "")\(r.1 < d.minN * 2 && tone != .flat ? " (small sample)" : "")")
                                        .font(.sora(10, .semibold)).foregroundStyle(tone == .up ? NX.success : tone == .down ? NX.error : .white.opacity(0.5))
                                }
                            } else {
                                Text(r.1 > 0 ? "\(r.0.map(d.fmt) ?? "—") · too few" : "No recent data").font(.sora(11)).foregroundStyle(.white.opacity(0.45))
                            }
                        }
                    }
                }
                Text("Baseline is your whole season. A stat is only judged once the recent games have enough of that shot or play; small samples swing a lot.")
                    .font(.nxCaption).foregroundStyle(NX.textMuted)
            }
        }
        .fgCard(padding: 16)
    }

    // MARK: Vs peers (Supabase rpc peer_benchmarks, anonymous averages)

    struct PeerData { let cohort: String; let goalies: Int; let metrics: [String: (you: Double?, youN: Int, peer: Double?)] }
    private static let peerMetrics: [(String, String, String)] = [
        ("Overall", "sv_pct", "Save %"), ("Overall", "gaa", "GAA"), ("Overall", "sv_above_expected", "SV% above expected"),
        ("Overall", "gsax_per60", "GSAx per 60"), ("Shot danger", "hd_sv", "High-danger SV%"), ("Situations", "rush_sv", "Rush SV%"),
        ("Situations", "rebound_sv", "Rebound-shot SV%"), ("Situations", "screened_sv", "Screened SV%"), ("Situations", "breakaway_sv", "Breakaway SV%"),
        ("Situations", "cross_ice_sv", "Royal road SV%"), ("Situations", "deflection_sv", "Deflection SV%"), ("Release", "quick_sv", "Quick-release SV%"),
        ("Release", "extended_sv", "Extended-possession SV%"), ("Rebound control", "good_rebound", "Good rebound %"),
        ("Puck playing", "rim_stop", "Rim stop %"), ("Puck playing", "pass_pct", "Pass completion %"),
    ]

    private var peerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            FGCardLabel(text: "Vs. your peers")
            if let peers {
                let rows = Self.peerMetrics.compactMap { (_, id, label) -> (Def, (you: Double?, youN: Int, peer: Double?))? in
                    guard let m = peers.metrics[id], let d = defs.first(where: { $0.label == label }), m.you != nil || m.peer != nil else { return nil }
                    return (d, m)
                }
                let better = rows.filter { r in r.1.you != nil && r.1.peer != nil && classify(r.1.you! - r.1.peer!, r.0.thr, r.0.lowerIsBetter) == .up }.map(\.0.label)
                let worse = rows.filter { r in r.1.you != nil && r.1.peer != nil && classify(r.1.you! - r.1.peer!, r.0.thr, r.0.lowerIsBetter) == .down }.map(\.0.label)
                Text("Compared with \(peers.cohort) (\(peers.goalies) goalies) this season. " + ((better.isEmpty ? "" : "Above peers: \(better.joined(separator: ", ")). ") + (worse.isEmpty ? "" : "Below peers: \(worse.joined(separator: ", ")).")).ifEmpty("Nothing stands out from the peer average yet."))
                    .font(.sora(13)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                MiniTable(headers: ["Stat", "You", "Peers"], rows: rows.map { d, m in [d.label, m.you.map(d.fmt) ?? "—", m.peer.map(d.fmt) ?? "—"] })
                Text("Averages are anonymous and only shown for stats at least 5 goalies have enough data on. Each goalie counts once, however many shots they've faced.")
                    .font(.nxCaption).foregroundStyle(NX.textMuted)
            } else {
                Text(peerMessage ?? "Loading…").font(.sora(13)).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .fgCard(padding: 16)
    }

    private func loadPeers() async {
        peers = nil; peerMessage = nil
        guard let user = store.goalieId, !user.isEmpty, user != "sample" else { peerMessage = "Peer comparison isn't available right now."; return }
        var season = store.currentSeason ?? ""
        if season == GoalieStore.allSeasons { season = store.seasons.first ?? "" }
        struct Args: Encodable { let p_season: String; let p_user: String }
        do {
            let data = try await SupabaseClient.shared.rpc("peer_benchmarks", Args(p_season: season, p_user: user))
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AppError(message: "") }
            if (obj["unlocked"] as? Bool) != true {
                peerMessage = "Peer comparison unlocks once \(obj["needed"] as? Int ?? 5) goalies have logged games this season (\(obj["goalies"] as? Int ?? 0) so far). It only ever shows anonymous averages."
                return
            }
            var m: [String: (you: Double?, youN: Int, peer: Double?)] = [:]
            for (k, v) in (obj["metrics"] as? [String: Any]) ?? [:] {
                guard let d = v as? [String: Any] else { continue }
                m[k] = ((d["you"] as? NSNumber)?.doubleValue, (d["you_n"] as? NSNumber)?.intValue ?? 0, (d["peer"] as? NSNumber)?.doubleValue)
            }
            peers = PeerData(cohort: obj["cohort"] as? String ?? "your level", goalies: obj["goalies"] as? Int ?? 0, metrics: m)
        } catch {
            peerMessage = "Peer comparison isn't available right now."
        }
    }

    // MARK: Stopping + incremental game factors (website renderIncremental)

    private var stopping: some View {
        let shots = store.seasonShots
        let a = ShotAdvanced(shots)
        let hd = SubsetStats(shots.filter(\.isHighDangerByLocation))
        let g = store.seasonRebounds.reduce(0) { $0 + $1.good }, b = store.seasonRebounds.reduce(0) { $0 + $1.bad }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Stopping").font(.fgSection).foregroundStyle(.white).padding(.top, 6)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                stat("SV% above expected", a.shots > 0 ? Fmt.signed(a.actualSV - a.expectedSV) + "%" : "—")
                stat("GSAx", a.shots > 0 ? String(format: "%.2f", a.gsax) : "—")
                stat("High-danger SV%", hd.sv.map { String(format: "%.1f%%", $0) } ?? "—")
                stat("Good rebound %", g + b > 0 ? String(format: "%.1f%%", Double(g) / Double(g + b) * 100) : "—")
            }
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            FGCardLabel(text: label)
            Text(value).font(.sora(26, .light)).foregroundStyle(.white).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .fgCard(padding: 16, radius: 22)
    }

    @ViewBuilder private func factors(_ sorted: [GameMetrics]) -> some View {
        let shots = store.seasonShots
        let s = SummaryMetrics(games: sorted)
        let rush = SubsetStats(shots.filter(\.rush)), screen = SubsetStats(shots.filter(\.screened))
        let one = SubsetStats(shots.filter(\.isOneTimer)), reb = SubsetStats(shots.filter(\.isReboundShot))
        let ext = SubsetStats(shots.filter { $0.releaseCategory == "extended" }), quick = SubsetStats(shots.filter { $0.releaseCategory == "quick" })
        let svs = sorted.compactMap(\.svPct)
        let qs = svs.filter { $0 >= 91.5 }.count, rbs = svs.filter { $0 < 85 }.count
        let best = svs.max(), worst = svs.min()
        VStack(alignment: .leading, spacing: 10) {
            Text("Incremental game factors").font(.fgSection).foregroundStyle(.white).padding(.top, 6)
            factor("Rush defence", [("Rush SV%", pct(rush.sv)), ("Rush goals", "\(rush.goals)"), ("Rush shots", "\(rush.shots)")])
            factor("Net-front", [("Screened SV%", pct(screen.sv)), ("One-timer SV%", pct(one.sv)), ("Rebound-shot SV%", pct(reb.sv))])
            factor("Workload", [("Shots per 60", Fmt.num(s.shotsPer60, digits: 1)), ("Goals per 60", Fmt.num(s.gaa, digits: 2)), ("Shots per game", Fmt.num(s.shotsPerGame, digits: 1))])
            factor("Release context", [("Extended-possession SV%", pct(ext.sv)), ("Quick-release SV%", pct(quick.sv)), ("Shots with a release tag", "\(ext.shots + quick.shots) of \(shots.count)")])
            factor("Quality starts", [("Quality start %", svs.isEmpty ? "—" : pct(Double(qs) / Double(svs.count) * 100)), ("Quality starts", svs.isEmpty ? "—" : "\(qs) of \(svs.count)"), ("Really bad starts (<85%)", svs.isEmpty ? "—" : "\(rbs)")])
            factor("Consistency", [("Best game SV%", pct(best)), ("Worst game SV%", pct(worst)), ("Swing", best.flatMap { b in worst.map { String(format: "%.1f pts", b - $0) } } ?? "—")])
            Text("A quality start is a game at .915 or better.").font(.nxCaption).foregroundStyle(NX.textMuted)
        }
    }

    private func pct(_ v: Double?) -> String { v.map { String(format: "%.1f%%", $0) } ?? "—" }

    private func factor(_ title: String, _ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.sora(14, .semibold)).foregroundStyle(.white)
            ForEach(rows, id: \.0) { r in
                HStack { Text(r.0).font(.sora(12)).foregroundStyle(.white.opacity(0.6)); Spacer(); Text(r.1).font(.sora(14, .semibold)).foregroundStyle(.white).monospacedDigit() }
            }
        }
        .fgCard(padding: 16, radius: 20)
    }

    // MARK: Season-long view

    @ViewBuilder private func seasonLong(_ sorted: [GameMetrics]) -> some View {
        let per = sorted.map { g -> Double? in let a = ShotAdvanced(store.shotsByGame[g.game.id.value] ?? []); return a.shots > 0 ? a.actualSV - a.expectedSV : nil }
        let rolling = per.indices.map { i -> Double? in let w = per[max(0, i - 2)...i].compactMap { $0 }; return w.isEmpty ? nil : w.reduce(0, +) / Double(w.count) }
        var run = 0.0
        let cum = sorted.map { g -> Double in let a = ShotAdvanced(store.shotsByGame[g.game.id.value] ?? []); run += a.xGA - Double(a.goals); return run }
        let labels = sorted.enumerated().map { "\($0.offset + 1)" }
        VStack(alignment: .leading, spacing: 10) {
            Text("Season-long view").font(.fgSection).foregroundStyle(.white).padding(.top, 6)
            VStack(alignment: .leading, spacing: 8) {
                FGCardLabel(text: "SV% above expected — every game")
                Text("Bars are single games; the line is a 3-game rolling average.").font(.nxCaption).foregroundStyle(NX.textMuted)
                Chart {
                    ForEach(Array(per.enumerated()), id: \.offset) { i, v in
                        if let v { BarMark(x: .value("Game", labels[i]), y: .value("Δ", v)).foregroundStyle((v >= 0 ? NX.success : NX.error).opacity(0.7)).cornerRadius(3) }
                    }
                    ForEach(Array(rolling.enumerated()), id: \.offset) { i, v in
                        if let v { LineMark(x: .value("Game", labels[i]), y: .value("Δ", v), series: .value("S", "Trend")).foregroundStyle(.white).lineStyle(StrokeStyle(lineWidth: 2)) }
                    }
                    RuleMark(y: .value("Zero", 0)).foregroundStyle(Color.white.opacity(0.25)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
                .chartXAxis { AxisMarks { _ in AxisValueLabel().foregroundStyle(NX.textMuted).font(.sora(9)) } }
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in AxisGridLine().foregroundStyle(Color.white.opacity(0.07)); AxisValueLabel().foregroundStyle(NX.textMuted).font(.nxCaption) } }
                .frame(height: 170)
            }
            .fgCard(padding: 16)
            VStack(alignment: .leading, spacing: 8) {
                FGCardLabel(text: "Cumulative GSAx")
                Chart(Array(cum.enumerated()), id: \.offset) { i, v in
                    LineMark(x: .value("Game", labels[i]), y: .value("GSAx", v)).foregroundStyle(NX.ice).interpolationMethod(.monotone)
                    PointMark(x: .value("Game", labels[i]), y: .value("GSAx", v)).foregroundStyle(NX.ice).symbolSize(20)
                }
                .chartXAxis { AxisMarks { _ in AxisValueLabel().foregroundStyle(NX.textMuted).font(.sora(9)) } }
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in AxisGridLine().foregroundStyle(Color.white.opacity(0.07)); AxisValueLabel().foregroundStyle(NX.textMuted).font(.nxCaption) } }
                .frame(height: 160)
            }
            .fgCard(padding: 16)
        }
    }

    private var focus: some View {
        let shots = store.seasonShots
        let c: [(String, SubsetStats)] = [
            ("high-danger stopping", SubsetStats(shots.filter(\.isHighDangerByLocation))), ("rush defence", SubsetStats(shots.filter(\.rush))),
            ("screened-shot stopping", SubsetStats(shots.filter(\.screened))), ("one-timer stopping", SubsetStats(shots.filter(\.isOneTimer))),
            ("rebound-shot stopping", SubsetStats(shots.filter(\.isReboundShot))),
        ]
        let p = c.filter { $0.1.sv != nil && $0.1.shots >= 3 }.min { $0.1.sv! < $1.1.sv! }
        return VStack(alignment: .leading, spacing: 8) {
            FGCardLabel(text: "Current development focus")
            Text(p.map { "Current metric to investigate: \($0.0) is currently your lowest-performing tracked situation at \(String(format: "%.1f", $0.1.sv!))% SV. Before changing technique, use video to find the actual cause of the goals. As your sample grows, this becomes a much more reliable development tool." }
                 ?? "Continue collecting shot-level data. This becomes substantially more useful as the sample size grows.")
                .font(.sora(14)).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
        }
        .fgCard(padding: 16)
    }
}

private extension String {
    func ifEmpty(_ s: String) -> String { trimmingCharacters(in: .whitespaces).isEmpty ? s : self }
}
