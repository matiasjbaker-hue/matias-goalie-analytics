import SwiftUI

/// Rings and bars fill to the real percentage (90.2% save percentage = 90.2% full), so they never mislead.
func svRingFraction(_ sv: Double?) -> Double { sv.map { $0 / 100 } ?? 0 }

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon.font(.system(size: 8)); configuration.title }
    }
}

// MARK: 06.08 Recurring patterns

struct PatternsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: GoalieStore

    struct Pattern: Identifiable { let id = UUID(); let title: String; let seen: Int; let of: Int }

    /// Across the last 5 games: how often each number beat (or fell short of) the goalie's season average.
    private var patterns: (good: [Pattern], work: [Pattern]) {
        let recent = Array(store.seasonGames.prefix(5))
        let season = SummaryMetrics(games: store.seasonGames)
        guard recent.count >= 3 else { return ([], []) }
        var good: [Pattern] = [], work: [Pattern] = []
        func check(_ name: String, _ bad: String, _ value: (GameMetrics) -> Double?, _ avg: Double?) {
            guard let avg else { return }
            let vals = recent.compactMap(value)
            guard vals.count >= 3 else { return }
            let above = vals.filter { $0 >= avg }.count
            if above * 2 > vals.count { good.append(Pattern(title: name, seen: above, of: vals.count)) }
            else { work.append(Pattern(title: bad, seen: vals.count - above, of: vals.count)) }
        }
        check("Save % at or above your season average", "Save % below your season average", { $0.svPct }, season.svPct)
        check("Strong on high-danger shots", "High-danger shots getting through", { $0.highDangerSvPct }, season.highDangerSvPct)
        check("Controlling rebounds", "Rebounds left in dangerous areas", { $0.reboundGoodPct }, season.reboundGoodPct)
        check("Saving more than expected", "Saving fewer than expected", { $0.gsax }, 0)
        return (good.sorted { $0.seen > $1.seen }, work.sorted { $0.seen > $1.seen })
    }

    var body: some View {
        let p = patterns
        VStack(spacing: 0) {
            AppBar(title: "Patterns", onBack: { dismiss() })
            ScrollView {
                VStack(alignment: .leading, spacing: NX.S.m) {
                    Text("Recurring patterns").font(.nxH1).foregroundStyle(.white).padding(.top, NX.S.s)
                    Text("Seen across your last \(min(5, store.seasonGames.count)) analysed games · \(store.seasonTitle).").font(.nxBodyS).foregroundStyle(NX.textMuted)
                    if p.good.isEmpty && p.work.isEmpty {
                        EmptyStateCard(icon: "chart.line.uptrend.xyaxis", title: "Not enough data yet",
                                       message: "Patterns unlock after 3 analysed games.")
                    } else {
                        if !p.good.isEmpty { Overline("Strengths", color: NX.success).padding(.top, NX.S.s) }
                        ForEach(p.good) { row($0, NX.success) }
                        if !p.work.isEmpty { Overline("Areas to improve", color: NX.warning).padding(.top, NX.S.s) }
                        ForEach(p.work) { row($0, NX.warning) }
                    }
                }
                .padding(.horizontal, NX.margin).padding(.bottom, NX.S.xxl)
            }
        }
        .nxScreen()
    }

    private func row(_ p: Pattern, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Overline("Seen in \(p.seen) of \(p.of) games", color: color)
            Text(p.title).font(.sora(16, .semibold)).foregroundStyle(.white)
        }
        .nxCard(radius: 20)
    }
}
