import SwiftUI
import Charts

// Game by game against each team, in the season picked. Same per-game numbers as the rest of the
// app (GameMetrics); the totals are those games added up (SummaryMetrics).

/// Every game against one opponent. Names are matched ignoring case and extra spaces, so
/// "Guelph Gryphons U18 AAA" and "guelph gryphons u18 aaa " are the same team.
struct OpponentRecord: Identifiable {
    let name: String
    /// Newest first.
    let games: [GameMetrics]
    var id: String { OpponentRecord.key(name) }
    var summary: SummaryMetrics { SummaryMetrics(games: games) }

    static func key(_ name: String) -> String {
        name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Most-played opponents first, then the most recent.
    static func all(_ games: [GameMetrics]) -> [OpponentRecord] {
        var order: [String] = []
        var byKey: [String: [GameMetrics]] = [:]
        for g in games {
            let k = key(g.game.opponentName)
            if byKey[k] == nil { order.append(k) }
            byKey[k, default: []].append(g)
        }
        return order.compactMap { k in
            guard let list = byKey[k], let first = list.first else { return nil }
            return OpponentRecord(name: first.game.opponentName.trimmingCharacters(in: .whitespaces), games: list)
        }
        .sorted { a, b in
            if a.games.count != b.games.count { return a.games.count > b.games.count }
            return (a.games.first?.game.date ?? .distantPast) > (b.games.first?.game.date ?? .distantPast)
        }
    }

    static func find(_ name: String, in games: [GameMetrics]) -> OpponentRecord {
        let k = key(name)
        return OpponentRecord(name: name, games: games.filter { key($0.game.opponentName) == k })
    }
}

/// One line per opponent: name, games and record, save percentage.
struct OpponentRow: View {
    let record: OpponentRecord
    var body: some View {
        let s = record.summary
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("vs \(record.name)").font(.sora(14, .semibold)).foregroundStyle(.white).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(s.count) game\(s.count == 1 ? "" : "s") · \(s.recordText) · GAA \(Fmt.num(s.gaa, digits: 2))")
                    .font(.sora(12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Fmt.pct(s.svPct)).font(.sora(17, .semibold)).foregroundStyle(.white).monospacedDigit()
                Text("SV%").font(.sora(10)).foregroundStyle(.white.opacity(0.45))
            }
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.35))
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct OpponentsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: GoalieStore
    @State private var query = ""

    var body: some View {
        let all = OpponentRecord.all(store.seasonGames)
        let q = OpponentRecord.key(query)
        let rows = q.isEmpty ? all : all.filter { $0.id.contains(q) }
        VStack(spacing: 0) {
            AppBar(title: "By opponent", onBack: { dismiss() }) { SeasonPicker() }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Every team you've faced in \(store.seasonTitle), with your numbers against them. Tap a team for each game.")
                        .font(.sora(14)).foregroundStyle(.white.opacity(0.65)).padding(.top, 4)
                    if all.count > 6 {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
                            TextField("", text: $query, prompt: Text("Search teams").foregroundStyle(.white.opacity(0.4)))
                                .font(.sora(14)).foregroundStyle(.white).autocorrectionDisabled()
                        }
                        .padding(.horizontal, 14).frame(height: 44)
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                        .overlay(Capsule().stroke(Color.white.opacity(0.1)))
                    }
                    if rows.isEmpty {
                        Text(all.isEmpty ? "No analysed games in \(store.seasonTitle) yet." : "No team matches “\(query)”.")
                            .font(.sora(13)).foregroundStyle(.white.opacity(0.6)).padding(.vertical, 20)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { i, o in
                                NavigationLink(value: AppRoute.opponent(o.name)) { OpponentRow(record: o) }.buttonStyle(.plain)
                                if i < rows.count - 1 { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }
                            }
                        }
                        .padding(.horizontal, 14)
                        .background(FGCardBackground())
                    }
                }
                .padding(.horizontal, NX.margin).padding(.bottom, 40)
            }
        }
        .nxScreen()
    }
}

struct OpponentDetailView: View {
    let name: String
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: GoalieStore

