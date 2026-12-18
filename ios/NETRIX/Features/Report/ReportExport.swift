import SwiftUI
import UIKit

/// The website's game PDF (generateGameReportPDF), as a printable multi-page document: the same
/// sections in the same order (header, Performance Summary, Period Breakdown, period detail,
/// situations, shot types, locations, rebound control, puck playing), plus the analyst's feedback.
/// Every number comes from GameReport, the same data the game page shows.
enum ReportExporter {
    @MainActor
    static func pdf(report: GameReport, profile: Profile?, note: CoachNote?) -> URL? {
        let g = report.metrics.game
        let name = "NETRIX-game-report-vs-\(g.opponentName)-\(g.dateString ?? "game")"
            .replacingOccurrences(of: " ", with: "-")
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-")).inverted).joined()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).pdf")

        // First pass counts the pages so every footer can say "Page n of N".
        let pages = ReportLayout(report: report, profile: profile, note: note, context: nil, totalPages: 0).run()
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: ReportLayout.page),
                                             format: { let f = UIGraphicsPDFRendererFormat(); f.documentInfo = [
                                                kCGPDFContextTitle as String: "Game report vs \(g.opponentName)",
                                                kCGPDFContextCreator as String: "NETRIX"]; return f }())
        do {
            try renderer.writePDF(to: url) { ctx in
                _ = ReportLayout(report: report, profile: profile, note: note, context: ctx, totalPages: pages).run()
            }
            return url
        } catch {
            return nil
        }
    }
}

/// Lays the report out top to bottom, starting a new page when a block won't fit.
private final class ReportLayout {
    static let page = CGSize(width: 612, height: 792) // US Letter, points
    private let margin: CGFloat = 44
    private let footer: CGFloat = 40

    let report: GameReport
    let profile: Profile?
    let note: CoachNote?
    let context: UIGraphicsPDFRendererContext?
    let totalPages: Int
    private var y: CGFloat = 0
    private var pageNumber = 0

    private let ink = UIColor(red: 0.07, green: 0.09, blue: 0.13, alpha: 1)
    private let muted = UIColor(red: 0.38, green: 0.42, blue: 0.48, alpha: 1)
    private let accent = UIColor(red: 0.11, green: 0.23, blue: 0.62, alpha: 1)
    private let rule = UIColor(red: 0.86, green: 0.88, blue: 0.91, alpha: 1)
    private let band = UIColor(red: 0.95, green: 0.96, blue: 0.98, alpha: 1)

    init(report: GameReport, profile: Profile?, note: CoachNote?, context: UIGraphicsPDFRendererContext?, totalPages: Int) {
        self.report = report; self.profile = profile; self.note = note; self.context = context; self.totalPages = totalPages
    }

    private var width: CGFloat { Self.page.width - margin * 2 }

    private func font(_ size: CGFloat, _ weight: String = "Regular") -> UIFont {
        UIFont(name: "Sora-\(weight)", size: size)
            ?? .systemFont(ofSize: size, weight: weight == "Bold" ? .bold : weight == "SemiBold" ? .semibold : weight == "Light" ? .light : .regular)
    }

    // MARK: Run

    /// Returns the number of pages used.
    func run() -> Int {
        newPage()
        header()
        summary()
        periods()
        periodDetail()
        breakdown("Shot Situations", "Situation", report.situationRows)
        breakdown("Shot Types", "Shot Type", report.shotTypeRows)
        breakdown("Shot Locations", "Location", report.locationRows)
        rebounds()
        puck()
        feedback()
        finishPage()
        return pageNumber
    }

    // MARK: Pages

    private func newPage() {
        if pageNumber > 0 { finishPage() }
        pageNumber += 1
        context?.beginPage()
        y = margin
    }

    private func finishPage() {
        guard context != nil else { return }
        let fy = Self.page.height - footer + 8
        fill(CGRect(x: margin, y: fy - 10, width: width, height: 0.5), rule)
        text("NETRIX · Generated \(Fmt.longDate.string(from: Date())) · Every number comes from the game's tagged shots and totals.",
             at: CGPoint(x: margin, y: fy), font: font(7.5), color: muted, width: width - 80)
        if totalPages > 0 {
            text("Page \(pageNumber) of \(totalPages)", at: CGPoint(x: margin, y: fy), font: font(7.5), color: muted, width: width, align: .right)
        }
    }

    private func ensure(_ h: CGFloat) {
        if y + h > Self.page.height - footer - 10 { newPage() }
    }

    // MARK: Drawing

