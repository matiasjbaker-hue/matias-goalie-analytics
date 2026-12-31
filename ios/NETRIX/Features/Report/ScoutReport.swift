import SwiftUI
import PDFKit
import UIKit

// The website's Scout PDF (loadScoutCard / downloadScoutPdf): a one-page profile a goalie can send to
// a scout or coach. The numbers come from the server (api/scout), which only counts games NETRIX
// reviewed from film, so they can't be edited here.

// MARK: - Data

struct ScoutStatus: Decodable {
    struct Season: Decodable, Hashable { let key: String; let label: String }
    let games: Int
    let minGames: Int
    let hasAccess: Bool
    let eligible: Bool
    let seasons: [Season]
}

struct ScoutData: Decodable {
    struct Stats: Decodable {
        struct Split: Decodable { let label: String; let n: Int; let sv: Double?; let gsax: Double }
        let gp: Int, sa: Int, w: Int, l: Int, t: Int, so: Int, qs: Int, hdN: Int
        let svPct: Double?, gaa: Double?, gsax: Double?, xsv: Double?, hdSv: Double?
        let splits: [Split]
    }
    struct Best: Decodable { let date: String; let opp: String; let sa: Int; let ga: Int }
    let profile: Profile
    let label: String?
    let stats: Stats
    /// [x, y, 1 if goal]
    let shots: [[Double]]
    let best: [Best]
}

// MARK: - Home card (website: scout banner on the Season Overview)

