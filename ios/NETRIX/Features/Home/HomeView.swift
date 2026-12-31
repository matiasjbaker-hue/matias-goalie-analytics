import SwiftUI
import Charts

/// 03 — Home dashboard. Layout and styling from Figma "Home A · Score hero"; the numbers are the
/// website's Season Overview (Save %, Expected SV%, GSAx, GAA, Shots against/60, Games played,
/// Record, Good rebound %, then its charts and Recent form), as Matias asked.
struct HomeView: View {
    let onSubmit: () -> Void
    let onSeeAll: () -> Void
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var store: GoalieStore
    @EnvironmentObject private var uploads: UploadManager
    @State private var range: HomeRange = .season

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HomeHeader()
                if app.isAdmin { AdminEntryCard().padding(.top, NX.S.l) }
                CoachRoster().padding(.top, NX.S.l)
                if uploads.job != nil { UploadStatusCard().padding(.top, NX.S.l) }
                content
            }
            .padding(.horizontal, NX.margin)
            .padding(.bottom, NX.S.xxl)
            .background(alignment: .top) {
                if !store.games.isEmpty || goaliePhoto != nil { HeroBackdrop(photo: goaliePhoto) }
            }
        }
        .refreshable { await app.refreshStore() }
        .hidesTabBarOnScroll()
        .nxScreen()
    }

    /// The goalie on screen: your own photo, or the goalie a coach picked.
    private var goaliePhoto: UIImage? {
        let own = app.selectedGoalieId == nil || app.selectedGoalieId == app.me?.id
        return AvatarCodec.image(from: own ? app.me?.avatarURL : (store.profile?.avatarURL ?? app.selectedGoalie?.avatarURL))
    }

    @ViewBuilder private var content: some View {
        if !store.hasLoaded && store.isLoading {
            VStack(spacing: NX.S.l) { SkeletonCard(); SkeletonCard() }.padding(.top, NX.S.xxl)
        } else if let error = store.error, !store.hasLoaded {
            ErrorStateCard(message: error.localizedDescription) { Task { await app.refreshStore() } }.padding(.top, NX.S.xxl)
        } else if store.games.isEmpty {
            emptyHero
            if !store.entries.isEmpty { recent.padding(.top, 34) }
        } else {
            rangeBar.padding(.top, 22)
            if games.isEmpty {
                Text("No analysed games in the last 30 days. Switch to Season to see every game in \(store.seasonTitle).")
                    .font(.nxBodyS).foregroundStyle(NX.textMuted).frame(maxWidth: .infinity).multilineTextAlignment(.center)
                    .padding(.vertical, 60)
            } else {
                hero
                // Insight sits right under the score and its numbers, above This season.
                insight.padding(.top, 34)
                if app.me?.role == .goalie { ScoutReportCard().padding(.top, 12) }
                season.padding(.top, 44)
                stopping.padding(.top, 34)
                goalsProfile.padding(.top, 34)
            }
            recentForm.padding(.top, 34)
            opponents.padding(.top, 34)
            recent.padding(.top, 34)
        }
    }

    /// The games every number on Home is computed from: the season picked, narrowed to the
    /// last 5 or 10 games or the last 30 days.
    private var games: [GameMetrics] {
        let season = store.seasonGames
        switch range {
        case .last5: return Array(season.prefix(5))
        case .last10: return Array(season.prefix(10))
        case .month: return store.games(in: .month)
        case .season: return season
        }
    }
    private var rangeTitle: String {
        switch range {
        case .last5: return "Last \(games.count) game\(games.count == 1 ? "" : "s")"
        case .last10: return "Last \(games.count) games"
        case .month: return "Last 30 days"
        case .season: return store.seasonTitle
        }
    }

    private var summary: SummaryMetrics { SummaryMetrics(games: games) }

    private var rangeBar: some View {
        HStack {
            Spacer()
            FGRangePill(options: HomeRange.allCases, selection: $range, title: { $0.title })
            Spacer()
        }
        .accessibilityLabel("Show games from")
    }

    // MARK: Hero (gauge, GSAx badge, three headline numbers)

    private var hero: some View {
        let s = summary
        return VStack(spacing: 0) {
            ZStack {
                Circle().fill(RadialGradient(colors: [FG.glow.opacity(0.45), FG.glow.opacity(0)], center: .center, startRadius: 0, endRadius: 110))
                    .frame(width: 220, height: 220)
                FGGauge(fraction: svRingFraction(s.svPct)).frame(width: 300, height: 300)
                VStack(spacing: 0) {
                    Text(Fmt.pct(s.svPct)).font(.sora(80, .light)).tracking(80 * -0.04).foregroundStyle(.white)
                        .monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
                    HStack(spacing: 3) {
                        Text("Save % · \(rangeTitle)").font(.sora(12)).foregroundStyle(.white.opacity(0.55))
                        StatInfoButton([StatGlossary.svPct])
                    }
                }
                .offset(y: -6)
                if let g = s.gsax {
                    FGGlassPill {
                        Text("\(g >= 0 ? "▲" : "▼") \(Fmt.signed(g, digits: 2))").font(.sora(12, .semibold)).foregroundStyle(g >= 0 ? NX.success : NX.error)
                        Text("goals vs expected").font(.sora(12)).foregroundStyle(.white.opacity(0.85))
                        StatInfoButton([StatGlossary.gsax], tint: .white.opacity(0.6))
                    }
                    // Sits just under the ring's open bottom so it never covers the ticks.
                    .offset(y: 142)
                }
            }
            .frame(height: 300)
            .frame(maxWidth: .infinity)
            .padding(.top, 18)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Save percentage \(Fmt.pct(s.svPct)), \(rangeTitle). Goals saved above expected \(Fmt.signed(s.gsax, digits: 2)).")

            HStack(spacing: 0) {
                heroStat(s.expectedSvPct.map { Fmt.pct($0) + "%" } ?? "—", "xSV%")
                Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1, height: 32)
                heroStat(Fmt.num(s.gaa, digits: 2), "GAA")
                Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1, height: 32)
                heroStat(s.reboundGoodPct.map { Fmt.pct($0) + "%" } ?? "—", "Good rebound %")
            }
            .padding(.top, 22)
            HStack(spacing: 0) {
                heroStat(s.recordText, "W-L-OT")
                Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1, height: 32)
                heroStat("\(s.shutouts)", s.shutouts == 1 ? "Shutout" : "Shutouts")
                Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1, height: 32)
                heroStat("\(s.count)", s.count == 1 ? "Game played" : "Games played")
            }
            .padding(.top, 18)
        }
    }

    private func heroStat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.sora(20, .semibold)).foregroundStyle(.white).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            StatName(text: label)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

    private var emptyHero: some View {
        let waiting = !store.requests.isEmpty
        return VStack(spacing: NX.S.l) {
            ZStack {
                Circle().fill(RadialGradient(colors: [NX.royal, NX.navy.opacity(0.4), .clear], center: .center, startRadius: 0, endRadius: 46))
                    .frame(width: 92, height: 92)
                Image(systemName: waiting ? "hourglass" : "square.and.arrow.up").font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
            }
            Text(waiting ? "Your analysis is on the way" : "Submit game footage").font(.sora(24, .semibold)).foregroundStyle(.white)
            Text(waiting ? "An analyst is reviewing your film. Your stats appear here once the report is ready."
                         : "Get a professional analysis of your game from a NETRIX analyst.")
                .font(.nxBody).foregroundStyle(NX.textSecondary).multilineTextAlignment(.center)
            Button(waiting ? "Submit another game" : "Submit a game", action: onSubmit).buttonStyle(.nxPrimary)
                .padding(.top, NX.S.s)
            if !waiting {
                VStack(spacing: 6) {
                    Text("No analysis yet").font(.nxH3).foregroundStyle(.white)
                    Text("Your stats and coach feedback will appear here after your first game.")
                        .font(.nxBodyS).foregroundStyle(NX.textMuted).multilineTextAlignment(.center)
                }
                .padding(.top, NX.S.x3)
            }
        }
        .padding(.vertical, NX.S.xxl)
        .frame(maxWidth: .infinity)
    }

    // MARK: This season (four cards with mini graphs)

    private var season: some View {
        let games = self.games
        let s = SummaryMetrics(games: games)
        let chrono = Array(games.reversed())
        let last5 = SummaryMetrics(games: Array(games.prefix(5)))
        let showDeltas = games.count >= 6
        return VStack(alignment: .leading, spacing: 17) {
            HStack {
                Text(range == .season ? (store.currentSeason == GoalieStore.allSeasons ? "All games" : "This season") : rangeTitle)
                    .font(.fgSection).foregroundStyle(.white)
                Spacer()
            }
            if games.isEmpty {
                Text("No analysed games in the last 30 days.").font(.nxBodyS).foregroundStyle(NX.textMuted).padding(.vertical, NX.S.l)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    card("Save %", Fmt.pct(s.svPct), "%",
                         delta: showDeltas ? deltaPill(last5.svPct, s.svPct, higherIsBetter: true, digits: 1) : nil) {
                        FGGlowLine(values: chrono.compactMap(\.svPct))
                    }
                    card("Shots against / 60", Fmt.num(s.shotsPer60, digits: 1), nil,
                         delta: showDeltas ? deltaPill(last5.shotsPer60, s.shotsPer60, higherIsBetter: nil, digits: 1) : nil) {
                        FGBarStrip(values: chrono.compactMap(\.shotsPer60))
                    }
                    card("Games played", "\(s.count)", s.count == 1 ? "game" : "games",
                         delta: AnyView(recordPill(s))) {
                        FGDotGrid(cells: chrono.map { $0.outcome == .win })
                    }
                    card("GSAx", Fmt.signed(s.gsax, digits: 2), nil,
                         delta: showDeltas ? deltaPill(last5.gsax, nil, higherIsBetter: true, digits: 2, absolute: true) : nil) {
                        FGGlowLine(values: cumulative(chrono.map { $0.gsax ?? 0 }))
                    }
                }
                if showDeltas {
                    Text("Arrows compare your last 5 games with \(range == .season ? "the season" : range == .month ? "the last 30 days" : "the last 10"). Lit squares are wins.")
                        .font(.nxCaption).foregroundStyle(NX.textMuted)
                } else {
                    Text("Lit squares are wins.").font(.nxCaption).foregroundStyle(NX.textMuted)
                }
            }
        }
    }

    private func cumulative(_ v: [Double]) -> [Double] { var t = 0.0; return v.map { t += $0; return t } }

    private func card<G: View>(_ title: String, _ value: String, _ unit: String?, delta: AnyView?, @ViewBuilder graph: () -> G) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            FGCardLabel(text: title)
            FGValue(value: value, unit: unit).padding(.top, 7)
            Group { if let delta { delta } else { Color.clear } }.frame(height: 30, alignment: .leading).padding(.top, 4)
            Spacer(minLength: 10)
            graph().frame(height: 46)
        }
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 14)
        .frame(maxWidth: .infinity, minHeight: 200, maxHeight: 200, alignment: .topLeading)
        .background(FGCardBackground())
        .accessibilityElement(children: .contain)
    }

    private func deltaPill(_ recent: Double?, _ base: Double?, higherIsBetter: Bool?, digits: Int, absolute: Bool = false) -> AnyView? {
        guard let recent else { return nil }
        let d = absolute ? recent : recent - (base ?? recent)
        guard absolute || base != nil else { return nil }
        let good: Bool? = higherIsBetter.map { $0 ? d >= 0 : d <= 0 }
        return AnyView(FGDelta(text: absolute ? Fmt.signed(d, digits: digits) : Fmt.num(abs(d), digits: digits), good: good, up: d >= 0)
            .accessibilityLabel("Last 5 games \(Fmt.signed(d, digits: digits))"))
    }

    private func recordPill(_ s: SummaryMetrics) -> some View {
        Text(s.recordText).font(.sora(14, .semibold)).foregroundStyle(.white.opacity(0.85)).monospacedDigit()
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .overlay(Capsule().stroke(Color.white.opacity(0.12)))
            .accessibilityLabel("Record \(s.recordText)")
    }

    // MARK: Stopping performance (website: SV% vs Expected SV%, Save % distribution)

    private var stopping: some View {
        let games = Array(self.games.reversed())
        let s = summary
        return VStack(alignment: .leading, spacing: 12) {
            Text("Stopping performance").font(.fgSection).foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    FGCardLabel(text: "SV% vs Expected SV%")
                    Spacer()
                    legend(.white, "Actual"); legend(NX.ice, "Expected")
                }
                let pts = games.enumerated().flatMap { i, g -> [(Int, String, Double)] in
                    var out: [(Int, String, Double)] = []
                    if let a = g.svPct { out.append((i + 1, "Actual", a)) }
                    if let e = g.expectedSvPct { out.append((i + 1, "Expected", e)) }
                    return out
                }
                let vals = pts.map(\.2)
                let lo = max(0, (vals.min() ?? 85) - 2), hi = min(100, (vals.max() ?? 95) + 2)
                Chart {
                    ForEach(Array(pts.enumerated()), id: \.offset) { _, p in
                        LineMark(x: .value("Game", p.0), y: .value("SV%", p.2), series: .value("Series", p.1))
                            .foregroundStyle(p.1 == "Actual" ? Color.white : NX.ice)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: p.1 == "Actual" ? [] : [4, 3]))
                            .interpolationMethod(.monotone)
                    }
                }
                .chartYScale(domain: lo...hi)
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { _ in AxisValueLabel().foregroundStyle(NX.textMuted).font(.nxCaption) } }
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.07)); AxisValueLabel().foregroundStyle(NX.textMuted).font(.nxCaption) } }
                .frame(height: 170)
                if let d = s.svDeltaVsExpected {
                    (Text(d >= 0 ? "Positive result: " : "Development opportunity: ").font(.sora(13, .semibold))
                     + Text("your actual SV% is \(Fmt.num(abs(d))) percentage points \(d >= 0 ? "above" : "below") expected based on the current shot model."))
                        .font(.sora(13)).foregroundStyle(.white.opacity(0.75))
                } else {
                    Text("Shot-level data is required for this comparison.").font(.nxCaption).foregroundStyle(NX.textMuted)
                }
            }
            .fgCard()

            VStack(alignment: .leading, spacing: 12) {
                FGCardLabel(text: "Save % distribution")
                Chart(s.svDistribution, id: \.label) { b in
                    BarMark(x: .value("Band", b.label), y: .value("Games", b.count))
                        .foregroundStyle(LinearGradient(colors: [FG.litTop, FG.barBottom], startPoint: .top, endPoint: .bottom))
                        .cornerRadius(5)
                        .annotation(position: .top) { if b.count > 0 { Text("\(b.count)").font(.sora(11, .semibold)).foregroundStyle(.white.opacity(0.8)) } }
                }
                .chartYAxis(.hidden)
                .chartXAxis { AxisMarks { _ in AxisValueLabel().foregroundStyle(NX.textMuted).font(.sora(10)) } }
                .frame(height: 150)
                Text("Each game sits in a .020 save-percentage band, from under .880 to .960+.").font(.nxCaption).foregroundStyle(NX.textMuted)
            }
            .fgCard()
        }
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 5) { Capsule().fill(c).frame(width: 12, height: 3); Text(t).font(.sora(11)).foregroundStyle(.white.opacity(0.6)) }
    }

    // MARK: Goals against profile (website: GA distribution, GA by shot grade)

    private var goalsProfile: some View {
        let s = summary
        let grades = s.goalsByGrade
        let totalTaggedGoals = grades.reduce(0) { $0 + $1.goals }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Goals against profile").font(.fgSection).foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 12) {
                FGCardLabel(text: "Goals against distribution")
                Chart(s.gaDistribution, id: \.goals) { b in
                    BarMark(x: .value("Goals against", "\(b.goals)"), y: .value("Games", b.count))
                        .foregroundStyle(LinearGradient(colors: [FG.litTop, FG.barBottom], startPoint: .top, endPoint: .bottom))
                        .cornerRadius(5)
                        .annotation(position: .top) { if b.count > 0 { Text("\(b.count)").font(.sora(11, .semibold)).foregroundStyle(.white.opacity(0.8)) } }
                }
                .chartYAxis(.hidden)
                .chartXAxis { AxisMarks { _ in AxisValueLabel().foregroundStyle(NX.textMuted).font(.sora(11)) } }
                .frame(height: 140)
                Text("Games by goals allowed.").font(.nxCaption).foregroundStyle(NX.textMuted)
            }
            .fgCard()
            VStack(alignment: .leading, spacing: 12) {
                FGCardLabel(text: "Goals against by shot grade")
                Chart(grades, id: \.grade) { g in
                    BarMark(x: .value("Grade", g.grade), y: .value("Goals", g.goals))
                        .foregroundStyle(g.grade == "A+" || g.grade == "A" ? NX.error.opacity(0.85) : NX.ice.opacity(0.85))
                        .cornerRadius(5)
                        .annotation(position: .top) { Text("\(g.goals)").font(.sora(11, .semibold)).foregroundStyle(.white.opacity(0.8)) }
                }
                .chartYAxis(.hidden)
                .chartXAxis { AxisMarks { _ in AxisValueLabel().foregroundStyle(NX.textMuted).font(.sora(12, .semibold)) } }
                .frame(height: 140)
                if totalTaggedGoals > 0 {
                    let high = grades.filter { $0.grade == "A+" || $0.grade == "A" }.reduce(0) { $0 + $1.goals }
                    Text("\(high) of \(totalTaggedGoals) tagged goals came on A+ or A shots (the most dangerous chances).")
                        .font(.sora(13)).foregroundStyle(.white.opacity(0.75))
                } else {
                    Text("No tagged goals yet.").font(.nxCaption).foregroundStyle(NX.textMuted)
                }
            }
            .fgCard()
        }
    }

    // MARK: Recent form (website: Last 5 games vs Core performance)

    private var recentForm: some View {
        let s = summary
        let l5 = SummaryMetrics(games: Array(store.seasonGames.prefix(5)))
        return VStack(alignment: .leading, spacing: 12) {
            Text("Recent form").font(.fgSection).foregroundStyle(.white)
            HStack(alignment: .top, spacing: 12) {
                statList("Last \(l5.count) games", [
                    ("SV%", l5.svPct.map { Fmt.pct($0) + "%" } ?? "—"),
                    ("GAA", Fmt.num(l5.gaa, digits: 2)),
                    ("Shots / 60", Fmt.num(l5.shotsPer60, digits: 1)),
                    ("Record", l5.recordText),
                    ("GSAx", Fmt.signed(l5.gsax, digits: 2)),
                ])
                statList("Core performance", [
                    ("Total shots", "\(s.shotsAgainst)"),
                    ("Saves", "\(s.saves)"),
                    ("Goals against", "\(s.goals)"),
                    ("Expected GA", Fmt.num(s.xGA, digits: 2)),
                    ("SV% − xSV%", s.svDeltaVsExpected.map { Fmt.signed($0) + "%" } ?? "—"),
                ])
            }
        }
    }

    private func statList(_ title: String, _ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            FGCardLabel(text: title)
            ForEach(rows, id: \.0) { r in
                HStack(alignment: .firstTextBaseline) {
                    StatName(text: r.0, color: .white.opacity(0.6))
                    Spacer(minLength: 4)
                    Text(r.1).font(.sora(14, .semibold)).foregroundStyle(.white).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                }
                .accessibilityElement(children: .contain)
            }
        }
        .fgCard(padding: 16)
    }

    // MARK: By opponent (game by game against each team)

    @ViewBuilder private var opponents: some View {
        let rows = OpponentRecord.all(store.seasonGames)
        if rows.count > 1 {
            VStack(alignment: .leading, spacing: 17) {
                HStack {
                    Text("By opponent").font(.fgSection).foregroundStyle(.white)
                    Spacer()
                    NavigationLink(value: AppRoute.opponents) {
                        HStack(spacing: 4) { Text("See all").font(.sora(14)); Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)) }
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                }
                VStack(spacing: 0) {
                    ForEach(Array(rows.prefix(4).enumerated()), id: \.element.id) { i, o in
                        NavigationLink(value: AppRoute.opponent(o.name)) { OpponentRow(record: o) }
                            .buttonStyle(.plain)
                        if i < min(4, rows.count) - 1 { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }
                    }
                }
                .padding(.horizontal, 14)
                .background(FGCardBackground())
            }
        }
    }

    // MARK: Insight (Figma "AI insight" card, filled with the analyst's latest note or a fact from the data)

    @ViewBuilder private var insight: some View {
        if let note = store.latestNote {
            InsightCard(label: "From your analyst", sub: note.createdAt.map { RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date()) } ?? "Latest note",
                        text: note.text)
        } else if let d = summary.svDeltaVsExpected {
            InsightCard(label: "Insight", sub: store.seasonTitle,
                        text: d >= 0 ? "You're saving \(Fmt.num(d)) points above what the shots you face predict. Keep the habits that are working."
                                     : "You're \(Fmt.num(abs(d))) points below what the shots you face predict. Your analyst's notes show where to focus.")
        }
    }

    // MARK: Recent analysis

    private var recent: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Text("Recent analysis").font(.fgSection).foregroundStyle(.white)
                Spacer()
                Button(action: onSeeAll) {
                    HStack(spacing: 4) { Text("See all").font(.sora(14)); Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)) }
                        .foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
            }
            VStack(spacing: 0) {
                ForEach(Array(store.recentEntries.enumerated()), id: \.element.id) { i, entry in
                    NavigationLink(value: route(for: entry)) {
                        HStack(spacing: 12) {
                            FGThumb()
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.title).font(.sora(14, .semibold)).foregroundStyle(.white).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                Text(subtitle(for: entry)).font(.sora(12)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            FGStatusChip(status: entry.status)
                        }
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if i < store.recentEntries.count - 1 { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }
                }
            }
            .padding(.horizontal, 14)
            .background(FGCardBackground())
        }
    }

    private func route(for e: GameEntry) -> AppRoute {
        if let m = e.metrics { return .game(m) }
        return .request(e.video!)
    }

    private func subtitle(for e: GameEntry) -> String {
        let date = e.date.map { Fmt.shortDate.string(from: $0) } ?? ""
        let level = store.profile?.level.map { " · \($0)" } ?? ""
        return date + level
    }
}