    var body: some View {
        let rec = OpponentRecord.find(name, in: store.seasonGames)
        let s = rec.summary
        VStack(spacing: 0) {
            AppBar(title: "vs \(name)", onBack: { dismiss() }) { SeasonPicker() }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("\(s.count) game\(s.count == 1 ? "" : "s") against \(name) in \(store.seasonTitle).")
                        .font(.sora(14)).foregroundStyle(.white.opacity(0.65)).padding(.top, 4)
                    if rec.games.isEmpty {
                        Text("No games against this team in \(store.seasonTitle). Pick another season above.")
                            .font(.sora(13)).foregroundStyle(.white.opacity(0.6)).padding(.vertical, 20)
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                            tile("Record", s.recordText, "W-L-OT")
                            tile("Shutouts", "\(s.shutouts)", nil)
                            tile("Save %", Fmt.pct(s.svPct), s.expectedSvPct.map { "Expected \(Fmt.pct($0))" })
                            tile("GAA", Fmt.num(s.gaa, digits: 2), nil)
                            tile("GSAx", Fmt.signed(s.gsax, digits: 2), "Goals saved above expected")
                            tile("Shots against / 60", Fmt.num(s.shotsPer60, digits: 1), "\(s.shotsAgainst) shots, \(s.goals) goals")
                        }
                        if rec.games.count > 1 { chart(rec) }
                        gameList(rec)
                    }
                }
                .padding(.horizontal, NX.margin).padding(.bottom, 40)
            }
        }
        .nxScreen()
    }

    private func tile(_ label: String, _ value: String, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            FGCardLabel(text: label)
            Text(value).font(.sora(26, .light)).foregroundStyle(.white).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            if let note { Text(note).font(.sora(11)).foregroundStyle(.white.opacity(0.5)).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, minHeight: 100, alignment: .topLeading)
        .fgCard(padding: 16, radius: 22)
    }

    private func chart(_ rec: OpponentRecord) -> some View {
        let chrono = Array(rec.games.reversed())
        let pts = chrono.compactMap { g in g.svPct.map { (label: dateLabel(g), sv: $0) } }
        let lo = max(0, (pts.map(\.sv).min() ?? 85) - 3), hi = min(100, (pts.map(\.sv).max() ?? 95) + 2)
        return VStack(alignment: .leading, spacing: 12) {
            FGCardLabel(text: "Save % game by game")
            Chart(Array(pts.enumerated()), id: \.offset) { _, p in
                BarMark(x: .value("Game", p.label), yStart: .value("Min", lo), yEnd: .value("SV%", p.sv))
                    .foregroundStyle(LinearGradient(colors: [FG.litTop, FG.barBottom], startPoint: .top, endPoint: .bottom))
                    .cornerRadius(5)
                    .annotation(position: .top) { Text(Fmt.pct(p.sv)).font(.sora(10, .semibold)).foregroundStyle(.white.opacity(0.8)) }
            }
            .chartYScale(domain: lo...hi)
            .chartYAxis(.hidden)
            .chartXAxis { AxisMarks { _ in AxisValueLabel().foregroundStyle(NX.textMuted).font(.sora(10)) } }
            .frame(height: 150)
        }
        .fgCard()
    }

    private func gameList(_ rec: OpponentRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Game by game").font(.fgSection).foregroundStyle(.white).padding(.top, 8)
            VStack(spacing: 0) {
                ForEach(Array(rec.games.enumerated()), id: \.element.game.id) { i, g in
                    NavigationLink(value: AppRoute.game(g)) { gameRow(g) }.buttonStyle(.plain)
                    if i < rec.games.count - 1 { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }
                }
            }
            .padding(.horizontal, 14)
            .background(FGCardBackground())
            Text("Tap a game for its full page, film and PDF report.").font(.nxCaption).foregroundStyle(NX.textMuted)
        }
    }

    private func gameRow(_ g: GameMetrics) -> some View {
        HStack(spacing: 12) {
            Text(resultLetter(g)).font(.sora(13, .bold)).foregroundStyle(resultColor(g))
                .frame(width: 34, height: 34).background(Circle().fill(resultColor(g).opacity(0.14)))
            VStack(alignment: .leading, spacing: 3) {
                Text(g.game.date.map { Fmt.shortDate.string(from: $0) } ?? (g.game.dateString ?? "No date"))
                    .font(.sora(14, .semibold)).foregroundStyle(.white)
                Text("\(score(g))\(g.shotsAgainst) shots · \(g.goals) GA\(g.isShutout ? " · Shutout" : "")\(g.gsax.map { " · GSAx \(Fmt.signed($0, digits: 2))" } ?? "")")
                    .font(.sora(12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 6)
            Text(Fmt.pct(g.svPct)).font(.sora(16, .semibold)).foregroundStyle(.white).monospacedDigit()
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.35))
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func score(_ g: GameMetrics) -> String {
        guard let us = g.game.teamGoals, let them = g.game.opponentGoals else { return "" }
        return "\(us)–\(them) · "
    }

    private func resultLetter(_ g: GameMetrics) -> String {
        switch g.outcome { case .win: "W"; case .loss: "L"; case .otOrTie: "OT"; case nil: "–" }
    }

    private func resultColor(_ g: GameMetrics) -> Color {
        switch g.outcome { case .win: NX.success; case .loss: NX.error; case .otOrTie: NX.warning; case nil: .white.opacity(0.6) }
    }

    private func dateLabel(_ g: GameMetrics) -> String {
        g.game.date.map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? "Game"
    }
}