struct ScoutReportCard: View {
    var body: some View {
        NavigationLink(value: AppRoute.scout) {
            HStack(spacing: 12) {
                Image(systemName: "doc.text").font(.system(size: 16, weight: .semibold)).foregroundStyle(NX.ice)
                    .frame(width: 40, height: 40).background(Circle().fill(NX.ice.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Scouting report").font(.sora(15, .semibold)).foregroundStyle(.white)
                    Text("Your verified numbers on one page, ready to send").font(.sora(12)).foregroundStyle(.white.opacity(0.55)).lineLimit(2)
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

// MARK: - Screen

struct ScoutReportView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var status: ScoutStatus?
    @State private var error: String?
    @State private var season = ""
    @AppStorage("scoutEmail") private var email = ""
    @State private var making = false
    @State private var pdf: URL?

    private var emailOK: Bool { email.trimmed.isEmpty || email.trimmed.wholeMatch(of: /[^\s@]+@[^\s@]+\.[^\s@]+/) != nil }

    var body: some View {
        VStack(spacing: 0) {
            AppBar(title: "Scouting report", onBack: { dismiss() })
            ScrollView {
                VStack(alignment: .leading, spacing: NX.S.l) {
                    Text("A one-page PDF of your verified numbers and shot map. Attach it to any message to a scout or coach.")
                        .font(.nxBody).foregroundStyle(NX.textSecondary).padding(.top, NX.S.s)
                    if let status {
                        if status.eligible { ready(status) } else { locked(status) }
                    } else if error == nil {
                        SkeletonCard()
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.circle").font(.nxBodyS).foregroundStyle(NX.error)
                        if status == nil { Button("Try again") { Task { await load() } }.buttonStyle(.nxSecondary) }
                    }
                }
                .padding(.horizontal, NX.margin).padding(.bottom, NX.S.xxl)
            }
            .scrollDismissesKeyboard(.interactively)
            if let status, status.eligible {
                Group {
                    if let pdf {
                        ShareLink(item: pdf) { Label("Share or save PDF", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                    } else {
                        Button("Create report") { Task { await make() } }.disabled(making || !emailOK)
                    }
                }
                .buttonStyle(.nxPrimary(loading: making))
                .padding(.horizontal, NX.margin).padding(.top, NX.S.m).padding(.bottom, NX.S.s)
            }
        }
        .nxScreen()
        .task { await load() }
        // A changed season or email needs a new PDF.
        .onChange(of: season) { _, _ in pdf = nil }
        .onChange(of: email) { _, _ in pdf = nil }
    }

    @ViewBuilder private func ready(_ s: ScoutStatus) -> some View {
        HStack {
            Text("Games").font(.nxBody).foregroundStyle(NX.textSecondary)
            Spacer()
            Picker("Games", selection: $season) {
                Text("All reviewed games").tag("")
                ForEach(s.seasons, id: \.key) { Text($0.label).tag($0.key) }
            }
            .tint(.white).fixedSize()
        }
        .padding(.leading, NX.S.l).padding(.trailing, NX.S.s).frame(height: 56)
        .background(RoundedRectangle(cornerRadius: 20).fill(NX.field))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(NX.borderSubtle))
        NXTextField(label: "Contact email (optional)", icon: "envelope", text: $email,
                    error: emailOK ? nil : "That email address doesn't look right.",
                    helper: "Shown on the report so a scout can reach you.",
                    keyboard: .emailAddress, contentType: .emailAddress, autocapitalization: .never, submitLabel: .done)
        if let pdf {
            PDFPreview(url: pdf).aspectRatio(ScoutPDF.page.width / ScoutPDF.page.height, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("Preview of your scouting report")
        }
    }

    private func locked(_ s: ScoutStatus) -> some View {
        let short = s.games < s.minGames
        return VStack(alignment: .leading, spacing: 12) {
            FGCardLabel(text: "Not available yet")
            Text(short ? "Unlocks at \(s.minGames) reviewed games. You have \(s.games). Upload \(s.minGames - s.games) more and you can download it."
                 : "This account doesn't have active access to the scouting report right now.")
                .font(.sora(14)).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            if short { ProgressView(value: Double(s.games), total: Double(max(1, s.minGames))).tint(NX.ice) }
        }
        .fgCard(padding: 16)
    }

    private func load() async {
        error = nil
        #if DEBUG
        if AppState.debugScreen != nil {
            status = ScoutStatus(games: 8, minGames: 5, hasAccess: true, eligible: true, seasons: [.init(key: "202627", label: "2026-27")])
            return
        }
        #endif
        do { status = try await APIClient.scout(action: "get") } catch { self.error = error.localizedDescription }
    }

    private func make() async {
        making = true; error = nil
        defer { making = false }
        do {
            let data: ScoutData
            #if DEBUG
            if AppState.debugScreen != nil { data = ScoutData.sample } else { data = try await APIClient.scout(action: "stats", season: season) }
            #else
            data = try await APIClient.scout(action: "stats", season: season)
            #endif
            guard let url = ScoutPDF.make(data, email: email.trimmed) else { throw AppError(message: "The PDF couldn't be created. Try again.") }
            pdf = url
            Haptics.success()
        } catch { self.error = error.localizedDescription }
    }
}

private struct PDFPreview: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.displayMode = .singlePage; v.autoScales = true; v.backgroundColor = .clear; v.pageShadowsEnabled = false
        v.isUserInteractionEnabled = false
        v.pageBreakMargins = .zero
        v.document = PDFDocument(url: url)
        return v
    }
    func updateUIView(_ v: PDFView, context: Context) {
        if v.document?.documentURL != url { v.document = PDFDocument(url: url) }
    }
}

// MARK: - The page (same layout and numbers as the website's PDF)

enum ScoutPDF {
    static let page = CGSize(width: 595.28, height: 841.89)
    private static let site = URL(string: "https://netrixapp.com")!

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor { UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1) }
    private static let navy = rgb(10, 22, 51), blue = rgb(30, 63, 168), sky = rgb(111, 168, 255), cream = rgb(246, 243, 238)
    private static let ink = rgb(52, 64, 94), muted = rgb(91, 100, 120), green = rgb(18, 133, 92), coral = rgb(255, 107, 122)

    private static func font(_ size: CGFloat, _ bold: Bool) -> UIFont {
        UIFont(name: bold ? "Sora-Bold" : "Sora-Regular", size: size) ?? .systemFont(ofSize: size, weight: bold ? .bold : .regular)
    }

    /// Draws one line with its baseline at y, as the website's PDF library does. Shrinks to fit maxWidth.
    @discardableResult
    private static func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, bold: Bool = false, _ color: UIColor,
                             spacing: CGFloat = 0, right: Bool = false, maxWidth: CGFloat? = nil) -> CGFloat {
        var size = size
        func make() -> NSAttributedString { NSAttributedString(string: s, attributes: [.font: font(size, bold), .foregroundColor: color, .kern: spacing]) }
        var str = make()
        while let m = maxWidth, str.size().width > m, size > 5 { size -= 0.5; str = make() }
        let w = str.size().width
        str.draw(at: CGPoint(x: right ? x - w : x, y: y - font(size, bold).ascender))
        return w
    }

    private static func box(_ r: CGRect, _ fill: UIColor, radius: CGFloat = 8, border: Bool = true) {
        let p = UIBezierPath(roundedRect: r, cornerRadius: radius)
        fill.setFill(); p.fill()
        if border { rgb(224, 220, 212).setStroke(); p.lineWidth = 0.7; p.stroke() }
    }

    private static func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: UIColor) {
        c.setFill(); UIBezierPath(ovalIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)).fill()
    }

    /// ".917", as hockey writes it.
    private static func pct(_ v: Double?) -> String {
        guard let v else { return "-" }
        let s = String(format: "%.3f", v)
        return s.hasPrefix("0") ? String(s.dropFirst()) : s
    }
    private static func signed(_ v: Double) -> String { String(format: "%+.2f", v) }

    @MainActor
    static func make(_ d: ScoutData, email: String) -> URL? {
        let name = d.profile.fullName ?? "Goalie"
        let slug = name.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(slug.isEmpty ? "goalie" : slug)-scout-profile.pdf")
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "\(name): verified goalie profile", kCGPDFContextCreator as String: "NETRIX"]
        do {
            try UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: page), format: format).writePDF(to: url) { ctx in
                ctx.beginPage()
                draw(d, name: name, email: email, ctx)
            }
            return url
        } catch { return nil }
    }

    private static func link(_ url: URL, _ r: CGRect, _ ctx: UIGraphicsPDFRendererContext) {
        // PDF link areas use the page's own coordinates, which start at the bottom.
        ctx.cgContext.setURL(url as CFURL, for: r.applying(ctx.cgContext.ctm))
    }

    private static func draw(_ d: ScoutData, name: String, email: String, _ ctx: UIGraphicsPDFRendererContext) {
        let st = d.stats, p = d.profile, W = page.width
        cream.setFill(); UIRectFill(CGRect(origin: .zero, size: page))

        // Header band
        navy.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: W, height: 88))
        blue.setFill(); UIRectFill(CGRect(x: 0, y: 88, width: W, height: 4))
        logo(CGRect(x: 40, y: 22, width: 44, height: 44))
        text("NETRIX", 96, 42, 20, bold: true, .white, spacing: 1.5)
        text("Goalie analytics from game film", 96, 58, 9, sky)
        text("VERIFIED GOALIE PROFILE", 555, 40, 9, bold: true, .white, right: true)
        text("netrixapp.com", 555, 58, 10, sky, right: true)
        link(site, CGRect(x: 0, y: 0, width: W, height: 92), ctx)

        // Name
        text(name, 40, 138, 32, bold: true, navy, maxWidth: 515)
        let meta = [p.team, [p.level, p.league].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " / "),
                    p.birthYear.map { "Born \($0)" }, p.catches.map { "Catches \($0)" },
                    p.heightIn.map { "\($0 / 12)'\($0 % 12)\"" }, p.weightLbs.map { "\($0) lbs" }].compactMap { $0 }.filter { !$0.isEmpty }
        text(meta.joined(separator: "   |   "), 40, 158, 10.5, ink, maxWidth: 515)

        // Pills
        var px: CGFloat = 40
        func pill(_ t: String, _ fill: UIColor, _ c: UIColor) {
            let w = NSAttributedString(string: t, attributes: [.font: font(8.5, true)]).size().width + 20
            box(CGRect(x: px, y: 170, width: w, height: 20), fill, radius: 10, border: false)
            text(t, px + 10, 183.5, 8.5, bold: true, c)
            px += w + 8
        }
        pill((d.label ?? "All reviewed games").uppercased(), blue, .white)
        pill("\(st.gp) GAMES  |  \(st.sa) SHOTS FACED", rgb(227, 236, 252), blue)
        pill("FILM-VERIFIED", rgb(227, 244, 236), rgb(11, 90, 62))

        // Headline tiles: strengths only, in the website's order
        var tiles: [(String, String, String)] = [
            (pct(st.svPct), "SAVE %", "overall"), (st.gaa.map { String(format: "%.2f", $0) } ?? "-", "GAA", "60-minute scaled")]
        if let g = st.gsax, g > 0 { tiles.append((signed(g), "GOALS SAVED ABOVE EXPECTED", "vs. NETRIX xG model")) }
        if let x = st.xsv, let s = st.svPct, s > x { tiles.append((pct(x), "EXPECTED SV%", "beaten by \(String(format: "%g", ((s - x) * 1000).rounded() / 10)) pts")) }
        if let h = st.hdSv, h >= 0.7 { tiles.append((pct(h), "HIGH-DANGER SV%", "\(st.hdN) grade-A chances")) }
        if st.gp >= 5, Double(st.qs) / Double(st.gp) >= 0.5 { tiles.append(("\(Int((Double(st.qs) / Double(st.gp) * 100).rounded()))%", "QUALITY STARTS", "\(st.qs) of \(st.gp) games")) }
        if st.so > 0 { tiles.append(("\(st.so)", st.so == 1 ? "SHUTOUT" : "SHUTOUTS", "zero goals against")) }
        if st.w > 0 { tiles.append(("\(st.w)-\(st.l)-\(st.t)", "RECORD", "W-L-T")) }
        tiles = Array(tiles.prefix(6))
        for (i, t) in tiles.enumerated() {
            let x = 40 + CGFloat(i % 3) * 176, y = 232 + CGFloat(i / 3) * 80, hero = i == 0
            box(CGRect(x: x, y: y, width: 163, height: 70), hero ? navy : .white)
            text(t.0, x + 14, y + 33, 26, bold: true, hero ? .white : navy)
            text(t.1, x + 14, y + 47, 7, bold: true, hero ? sky : blue, spacing: 0.6, maxWidth: 140)
            text(t.2, x + 14, y + 59, 7.5, hero ? rgb(190, 205, 235) : muted, maxWidth: 140)
        }

        // Shot map (left)
        let rowY = 232 + CGFloat((tiles.count + 2) / 3) * 80 + 6
        let mapW: CGFloat = 226, mapH = mapW * 77 / 85
        box(CGRect(x: 40, y: rowY, width: 250, height: mapH + 62), .white)
        text("SHOT MAP", 54, rowY + 22, 8, bold: true, muted, spacing: 1)
        rink(CGRect(x: 52, y: rowY + 32, width: mapW, height: mapH), d.shots, ctx.cgContext)
        let ly = rowY + 32 + mapH + 15
        dot(60, ly - 3, 3.5, rgb(58, 85, 184)); text("Save", 68, ly, 8.5, ink)
        dot(104, ly - 3, 3.5, coral); text("Goal", 112, ly, 8.5, ink)
        text("\(d.shots.count) shots tagged from film", 278, ly, 8, muted, right: true)

        // Strongest situations (right)
        let rx: CGFloat = 305, rw: CGFloat = 250, sh = 36 + CGFloat(max(st.splits.count, 1)) * 50
        box(CGRect(x: rx, y: rowY, width: rw, height: sh), .white)
        text("WHERE HE IS STRONGEST", rx + 14, rowY + 22, 8, bold: true, green, spacing: 1)
        if st.splits.isEmpty { text("More tagged games will unlock situation breakdowns.", rx + 14, rowY + 48, 9, ink, maxWidth: rw - 28) }
        let top = max(st.splits.map(\.gsax).max() ?? 1, 1)
        for (i, s) in st.splits.enumerated() {
            let y = rowY + 40 + CGFloat(i) * 50
            text(s.label, rx + 14, y + 8, 10.5, bold: true, navy)
            text(pct(s.sv) + " SV%", rx + rw - 14, y + 8, 10.5, bold: true, navy, right: true)
            box(CGRect(x: rx + 14, y: y + 16, width: rw - 28, height: 6), rgb(236, 232, 225), radius: 3, border: false)
            box(CGRect(x: rx + 14, y: y + 16, width: max(8, (rw - 28) * min(1, s.gsax / top)), height: 6), green, radius: 3, border: false)
            text("\(signed(s.gsax)) goals above expected  |  \(s.n) shots", rx + 14, y + 34, 8, muted)
        }

        // Best performances (right)
        if !d.best.isEmpty {
            let by = rowY + sh + 10
            box(CGRect(x: rx, y: by, width: rw, height: 40 + CGFloat(d.best.count) * 20), .white)
            text("BEST PERFORMANCES", rx + 14, by + 22, 8, bold: true, green, spacing: 1)
            for (i, g) in d.best.enumerated() {
                let y = by + 42 + CGFloat(i) * 20
                text(String(g.date.prefix(10)), rx + 14, y, 8, muted)
                text("vs \(g.opp)", rx + 74, y, 8.5, bold: true, navy, maxWidth: 88)
                text("\(g.sa - g.ga)/\(g.sa)", rx + rw - 54, y, 8.5, bold: true, navy, right: true)
                text(pct(Double(g.sa - g.ga) / Double(max(1, g.sa))), rx + rw - 14, y, 8.5, bold: true, green, right: true)
            }
        }

        // Contact (left, under the map)
        let cy = rowY + mapH + 72
        box(CGRect(x: 40, y: cy, width: 250, height: 64), navy)
        text(email.isEmpty ? "SEE THE FULL BREAKDOWN" : "CONTACT", 54, cy + 22, 8, bold: true, sky, spacing: 1)
        text(email.isEmpty ? "netrixapp.com" : email, 54, cy + 44, email.isEmpty ? 13 : 12, bold: true, .white, maxWidth: 222)
        if let u = email.isEmpty ? site : URL(string: "mailto:\(email)") { link(u, CGRect(x: 40, y: cy, width: 250, height: 64), ctx) }

        // Footer
        navy.setFill(); UIRectFill(CGRect(x: 0, y: 782, width: W, height: 60))
        logo(CGRect(x: 40, y: 797, width: 28, height: 28))
        text("Verified by NETRIX", 78, 808, 10, bold: true, .white)
        text("netrixapp.com", 78, 821, 9, sky)
        let style = NSMutableParagraphStyle(); style.lineSpacing = 1
        NSAttributedString(string: "Only games NETRIX reviewed from uploaded film are included. Every shot is tagged from that film. Expected goals (xG) come from NETRIX's shot-quality model. High-danger = shots with 15%+ chance of scoring.",
                           attributes: [.font: font(6.8, false), .foregroundColor: rgb(170, 184, 214), .paragraphStyle: style])
            .draw(with: CGRect(x: 285, y: 793, width: 270, height: 44), options: [.usesLineFragmentOrigin], context: nil)
        link(site, CGRect(x: 0, y: 782, width: W, height: 60), ctx)
    }

    /// Website scoutMapCanvas: the defensive zone in feet, net at the bottom.
    private static func rink(_ r: CGRect, _ shots: [[Double]], _ c: CGContext) {
        c.saveGState()
        c.translateBy(x: r.minX, y: r.minY); c.scaleBy(x: r.width / 85, y: r.width / 85); c.translateBy(x: 42.5, y: 1.5)
        let red = rgb(200, 16, 46)
        let outline = UIBezierPath()
        outline.move(to: CGPoint(x: -42.5, y: -1)); outline.addLine(to: CGPoint(x: 42.5, y: -1)); outline.addLine(to: CGPoint(x: 42.5, y: 47))
        outline.addArc(withCenter: CGPoint(x: 14.5, y: 47), radius: 28, startAngle: 0, endAngle: .pi / 2, clockwise: true)
        outline.addLine(to: CGPoint(x: -14.5, y: 75))
        outline.addArc(withCenter: CGPoint(x: -14.5, y: 47), radius: 28, startAngle: .pi / 2, endAngle: .pi, clockwise: true)
        outline.close()
        rgb(252, 253, 252).setFill(); outline.fill()
        c.saveGState()
        outline.addClip()
        func line(_ a: CGPoint, _ b: CGPoint, _ w: CGFloat) { let p = UIBezierPath(); p.move(to: a); p.addLine(to: b); p.lineWidth = w; red.setStroke(); p.stroke() }
        rgb(31, 95, 191).setFill(); UIRectFill(CGRect(x: -42.5, y: -0.5, width: 85, height: 1))
        line(CGPoint(x: -42.5, y: 64), CGPoint(x: 42.5, y: 64), 0.5)
        for side in [CGFloat(-1), 1] {
            let ring = UIBezierPath(ovalIn: CGRect(x: side * 22 - 15, y: 29, width: 30, height: 30)); ring.lineWidth = 0.4; red.setStroke(); ring.stroke()
            dot(side * 22, 44, 1, red)
            for (a, b) in [(CGFloat(7), CGFloat(5)), (37, 39)] { for y in [CGFloat(41), 47] { line(CGPoint(x: side * a, y: y), CGPoint(x: side * b, y: y), 0.35) } }
        }
        let crease = UIBezierPath(arcCenter: CGPoint(x: 0, y: 64), radius: 6, startAngle: .pi, endAngle: 0, clockwise: true); crease.close()
        rgb(70, 140, 220).withAlphaComponent(0.32).setFill(); crease.fill(); crease.lineWidth = 0.4; red.setStroke(); crease.stroke()
        let net = UIBezierPath(rect: CGRect(x: -3, y: 64, width: 6, height: 3.3)); net.lineWidth = 0.4; net.stroke()
        c.restoreGState()
        navy.setStroke(); outline.lineWidth = 0.8; outline.stroke()
        let pts = shots.filter { $0.count >= 3 }
        for s in pts where s[2] == 0 {
            let o = UIBezierPath(ovalIn: CGRect(x: s[0] - 1, y: 63 - s[1], width: 2, height: 2))
            blue.withAlphaComponent(0.55).setFill(); o.fill(); UIColor.white.setStroke(); o.lineWidth = 0.25; o.stroke()
        }
        for s in pts where s[2] != 0 {
            let o = UIBezierPath(ovalIn: CGRect(x: s[0] - 1.8, y: 62.2 - s[1], width: 3.6, height: 3.6))
            coral.setFill(); o.fill(); navy.setStroke(); o.lineWidth = 0.6; o.setLineDash([1.2, 0.7], count: 2, phase: 0); o.stroke()
            dot(s[0], 64 - s[1], 0.7, navy)
        }
        c.restoreGState()
    }

    /// The NETRIX mark on its blue tile (website scoutLogoPng).
    private static func logo(_ r: CGRect) {
        blue.setFill(); UIBezierPath(roundedRect: r, cornerRadius: r.width * 40 / 168).fill()
        let s = r.width / 168 * 1.963, ox = r.minX + r.width * 31 / 168, oy = r.minY + r.width * 59 / 168
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        let shapes: [[(Double, Double)]] = [
            [(34.83, 3.56), (37.86, 0), (52.46, 0), (38.80, 16.06), (37.45, 14.51), (31.97, 14.51), (36.05, 19.30), (31.08, 25.15), (21.47, 25.15), (18.58, 22.68),
             (27.55, 12.13), (25.54, 9.77), (12.47, 25.15), (2.94, 25.15), (0, 22.64), (19.25, 0), (31.80, 0)],
            [(36.83, 15.88), (37.91, 17.12), (39.14, 18.54), (54.0, 18.54), (54.0, 25.15), (42.83, 25.15), (34.93, 15.88)],
        ]
        UIColor.white.setFill()
        for shape in shapes {
            let p = UIBezierPath()
            for (i, v) in shape.enumerated() { i == 0 ? p.move(to: pt(v.0, v.1)) : p.addLine(to: pt(v.0, v.1)) }
            p.close(); p.fill()
        }
    }
}

