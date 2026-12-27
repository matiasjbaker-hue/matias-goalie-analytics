import SwiftUI
import Charts
import UniformTypeIdentifiers

/// Individual game page. Top follows Figma "06.05 Individual game summary" (title, gauge, verdict,
/// four stat cards); everything below is the website's game page with the same numbers: KPIs with
/// "vs last game" and "vs prior average", film with the shot log and clips, every breakdown, shot
/// maps by period, and Development over time.
/// The PDF bytes, for "Save to Files".
struct PDFFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct GameDetailView: View {
    let metrics: GameMetrics
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: GoalieStore
    @State private var selectedId: String?
    @State private var trendWindow = 5
    @State private var pdfURL: URL?
    @State private var savingPDF = false
    @State private var pdfSaved: String?

    private var list: [GameMetrics] { store.chronologicalSeasonGames.contains(metrics) ? store.chronologicalSeasonGames : store.games.reversed() }
    private var current: GameMetrics { list.first { $0.game.id.value == (selectedId ?? metrics.game.id.value) } ?? metrics }
    private var idx: Int { list.firstIndex(of: current) ?? 0 }

    var body: some View {
        let m = current
        let reports = list.map { store.report(for: $0) }
        let r = reports.indices.contains(idx) ? reports[idx] : store.report(for: m)
        let prev = idx > 0 ? reports[idx - 1] : nil
        let prior = PriorAggregate(Array(reports.prefix(idx)))
        VStack(spacing: 0) {
            AppBar(title: "Game summary", onBack: { dismiss() }) {
                if let pdfURL {
                    ShareLink(item: pdfURL) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 40, height: 40).background(Circle().fill(Color.white.opacity(0.08)))
                    }
                    .accessibilityLabel("Share PDF report")
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    selector
                    header(m, r)
                    statCards(m, r, prev: prev, prior: prior, priorCount: idx).padding(.top, 24)
                    kpis(r, prev: prev, prior: prior, priorCount: idx).padding(.top, 34)
                    if let note = store.note(for: m.game) {
                        InsightCard(label: "Analyst feedback", sub: note.createdAt.map { Fmt.shortDate.string(from: $0) } ?? "", text: note.text).padding(.top, 34)
                    }
                    GameFilmPanel(metrics: m, shots: r.shots).id(m.game.id.value).padding(.top, 34)
                    breakdowns(r).padding(.top, 34)
                    periodMaps(r).padding(.top, 34)
                    trend(reports).padding(.top, 34)
                    pdfButtons.padding(.top, 34)
                }
                .padding(.horizontal, NX.margin).padding(.bottom, 40)
            }
        }
        .nxScreen()
        .onAppear { makePDF(m) }
        .onChange(of: selectedId) { _, _ in makePDF(current) }
        .fileExporter(isPresented: $savingPDF, document: pdfURL.flatMap { try? Data(contentsOf: $0) }.map(PDFFile.init),
                      contentType: .pdf, defaultFilename: pdfURL?.deletingPathExtension().lastPathComponent ?? "NETRIX-game-report") { result in
            switch result {
            case .success: pdfSaved = "Saved to Files."; Haptics.success()
            case .failure(let e): pdfSaved = "Couldn't save: \(e.localizedDescription)"
            }
        }
    }

    private func makePDF(_ m: GameMetrics) {
        pdfURL = ReportExporter.pdf(report: store.report(for: m), profile: store.profile, note: store.note(for: m.game))
    }

    /// The website's "Download PDF Report": save it to Files, or send it (Mail, Messages, AirDrop, print).
    private var pdfButtons: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PDF report").font(.fgSection).foregroundStyle(.white)
            Text("The full game report: summary, periods, shot quality, situations, shot types, locations, rebounds and puck playing.")
                .font(.sora(13)).foregroundStyle(.white.opacity(0.65))
            HStack(spacing: 10) {
                Button { if pdfURL == nil { makePDF(current) }; savingPDF = pdfURL != nil } label: {
                    Label("Save to Files", systemImage: "arrow.down.doc").frame(maxWidth: .infinity)
                }
                .buttonStyle(.nxPrimary)
                if let pdfURL {
                    ShareLink(item: pdfURL) { Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                        .buttonStyle(.nxSecondary)
                }
            }
            if let pdfSaved { Text(pdfSaved).font(.nxCaption).foregroundStyle(NX.textMuted) }
        }
    }

    // MARK: Previous / next (website go-selector)

    private var selector: some View {
        HStack {
            stepButton("chevron.left", "Previous", enabled: idx > 0) { step(-1) }
            Spacer()
            Text("Game \(idx + 1) of \(list.count) · \(store.seasonTitle)").font(.sora(12)).foregroundStyle(.white.opacity(0.55))
            Spacer()
            stepButton("chevron.right", "Next", enabled: idx < list.count - 1) { step(1) }
        }
        .padding(.top, 4)
    }

    private func stepButton(_ icon: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 36, height: 36).background(Circle().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.3)
        .accessibilityLabel("\(label) game")
    }

    private func step(_ d: Int) {
        let i = idx + d
        guard list.indices.contains(i) else { return }
        Haptics.select()
        withAnimation(.easeInOut(duration: 0.2)) { selectedId = list[i].game.id.value }
    }

    // MARK: Header (Figma 06.05)

    private func header(_ m: GameMetrics, _ r: GameReport) -> some View {
        VStack(spacing: 6) {
            Text("vs \(m.game.opponentName)").font(.sora(28, .semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(meta(m)).font(.sora(13)).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center)
            ZStack {
                Circle().fill(RadialGradient(colors: [FG.glow.opacity(0.45), FG.glow.opacity(0)], center: .center, startRadius: 0, endRadius: 100))
                    .frame(width: 200, height: 200)
                FGGauge(fraction: svRingFraction(m.svPct)).frame(width: 260, height: 260)
                VStack(spacing: 2) {
                    Text(Fmt.pct(m.svPct)).font(.sora(68, .light)).tracking(68 * -0.04).foregroundStyle(.white).monospacedDigit()
                    Text("Save %").font(.sora(12)).foregroundStyle(.white.opacity(0.55))
                }
            }
            .frame(height: 260)
            .padding(.top, 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Save percentage \(Fmt.pct(m.svPct))")
            Text(verdict(r)).font(.sora(18, .semibold)).foregroundStyle(.white).padding(.top, -4)
            FGStatusChip(status: .completed)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 10)
    }

    private func meta(_ m: GameMetrics) -> String {
        var parts: [String] = []
        if let res = m.game.result, !res.isEmpty { parts.append(res.uppercased()) }
        if let t = m.game.teamGoals, let o = m.game.opponentGoals { parts.append("\(t)–\(o)") }
        if let d = m.game.date { parts.append(Fmt.shortDate.string(from: d)) }
        if let h = m.game.homeAway, !h.isEmpty { parts.append(h.capitalized) }
        if let mins = m.minutes { parts.append("\(Int(mins.rounded())) min") }
        return parts.joined(separator: " · ")
    }

    /// Plain verdict from goals saved above expected (the website's headline advanced number).
    private func verdict(_ r: GameReport) -> String {
        guard let g = r.adv?.gsax else { return "Game analysed" }
        if g >= 0.5 { return "Saved more than expected" }
        if g <= -0.5 { return "Below expected" }
        return "In line with expected"
    }

    // MARK: Four stat cards (Figma) — website hero numbers

    private func statCards(_ m: GameMetrics, _ r: GameReport, prev: GameReport?, prior: PriorAggregate?, priorCount: Int) -> some View {
        let upTo = Array(list.prefix(idx + 1))
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            card("Save %", Fmt.pct(m.svPct), "%", "\(m.saves) saves on \(m.shotsAgainst)",
                 delta(GameKPI.kpi("svPct"), m.svPct, prior?.values["svPct"])) { FGGlowLine(values: upTo.compactMap(\.svPct)) }
            card("Goals against", "\(m.goals)", nil, m.goals == 0 ? "Shutout" : "\(r.shots.filter(\.isGoal).count) tagged",
                 nil) { FGBarStrip(values: upTo.map { Double($0.goals) }) }
            card("GAA", Fmt.num(m.gaa, digits: 2), nil, m.minutes.map { "\(Int($0.rounded())) min played" } ?? "60 min",
                 delta(GameKPI.kpi("gaa"), m.gaa, prior?.values["gaa"])) { FGGlowLine(values: upTo.compactMap(\.gaa)) }
            card("Shots faced", "\(m.shotsAgainst)", "shots", prior?.values["shotsAgainst"].map { "Prior avg \(Int($0.rounded()))" } ?? "First game",
                 nil) { FGBarStrip(values: upTo.map { Double($0.shotsAgainst) }) }
        }
    }

    private func delta(_ k: GameKPI, _ v: Double?, _ base: Double?) -> AnyView? {
        guard let v, let base else { return nil }
        let d = v - base
        let tone = k.tone(d)
        return AnyView(FGDelta(text: k.dfmt(d).replacingOccurrences(of: " pts", with: ""), good: tone == .flat ? nil : tone == .up, up: d >= 0))
    }

    private func card<G: View>(_ title: String, _ value: String, _ unit: String?, _ sub: String, _ delta: AnyView?, @ViewBuilder graph: () -> G) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            FGCardLabel(text: title)
            FGValue(value: value, unit: unit).padding(.top, 7)
            Group { if let delta { delta } else { Text(sub).font(.sora(12)).foregroundStyle(NX.success.opacity(0.9)).lineLimit(1) } }
                .frame(height: 30, alignment: .leading).padding(.top, 4)
            Spacer(minLength: 8)
            graph().frame(height: 44)
        }
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 14)
        .frame(maxWidth: .infinity, minHeight: 196, maxHeight: 196, alignment: .topLeading)
        .background(FGCardBackground())
        .accessibilityElement(children: .contain)
    }

    // MARK: KPIs (website goKpis)

    private func kpis(_ r: GameReport, prev: GameReport?, prior: PriorAggregate?, priorCount: Int) -> some View {
        let keys = r.shots.isEmpty ? ["reboundGoodPct"] : ["gsax", "hdSV", "reboundGoodPct", "svAboveExpected"]
        let rows = keys.compactMap { k -> (GameKPI, Double)? in r.value(k).map { (GameKPI.kpi(k), $0) } }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Key numbers").font(.fgSection).foregroundStyle(.white)
            ForEach(rows, id: \.0.key) { k, v in
                let sample = k.key == "hdSV" ? "\(r.hdShots) high-danger shots" : k.key == "reboundGoodPct" ? "\(r.reboundSample) saves tracked"
                    : k.key == "gsax" ? "\(r.shots.count) shots tagged" : "Actual SV% minus expected"
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 3) {
                                Text(k.label).font(.sora(14, .semibold)).foregroundStyle(.white)
                                StatInfoButton(label: k.label)
                            }
                            Text(sample).font(.sora(12)).foregroundStyle(.white.opacity(0.5))
                        }
                        Spacer()
                        Text(k.fmt(v)).font(.sora(26, .light)).monospacedDigit()
                            .foregroundStyle((k.key == "gsax" || k.key == "svAboveExpected") ? (v > k.flat ? NX.success : v < -k.flat ? NX.error : .white) : .white)
                    }
                    if prev != nil || priorCount > 0 {
                        HStack(spacing: 16) {
                            if let prev { deltaLine("vs last game", k, v, prev.value(k.key)) }
                            if priorCount > 0 { deltaLine("vs prior \(priorCount)-game avg", k, v, prior?.values[k.key]) }
                        }
                    } else {
                        Text("First game of the season").font(.nxCaption).foregroundStyle(NX.textMuted)
                    }
                }
                .fgCard(padding: 16)
            }
            if r.shots.isEmpty {
                Text("This game has no tagged shots, so GSAx, expected SV% and high-danger numbers aren't available for it.")
                    .font(.sora(13)).foregroundStyle(.white.opacity(0.6)).fgCard(padding: 16)
            }
        }
    }

    private func deltaLine(_ label: String, _ k: GameKPI, _ v: Double, _ base: Double?) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.sora(11)).foregroundStyle(.white.opacity(0.5))
            if let base {
                let d = v - base
                let tone = k.tone(d)
                Text("\(abs(d) <= k.flat ? "→" : (d > 0 ? "↑" : "↓")) \(k.dfmt(d))").font(.sora(12, .semibold))
                    .foregroundStyle(tone == .up ? NX.success : tone == .down ? NX.error : .white.opacity(0.7))
            } else {
                Text("—").font(.sora(12, .semibold)).foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    // MARK: Breakdowns (website goBreakdownA / goBreakdownB)

    @ViewBuilder private func breakdowns(_ r: GameReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Breakdown").font(.fgSection).foregroundStyle(.white)
            if !r.periodRows.isEmpty {
                TableCard(title: "By period", headers: ["Period", "Shots", "Saves", "GA", "SV%"],
                          rows: r.periodRows.map { [$0.label, "\($0.shots)", "\($0.saves ?? 0)", "\($0.goals)", svText($0.svPct)] }, svColumn: 4,
                          svValues: r.periodRows.map(\.svPct))
            }
            if !r.situationRows.isEmpty { simple("Shot situations", "Situation", r.situationRows) }
            if !r.shotTypeRows.isEmpty { simple("Shot type", "Shot type", r.shotTypeRows) }
            if !r.gradeRows.isEmpty {
                simple("Shot quality", "Grade", r.gradeRows, note: "A+ = most dangerous chances. Goals on B/C shots are the ones a goalie owns most.")
            }
            if !r.reboundZones.isEmpty {
                TableCard(title: "Rebound control", headers: ["Zone", "Held", "Reb", "GA", "Ctrl %"],
                          rows: r.reboundZones.map { [$0.label, "\($0.held)", "\($0.reb)", "\($0.goals)", $0.ctrlPct.map { String(format: "%.0f%%", $0) } ?? "—"] })
            }
            if let p = r.puck {
                VStack(alignment: .leading, spacing: 10) {
                    FGCardLabel(text: "Puck playing")
                    statRow("Rims stopped", "\(p.rimsStopped) / \(p.rimsFaced) · \(p.rimsFaced > 0 ? String(format: "%.0f%%", Double(p.rimsStopped) / Double(p.rimsFaced) * 100) : "—")")
                    if p.passAttempts > 0 {
                        statRow("Passes completed", "\(p.passesCompleted) / \(p.passAttempts) · \(String(format: "%.0f%%", Double(p.passesCompleted) / Double(p.passAttempts) * 100))")
                    }
                    if !p.rimRows.isEmpty {
                        MiniTable(headers: ["Rims", "Faced", "Stopped", "Stop %"],
                                  rows: p.rimRows.map { [$0.label, "\($0.a)", "\($0.b)", $0.pct.map { String(format: "%.1f%%", $0) } ?? "—"] })
                    }
                    if !p.passRows.isEmpty {
                        MiniTable(headers: ["Passes", "Attempts", "Completed", "Converted %"],
                                  rows: p.passRows.map { [$0.label, "\($0.a)", "\($0.b)", $0.pct.map { String(format: "%.1f%%", $0) } ?? "—"] })
                    }
                }
                .fgCard(padding: 16)
            }
        }
    }

    private func simple(_ title: String, _ first: String, _ rows: [BreakdownRow], note: String? = nil) -> some View {
        TableCard(title: title, headers: [first, "Shots", "GA", "SV%"],
                  rows: rows.map { [$0.label, "\($0.shots)", "\($0.goals)", svText($0.svPct)] }, svColumn: 3, svValues: rows.map(\.svPct), note: note)
    }

    private func statRow(_ k: String, _ v: String) -> some View {
        HStack { Text(k).font(.sora(13)).foregroundStyle(.white.opacity(0.65)); Spacer(); Text(v).font(.sora(14, .semibold)).foregroundStyle(.white).monospacedDigit() }
    }

    private func svText(_ v: Double?) -> String { v.map { String(format: "%.1f%%", $0) } ?? "—" }

    // MARK: Shot maps by period (website goPeriodDetail)

    @ViewBuilder private func periodMaps(_ r: GameReport) -> some View {
        if !r.periodDetail.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Shot maps by period").font(.fgSection).foregroundStyle(.white)
                Text("Where shots came from in each period, as seen from your net. Dashed ring = goal against.")
                    .font(.sora(13)).foregroundStyle(.white.opacity(0.6))
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(r.periodDetail) { d in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(d.label) period").font(.sora(13, .semibold)).foregroundStyle(.white)
                            ShotMapView(shots: d.list, showLabels: false).clipShape(RoundedRectangle(cornerRadius: 8))
                            Text("\(d.adv.shots) shots · \(d.adv.goals) GA · SV% \(String(format: "%.1f%%", d.adv.actualSV)) · \(d.pinned) of \(d.adv.shots) pinned")
                                .font(.sora(10)).foregroundStyle(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
                        }
                        .fgCard(padding: 12, radius: 20)
                    }
                }
                ShotMapLegend()
                TableCard(title: "Expected goals by period", headers: ["Period", "Shots", "GA", "SV%", "Exp SV%", "xGA", "GSAx"],
                          rows: r.periodDetail.map { [$0.label, "\($0.adv.shots)", "\($0.adv.goals)", svText($0.adv.actualSV), svText($0.adv.expectedSV),
                                                      String(format: "%.2f", $0.adv.xGA), Fmt.signed($0.adv.gsax, digits: 2)] }, svColumn: 3,
                          svValues: r.periodDetail.map { $0.adv.actualSV })
                TableCard(title: "Shot quality by period", headers: ["Period", "A+", "A", "B", "C", "HD SV%"],
                          rows: r.periodDetail.map { d in [d.label, "\(d.adv.grades["A+"] ?? 0)", "\(d.adv.grades["A"] ?? 0)", "\(d.adv.grades["B"] ?? 0)", "\(d.adv.grades["C"] ?? 0)",
                                                           d.hdShots > 0 ? "\(svText(d.hdSV)) (\(d.hdShots))" : "—"] })
                TableCard(title: "Strength by period", headers: ["Period", "Even", "Penalty kill", "Power play"],
                          rows: r.periodDetail.map { d in [d.label, strCell(d.even), strCell(d.outnumbered), strCell(d.advantage)] })
            }
        }
    }

    private func strCell(_ c: (shots: Int, sv: Double?)) -> String { c.shots > 0 ? "\(c.shots) · \(svText(c.sv))" : "—" }

    // MARK: Development over time (website goTrend)

    private func trend(_ reports: [GameReport]) -> some View {
        let end = idx + 1
        let start = trendWindow > 0 ? max(0, end - trendWindow) : 0
        let window = Array(reports[start..<min(end, reports.count)])
        let sel = current.game.id.value
        let labels = dateLabels(window.map(\.metrics))
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Development over time").font(.fgSection).foregroundStyle(.white)
                Spacer()
            }
            FGRangePill(options: [5, 10, 0], selection: $trendWindow, title: { $0 == 0 ? "Season" : "Last \($0)" })
            Text(window.count > 1 ? "\(window.count) games up to \(current.game.date.map { Fmt.shortDate.string(from: $0) } ?? "this game") vs \(current.game.opponentName)."
                                  : "Trends appear once there's more than one game this season.")
                .font(.sora(13)).foregroundStyle(.white.opacity(0.6))
            if let s = trendSummary(window) { Text(s).font(.sora(13)).foregroundStyle(.white.opacity(0.85)).fgCard(padding: 16) }
            if window.count > 1 {
                VStack(alignment: .leading, spacing: 10) {
                    FGCardLabel(text: "Save % vs expected")
                    Text("Above the dashed line = stopped more than the shot quality predicted.").font(.nxCaption).foregroundStyle(NX.textMuted)
                    Chart {
                        ForEach(Array(window.enumerated()), id: \.offset) { i, r in
                            if let sv = r.metrics.svPct {
                                LineMark(x: .value("Game", labels[i]), y: .value("SV%", sv), series: .value("S", "SV%")).foregroundStyle(NX.success)
                                PointMark(x: .value("Game", labels[i]), y: .value("SV%", sv)).foregroundStyle(NX.success)
                                    .symbolSize(r.metrics.game.id.value == sel ? 90 : 25)
                            }
                            if let e = r.adv?.expectedSV {
                                LineMark(x: .value("Game", labels[i]), y: .value("SV%", e), series: .value("S", "Expected"))
                                    .foregroundStyle(.white.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            }
                        }
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { _ in AxisValueLabel().foregroundStyle(NX.textMuted).font(.nxCaption) } }
                    .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(Color.white.opacity(0.07)); AxisValueLabel().foregroundStyle(NX.textMuted).font(.nxCaption) } }
                    .frame(height: 170)
                }
                .fgCard(padding: 16)
                VStack(alignment: .leading, spacing: 10) {
                    FGCardLabel(text: "Goals saved above expected")
                    Text("Per game. Positive = goals saved beyond an average goalie.").font(.nxCaption).foregroundStyle(NX.textMuted)
                    Chart {
                        ForEach(Array(window.enumerated()), id: \.offset) { i, r in
                            if let g = r.adv?.gsax {
                                BarMark(x: .value("Game", labels[i]), y: .value("GSAx", g))
                                    .foregroundStyle((g >= 0 ? NX.success : NX.error).opacity(r.metrics.game.id.value == sel ? 0.95 : 0.45))
                                    .cornerRadius(4)
                            }
                        }
                        RuleMark(y: .value("Zero", 0)).foregroundStyle(Color.white.opacity(0.2))
                    }
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { _ in AxisValueLabel().foregroundStyle(NX.textMuted).font(.nxCaption) } }
                    .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                        AxisGridLine().foregroundStyle(Color.white.opacity(0.07)); AxisValueLabel().foregroundStyle(NX.textMuted).font(.nxCaption) } }
                    .frame(height: 150)
                }
                .fgCard(padding: 16)
                gameByGame(window, sel: sel)
            }
        }
    }

    /// Short date per game ("28 Nov"), kept unique so each game is its own point.
    private func dateLabels(_ games: [GameMetrics]) -> [String] {
        var seen: [String: Int] = [:]
        return games.enumerated().map { i, g in
            let base = g.game.date.map { $0.formatted(.dateTime.day().month(.abbreviated)) } ?? "G\(i + 1)"
            let n = (seen[base] ?? 0) + 1; seen[base] = n
            return n > 1 ? "\(base) (\(n))" : base
        }
    }

    /// Website renderGameTrendSummary: last 3 games vs the earlier games in the window.
    private func trendSummary(_ w: [GameReport]) -> String? {
        guard w.count > 1 else { return nil }
        guard w.count >= 5 else { return "Log \(5 - w.count) more game\(5 - w.count == 1 ? "" : "s") in this range to get an improving / declining read." }
        let recent = Array(w.suffix(3)), earlier = Array(w.dropLast(3))
        func avg(_ l: [GameReport], _ k: String) -> Double? { let v = l.compactMap { $0.value(k) }; return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }
        var up: [String] = [], down: [String] = []
        for k in GameKPI.all where k.better != .none {
            guard let a = avg(recent, k.key), let b = avg(earlier, k.key) else { continue }
            switch k.tone(a - b) { case .up: up.append(k.label); case .down: down.append(k.label); case .flat: break }
        }
        if up.isEmpty && down.isEmpty { return nil }
        return "Last 3 games vs the \(earlier.count) before them: " + (up.isEmpty ? "no clear improvements" : "improving in \(up.joined(separator: ", "))")
            + (down.isEmpty ? "." : "; slipping in \(down.joined(separator: ", ")).")
    }

    private func gameByGame(_ w: [GameReport], sel: String) -> some View {
        let metricsShown = GameKPI.all.filter { k in w.contains { $0.value(k.key) != nil } }
        return VStack(alignment: .leading, spacing: 10) {
            FGCardLabel(text: "Game-by-game")
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
                    GridRow {
                        Text("Metric").font(.sora(11, .semibold)).foregroundStyle(.white.opacity(0.5))
                        ForEach(Array(w.enumerated()), id: \.offset) { _, r in
                            Button { withAnimation { selectedId = r.metrics.game.id.value } } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(r.metrics.game.date.map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? "—").font(.sora(11, .semibold))
                                    Text(String(r.metrics.game.opponentName.prefix(12))).font(.sora(10)).opacity(0.6)
                                }
                                .foregroundStyle(r.metrics.game.id.value == sel ? NX.ice : .white)
                            }
                            .buttonStyle(.plain)
                        }
                        if w.count > 1 { Text("Change").font(.sora(11, .semibold)).foregroundStyle(.white.opacity(0.5)) }
                    }
                    ForEach(metricsShown, id: \.key) { k in
                        GridRow {
                            HStack(spacing: 2) {
                                Text(k.label).font(.sora(12)).foregroundStyle(.white.opacity(0.7))
                                StatInfoButton(label: k.label)
                            }
                            ForEach(Array(w.enumerated()), id: \.offset) { _, r in
                                Text(r.value(k.key).map(k.fmt) ?? "—").font(.sora(12, r.metrics.game.id.value == sel ? .semibold : .regular))
                                    .foregroundStyle(r.metrics.game.id.value == sel ? .white : .white.opacity(0.75)).monospacedDigit()
                            }
                            if w.count > 1 {
                                let first = w.compactMap { $0.value(k.key) }.first, last = w.last?.value(k.key)
                                if let first, let last {
                                    let d = last - first, tone = k.tone(d)
                                    Text(k.dfmt(d)).font(.sora(12, .semibold))
                                        .foregroundStyle(tone == .up ? NX.success : tone == .down ? NX.error : .white.opacity(0.6))
                                } else { Text("—").font(.sora(12)).foregroundStyle(.white.opacity(0.5)) }
                            }
                        }
                    }
                }
            }
            Text("Green/red shows whether a change is good for a goalie: lower is better for GAA, higher for everything else. Expected SV% and Shots Against describe the workload, so they have no colour.")
                .font(.nxCaption).foregroundStyle(NX.textMuted)
        }
        .fgCard(padding: 16)
    }
}