/// Which games Home counts.
enum HomeRange: String, CaseIterable, Hashable {
    case last5, last10, month, season
    var title: String {
        switch self { case .last5: "Last 5"; case .last10: "Last 10"; case .month: "Month"; case .season: "Season" }
    }
}

/// Admins land on Home like everyone else; this is their way into the admin dashboard.
struct AdminEntryCard: View {
    var body: some View {
        NavigationLink(value: AppRoute.admin) {
            HStack(spacing: 12) {
                Image(systemName: "shield.lefthalf.filled").font(.system(size: 16, weight: .semibold)).foregroundStyle(NX.ice)
                    .frame(width: 40, height: 40).background(Circle().fill(NX.ice.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Admin dashboard").font(.sora(15, .semibold)).foregroundStyle(.white)
                    Text("Goalies, games tracked, coaches, assignments, review queue, revenue")
                        .font(.sora(12)).foregroundStyle(.white.opacity(0.55)).lineLimit(2)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
            }
            .padding(14)
            .background(FGCardBackground(radius: 22))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Figma hero: the goalie's profile photo (or the stock one), blurred, under a royal tint, fading into the page.
struct HeroBackdrop: View {
    var photo: UIImage? = nil
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width + 60
            ZStack {
                if let photo {
                    // Profile photos are 200 px, so they get a heavier blur, and a lighter tint keeps them recognisable.
                    Image(uiImage: photo).resizable().interpolation(.high).scaledToFill().frame(width: w, height: 660).clipped().blur(radius: 14, opaque: true)
                    NX.royal.opacity(0.35)
                } else {
                    Image("HeroPhoto").resizable().scaledToFill().frame(width: w, height: 660).clipped().blur(radius: 6, opaque: true)
                    NX.royal.opacity(0.55)
                }
                LinearGradient(stops: [.init(color: FG.base.opacity(0.55), location: 0), .init(color: FG.base.opacity(0.35), location: 0.30),
                                       .init(color: FG.base.opacity(0.85), location: 0.75), .init(color: FG.base, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .frame(width: w, height: 660)
            .compositingGroup()
            // Fade the whole backdrop out at the bottom so there is no edge where it ends.
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .offset(x: -30, y: -30 - geo.safeAreaInsets.top)
        }
        .frame(height: 600)
        .padding(.horizontal, -NX.margin)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Figma "AI insight" card: glowing orb, label, body text.
struct InsightCard: View {
    let label: String
    let sub: String
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Circle()
                    .fill(RadialGradient(stops: [.init(color: Color(hex: 0xE6F0FF), location: 0), .init(color: NX.ice, location: 0.35),
                                                 .init(color: NX.royal, location: 0.75), .init(color: NX.navy, location: 1)],
                                         center: .center, startRadius: 0, endRadius: 24))
                    .frame(width: 48, height: 48)
                    .shadow(color: NX.ice.opacity(0.55), radius: 12)
                VStack(alignment: .leading, spacing: 4) {
                    Text(label.uppercased()).font(.sora(12, .semibold)).tracking(12 * 0.14).foregroundStyle(NX.ice)
                    Text(sub).font(.sora(12)).foregroundStyle(.white.opacity(0.45))
                }
            }
            Text(text).font(.sora(16)).lineSpacing(16 * 0.5 - 4).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .topLeading) {
            Circle().fill(RadialGradient(colors: [FG.glow.opacity(0.5), FG.glow.opacity(0)], center: .center, startRadius: 0, endRadius: 60))
                .frame(width: 120, height: 120).offset(x: -30, y: -30)
        }
        .background(FGCardBackground(radius: 28))
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct HomeHeader: View {
    @EnvironmentObject private var app: AppState
    @EnvironmentObject private var store: GoalieStore

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        switch h { case 5..<12: return "Good morning"; case 12..<18: return "Good afternoon"; default: return "Good evening" }
    }

    var body: some View {
        HStack(spacing: NX.S.m) {
            AvatarView(profile: app.me, size: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(greeting).font(.nxCaption).foregroundStyle(NX.textSecondary)
                Text(app.me?.fullName ?? "Welcome").font(.sora(17, .semibold)).foregroundStyle(.white).lineLimit(1)
            }
            Spacer()
            SeasonPicker()
            if app.canPickGoalie { GoaliePicker() }
            NavigationLink(value: AppRoute.inbox) {
                Image(systemName: "bell")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.white.opacity(0.08)))
                    .overlay(Circle().stroke(NX.borderSubtle, lineWidth: 1))
                    .overlay(alignment: .topTrailing) {
                        if store.unreadCount > 0 { Circle().fill(NX.ice).frame(width: 8, height: 8).offset(x: -8, y: 8) }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(store.unreadCount > 0 ? "Notifications, \(store.unreadCount) new" : "Notifications")
        }
        .padding(.top, NX.S.s)
    }
}

/// Switch the season every stat is computed from (same choices as the website's season menu).
struct SeasonPicker: View {
    @EnvironmentObject private var store: GoalieStore
    var body: some View {
        if store.seasons.count > 1 {
            Menu {
                Picker("Season", selection: Binding(get: { store.currentSeason ?? "" }, set: { store.selectedSeason = $0; Haptics.select() })) {
                    ForEach(store.seasons, id: \.self) { Text($0).tag($0) }
                    Text("All games").tag(GoalieStore.allSeasons)
                }
            } label: {
                HStack(spacing: 4) {
                    Text(store.seasonTitle).font(.sora(12, .semibold)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).frame(height: 32)
                .background(Capsule().fill(Color.white.opacity(0.08)))
                .overlay(Capsule().stroke(NX.borderSubtle))
            }
            .accessibilityLabel("Season: \(store.seasonTitle)")
        }
    }
}

/// Coaches switch between their assigned goalies here.
struct GoaliePicker: View {
    @EnvironmentObject private var app: AppState
    var body: some View {
        Menu {
            ForEach(app.coachGoalies) { g in
                Button { app.selectedGoalieId = g.id } label: {
                    if g.id == app.selectedGoalieId { Label(g.fullName ?? "Goalie", systemImage: "checkmark") }
                    else { Text(g.fullName ?? "Goalie") }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(app.selectedGoalie?.fullName ?? "Pick a goalie").font(.nxLabel).lineLimit(1).frame(maxWidth: 96)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14).frame(height: 40)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .overlay(Capsule().stroke(NX.borderSubtle))
        }
        .disabled(app.coachGoalies.isEmpty)
    }
}

/// Latest coach note (stands in for the comp's "AI insight" card: coach notes are real feedback in the data).
struct NoteCard: View {
    let note: CoachNote
    var body: some View {
        VStack(alignment: .leading, spacing: NX.S.m) {
            HStack(spacing: NX.S.m) {
                Circle().fill(RadialGradient(colors: [NX.ice, NX.royal, NX.navy], center: .center, startRadius: 2, endRadius: 22))
                    .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Overline("Coach feedback")
                    Text(Fmt.relative(note.createdAt)).font(.nxCaption).foregroundStyle(NX.textMuted)
                }
            }
            Text(note.text).font(.nxBodyL).foregroundStyle(.white.opacity(0.92)).lineLimit(6)
        }
        .nxCard(radius: 24)
    }
}

struct DotGrid: View {
    let count: Int
    var body: some View {
        let cols = 8, rows = 3
        VStack(spacing: 4) {
            ForEach(0..<rows, id: \.self) { r in
                HStack(spacing: 4) {
                    ForEach(0..<cols, id: \.self) { c in
                        let i = r * cols + c
                        RoundedRectangle(cornerRadius: 2).fill(i < count ? NX.ice.opacity(0.9) : NX.royal.opacity(0.3))
                            .frame(width: 10, height: 10)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct BarWave: View {
    let values: [Double]
    var body: some View {
        GeometryReader { geo in
            let maxV = max(values.max() ?? 1, 1)
            HStack(alignment: .center, spacing: 3) {
                ForEach(Array(values.suffix(16).enumerated()), id: \.offset) { _, v in
                    Capsule().fill(LinearGradient(colors: [NX.ice, NX.royal], startPoint: .top, endPoint: .bottom))
                        .frame(width: 3, height: max(4, geo.size.height * CGFloat(v / maxV)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .accessibilityHidden(true)
    }
}

/// Upload progress / result banner shown on Home while film is going up.
struct UploadStatusCard: View {
    @EnvironmentObject private var uploads: UploadManager
    var body: some View {
        if let job = uploads.job {
            HStack(spacing: NX.S.m) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.1), lineWidth: 3)
                    Circle().trim(from: 0, to: uploads.progress).stroke(stateColor(job.state), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: icon(job.state)).font(.system(size: 12, weight: .bold)).foregroundStyle(stateColor(job.state))
                }
                .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(job)).font(.nxLabel).foregroundStyle(.white)
                    Text(job.errorMessage ?? "vs \(job.requested?.opponent ?? "your game")").font(.nxCaption).foregroundStyle(NX.textMuted).lineLimit(2)
                }
                Spacer()
                switch job.state {
                case .failed: Button("Try again") { uploads.retry() }.font(.nxLabel).foregroundStyle(NX.ice)
                case .done: Button { uploads.clearFinished() } label: { Image(systemName: "xmark").foregroundStyle(NX.textMuted).frame(width: 32, height: 32) }
                default: EmptyView()
                }
            }
            .nxCard(padding: 14, radius: NX.R.lg)
        }
    }
    private func title(_ j: UploadManager.Job) -> String {
        switch j.state {
        case .uploading: return "Uploading… \(Int(uploads.progress * 100))%"
        case .finishing: return "Finishing upload…"
        case .done: return "Upload complete"
        case .failed: return "Upload failed"
        }
    }
    private func icon(_ s: UploadManager.State) -> String {
        switch s { case .done: "checkmark"; case .failed: "exclamationmark"; default: "arrow.up" }
    }
    private func stateColor(_ s: UploadManager.State) -> Color {
        switch s { case .done: NX.success; case .failed: NX.error; default: NX.ice }
    }
}