#if DEBUG
extension ScoutData {
    /// Sample numbers for checking the page in the simulator.
    static var sample: ScoutData {
        let shots = (0..<140).map { i in "[\((i * 37) % 70 - 35),\((i * 23) % 52 + 2),\(i % 12 == 0 ? 1 : 0)]" }.joined(separator: ",")
        let json = """
        {"profile":{"id":"sample","full_name":"Alex Morgan","team":"Northside Wolves","level":"U18 AAA","league":"GTHL","birth_year":2009,"catches":"L","height_in":73,"weight_lbs":178},
        "label":"2026-27","stats":{"gp":8,"sa":230,"w":5,"l":2,"t":1,"so":1,"qs":6,"hdN":41,"svPct":0.9217,"gaa":2.31,"gsax":4.62,"xsv":0.9016,"hdSv":0.805,
        "splits":[{"label":"High-danger chances","n":41,"sv":0.805,"gsax":2.4},{"label":"Screened shots","n":46,"sv":0.913,"gsax":1.6},{"label":"Rebound chances","n":33,"sv":0.879,"gsax":0.8}]},
        "shots":[\(shots)],
        "best":[{"date":"2026-12-10","opp":"East Valley Thunder","sa":24,"ga":1},{"date":"2026-12-24","opp":"Lakeside Hawks","sa":28,"ga":2},{"date":"2026-11-19","opp":"Mountain Ridge","sa":30,"ga":2}]}
        """
        return try! JSONDecoder().decode(ScoutData.self, from: Data(json.utf8))
    }
}
#endif