    @discardableResult
    private func text(_ s: String, at p: CGPoint, font: UIFont, color: UIColor, width w: CGFloat, align: NSTextAlignment = .left) -> CGFloat {
        let style = NSMutableParagraphStyle(); style.alignment = align; style.lineBreakMode = .byWordWrapping
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
        let str = NSAttributedString(string: s, attributes: attrs)
        let h = ceil(str.boundingRect(with: CGSize(width: w, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
        if context != nil { str.draw(with: CGRect(x: p.x, y: p.y, width: w, height: h + 2), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil) }
        return h
    }

    private func textHeight(_ s: String, font f: UIFont, width w: CGFloat) -> CGFloat {
        ceil(NSAttributedString(string: s, attributes: [.font: f]).boundingRect(with: CGSize(width: w, height: .greatestFiniteMagnitude),
                                                                             options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
    }

    private func fill(_ r: CGRect, _ c: UIColor) {
        guard let cg = context?.cgContext else { return }
        cg.setFillColor(c.cgColor); cg.fill(r)
    }

    // MARK: Sections

    private func header() {
        let g = report.metrics.game
        text("NETRIX", at: CGPoint(x: margin, y: y), font: font(18, "Bold"), color: accent, width: width)
        text("Game Report", at: CGPoint(x: margin, y: y + 4), font: font(11, "SemiBold"), color: muted, width: width, align: .right)
        y += 34
        fill(CGRect(x: margin, y: y, width: width, height: 1.5), accent)
        y += 14
        y += text(profile?.fullName ?? "Goalie", at: CGPoint(x: margin, y: y), font: font(20, "SemiBold"), color: ink, width: width) + 4
        let season = g.season ?? profile?.season ?? ""
        let team = (g.season != nil && profile?.season != nil && g.season?.lowercased() != profile?.season?.lowercased()) ? (g.team ?? profile?.team) : (profile?.team ?? g.team)
        y += text([team ?? "No team set", season].filter { !$0.isEmpty }.joined(separator: " · "),
                  at: CGPoint(x: margin, y: y), font: font(11), color: muted, width: width) + 10
        let date = g.date.map { Fmt.longDate.string(from: $0) } ?? (g.dateString ?? "No date")
        y += text("\(date)  vs  \(g.opponentName)", at: CGPoint(x: margin, y: y), font: font(14, "SemiBold"), color: ink, width: width) + 4
        var line = "Result: \(resultText(g))"
        if let us = g.teamGoals, let them = g.opponentGoals { line += " (\(us)–\(them))" }
        if report.metrics.isShutout { line += " · Shutout" }
        y += text(line, at: CGPoint(x: margin, y: y), font: font(11), color: muted, width: width) + 18
    }

    private func resultText(_ g: Game) -> String {
        switch report.metrics.outcome { case .win: "Win"; case .loss: "Loss"; case .otOrTie: "OT / Tie"; case nil: g.result ?? "—" }
    }

    private func heading(_ t: String) {
        ensure(60)
        y += 6
        text(t, at: CGPoint(x: margin, y: y), font: font(13, "SemiBold"), color: accent, width: width)
        y += 20
        fill(CGRect(x: margin, y: y, width: width, height: 0.75), rule)
        y += 8
    }

    private func statRow(_ label: String, _ value: String) {
        ensure(18)
        text(label, at: CGPoint(x: margin, y: y), font: font(10.5), color: muted, width: width * 0.65)
        text(value, at: CGPoint(x: margin, y: y), font: font(10.5, "SemiBold"), color: ink, width: width, align: .right)
        y += 18
    }

    private func table(_ head: [String], _ rows: [[String]], widths: [CGFloat]) {
        let total = widths.reduce(0, +)
        let cols = widths.map { $0 / total * width }
        func row(_ cells: [String], bold: Bool, shade: Bool) {
            let h: CGFloat = 18
            ensure(h)
            if shade { fill(CGRect(x: margin, y: y - 3, width: width, height: h), band) }
            var x = margin
            for (i, c) in cells.enumerated() where i < cols.count {
                text(c, at: CGPoint(x: x + 4, y: y), font: font(9.5, bold ? "SemiBold" : "Regular"), color: bold ? ink : ink.withAlphaComponent(0.85),
                     width: cols[i] - 8, align: i == 0 ? .left : .right)
                x += cols[i]
            }
            y += h
        }
        ensure(18 * CGFloat(min(rows.count, 3) + 1))
        row(head, bold: true, shade: true)
        for r in rows { row(r, bold: false, shade: false) }
        y += 10
    }

    private func pct(_ v: Double?) -> String { v.map { String(format: "%.1f%%", $0) } ?? "n/a" }
    private func signed(_ v: Double) -> String { (v >= 0 ? "+" : "") + String(format: "%.2f", v) }

    private func summary() {
        let m = report.metrics
        heading("Performance Summary")
        statRow("Shots Against", "\(m.shotsAgainst)")
        statRow("Saves", "\(m.saves)")
        statRow("Goals Against", "\(m.goals)")
        statRow("Save Percentage", pct(m.svPct))
        statRow("GAA (this game)", m.gaa.map { String(format: "%.2f", $0) } ?? "n/a")
        statRow("Minutes Played", m.minutes.map { String(format: "%.1f", $0) } ?? "n/a")
        if let a = report.adv {
            statRow("Expected Goals Against (xGA)", String(format: "%.2f", a.xGA))
            statRow("Expected SV%", pct(a.expectedSV))
            statRow("GSAx (Goals Saved Above Expected)", signed(a.gsax))
            statRow("High-danger SV%", report.hdShots > 0 ? "\(pct(report.hdSV)) on \(report.hdShots)" : "n/a")
            statRow("Shot Grades — A+ / A / B / C", ["A+", "A", "B", "C"].map { "\(a.grades[$0] ?? 0)" }.joined(separator: " / "))
        } else {
            statRow("Shot-level detail", "No shots tagged for this game.")
        }
        if let r = report.reboundGoodPct { statRow("Good rebound %", "\(pct(r)) (\(report.reboundGood) of \(report.reboundSample))") }
        y += 8
    }

    private func periods() {
        guard !report.periodRows.isEmpty else { return }
        heading("Period Breakdown")
        table(["Period", "Shots", "Saves", "GA", "SV%"],
              report.periodRows.map { [$0.label, "\($0.shots)", "\($0.saves ?? max(0, $0.shots - $0.goals))", "\($0.goals)", pct($0.svPct)] },
              widths: [90, 80, 80, 80, 80])
    }

    private func periodDetail() {
        let pd = report.periodDetail
        guard !pd.isEmpty else { return }
        heading("Expected Goals by Period")
        table(["Period", "Shots", "GA", "SV%", "Exp SV%", "xGA", "GSAx"],
              pd.map { d in [d.label, "\(d.adv.shots)", "\(d.adv.goals)", pct(d.adv.actualSV), pct(d.adv.expectedSV), String(format: "%.2f", d.adv.xGA), signed(d.adv.gsax)] },
              widths: [70, 60, 50, 70, 75, 60, 60])
        heading("Shot Quality by Period")
        table(["Period", "A+", "A", "B", "C", "High-danger", "HD SV%"],
              pd.map { d in [d.label] + ["A+", "A", "B", "C"].map { "\(d.adv.grades[$0] ?? 0)" } + ["\(d.hdShots)", pct(d.hdSV)] },
              widths: [70, 50, 50, 50, 50, 90, 80])
        func cell(_ c: (shots: Int, sv: Double?)) -> String { c.shots > 0 ? "\(c.shots) · \(pct(c.sv))" : "-" }
        heading("Strength by Period")
        table(["Period", "Even strength", "Penalty kill", "Power play"],
              pd.map { d in [d.label, cell(d.even), cell(d.outnumbered), cell(d.advantage)] },
              widths: [70, 120, 120, 120])
    }

    private func breakdown(_ title: String, _ first: String, _ rows: [BreakdownRow]) {
        guard !rows.isEmpty else { return }
        heading(title)
        table([first, "Shots", "Goals", "SV%"], rows.map { [$0.label, "\($0.shots)", "\($0.goals)", pct($0.svPct)] }, widths: [140, 80, 80, 80])
    }

    private func rebounds() {
        guard !report.reboundZones.isEmpty else { return }
        heading("Rebound Control")
        table(["Direction", "Controlled", "Rebounds", "Goals", "Control %"],
              report.reboundZones.map { [$0.label, "\($0.held)", "\($0.reb)", "\($0.goals)", pct($0.ctrlPct)] },
              widths: [150, 80, 80, 60, 80])
    }

    private func puck() {
        guard let p = report.puck, p.rimsFaced + p.passAttempts > 0 else { return }
        heading("Puck Playing")
        if p.rimsFaced > 0 {
            table(["Rims", "Faced", "Stopped", "Stop %"], p.rimRows.map { [$0.label, "\($0.a)", "\($0.b)", pct($0.pct)] }, widths: [190, 70, 70, 80])
        }
        if p.passAttempts > 0 {
            table(["Passes", "Attempts", "Completed", "Converted %"], p.passRows.map { [$0.label, "\($0.a)", "\($0.b)", pct($0.pct)] }, widths: [190, 70, 70, 80])
        }
    }

    private func feedback() {
        guard let note, !note.text.isEmpty else { return }
        let body = font(10.5)
        let h = textHeight(note.text, font: body, width: width)
        heading("Analyst Feedback")
        ensure(min(h, 300))
        // Long notes flow over pages a paragraph at a time.
        for para in note.text.components(separatedBy: "\n") where !para.trimmingCharacters(in: .whitespaces).isEmpty {
            let ph = textHeight(para, font: body, width: width)
            ensure(ph + 6)
            y += text(para, at: CGPoint(x: margin, y: y), font: body, color: ink, width: width) + 6
        }
    }
}