// MARK: - Tables in the Figma card style

struct TableCard: View {
    let title: String
    let headers: [String]
    let rows: [[String]]
    var svColumn: Int? = nil
    var svValues: [Double?] = []
    var note: String? = nil
    /// Rows that are group headings: bold, no numbers.
    var headingRows: Set<Int> = []
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 3) {
                Text(title).font(.fgCardLabel).tracking(12 * 0.06).foregroundStyle(.white.opacity(0.6)).lineLimit(1).minimumScaleFactor(0.8)
                StatInfoButton(StatGlossary.terms(in: ([title] + headers).joined(separator: " | ")))
            }
            MiniTable(headers: headers, rows: rows, svColumn: svColumn, svValues: svValues, headingRows: headingRows)
            if let note { Text(note).font(.nxCaption).foregroundStyle(NX.textMuted) }
        }
        .fgCard(padding: 16)
    }
}

struct MiniTable: View {
    let headers: [String]
    let rows: [[String]]
    var svColumn: Int? = nil
    var svValues: [Double?] = []
    var headingRows: Set<Int> = []
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                ForEach(Array(headers.enumerated()), id: \.offset) { i, h in
                    Text(h).font(.sora(11, .semibold)).foregroundStyle(.white.opacity(0.5))
                        .gridColumnAlignment(i == 0 ? .leading : .trailing).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { r, row in
                if headingRows.contains(r) {
                    Text(row[0]).font(.sora(13, .semibold)).foregroundStyle(.white).padding(.top, r == 0 ? 0 : 6)
                        .gridCellColumns(headers.count).accessibilityAddTraits(.isHeader)
                } else {
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { i, cell in
                        Text(cell).font(.sora(13, i == 0 ? .regular : .semibold)).monospacedDigit()
                            .foregroundStyle(color(r, i))
                            .lineLimit(i == 0 ? 2 : 1).minimumScaleFactor(0.7)
                            .frame(maxWidth: i == 0 ? .infinity : nil, alignment: i == 0 ? .leading : .trailing)
                    }
                }
                }
            }
        }
    }
    /// Website goSvCell: green at 92%+, red under 88%.
    private func color(_ r: Int, _ i: Int) -> Color {
        if i == 0 { return .white.opacity(0.75) }
        guard i == svColumn, svValues.indices.contains(r), let v = svValues[r] else { return .white }
        return v >= 92 ? NX.success : (v < 88 ? NX.error : .white)
    }
}
