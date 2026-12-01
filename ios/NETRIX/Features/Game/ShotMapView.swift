import SwiftUI

/// The website's defensive-zone shot map (shotMapBaseMarkup + shotMapDotMarkup), drawn to scale:
/// 85 ft wide, net at the bottom, looking out to the blue line as the goalie does.
/// Saves are green dots; goals are white rings with a dashed edge and a centre dot.
struct ShotMapView: View {
    let shots: [Shot]
    var showLabels = true
    /// Draw passing lanes (website shotMapPassLinesMarkup): from where the pass came from to the shot.
    var lanes = false
    var onTap: ((Shot) -> Void)? = nil

    /// Website PASS_ORIGIN_ANCHORS: typical spot for each "pass from" zone, mirrored to the far side.
    static let passAnchors: [String: (x: Double, y: Double, noSide: Bool)] = [
        "behind_net": (9, -6, false), "corner": (35, 6, false), "below_goal_line": (24, -5, false),
        "half_wall": (37, 22, false), "slot": (0, 14, true), "point": (26, 54, false),
    ]
    static let passLabels = ["behind_net": "Behind the net", "corner": "Corner", "below_goal_line": "Below goal line (wall)",
                             "half_wall": "Half wall", "slot": "Slot / middle", "point": "Point", "other": "Other"]
    static func passOrigin(_ s: Shot) -> (x: Double, y: Double)? {
        guard let lx = s.locX else { return nil }
        if let px = s.prePassX, let py = s.prePassY { return (px, py) }
        guard let a = passAnchors[s.prePassLocation ?? ""] else { return nil }
        let side: Double = a.noSide ? 1 : (lx > 0 ? -1 : 1)
        return (a.x * side, a.y)
    }

    // viewBox "-42.5 -1.5 85 77"
    private let vbX = -42.5, vbY = -1.5, vbW = 85.0, vbH = 77.0
    private let red = Color(hex: 0xC8102E)

    var body: some View {
        GeometryReader { geo in
            let s = geo.size.width / vbW
            let p = { (x: Double, svgY: Double) -> CGPoint in CGPoint(x: (x - vbX) * s, y: (svgY - vbY) * s) }
            let sy = { (y: Double) -> Double in ShotRules.blueLineY - y }
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    let outline = rinkOutline(p, s)
                    ctx.fill(outline, with: .color(Color(hex: 0xFCFDFC)))
                    ctx.clip(to: outline)
                    // blue line, goal line
                    ctx.fill(Path(CGRect(origin: p(-42.5, -0.5), size: CGSize(width: 85 * s, height: 1 * s))), with: .color(Color(hex: 0x1F5FBF)))
                    var goal = Path(); goal.move(to: p(-42.5, sy(0))); goal.addLine(to: p(42.5, sy(0)))
                    ctx.stroke(goal, with: .color(red), lineWidth: 0.5 * s)
                    // faceoff circles, dots and hash ticks
                    for side in [-1.0, 1.0] {
                        let cx = side * ShotRules.dotX, cy = sy(ShotRules.dotY), r = ShotRules.circleR
                        ctx.stroke(Path(ellipseIn: CGRect(origin: p(cx - r, cy - r), size: CGSize(width: 2 * r * s, height: 2 * r * s))), with: .color(red), lineWidth: 0.4 * s)
                        ctx.fill(Path(ellipseIn: CGRect(origin: p(cx - 1, cy - 1), size: CGSize(width: 2 * s, height: 2 * s))), with: .color(red))
                        for (edge, dir) in [(cx - side * r, -side), (cx + side * r, side)] {
                            for dy in [-3.0, 3.0] {
                                var t = Path(); t.move(to: p(edge, cy + dy)); t.addLine(to: p(edge + dir * 2, cy + dy))
                                ctx.stroke(t, with: .color(red), lineWidth: 0.35 * s)
                            }
                        }
                    }
                    // crease and net
                    var crease = Path()
                    crease.addArc(center: p(0, sy(0)), radius: 6 * s, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
                    crease.closeSubpath()
                    ctx.fill(crease, with: .color(Color(red: 70 / 255, green: 140 / 255, blue: 220 / 255).opacity(0.32)))
                    ctx.stroke(crease, with: .color(red), lineWidth: 0.4 * s)
                    let net = Path(CGRect(origin: p(-3, sy(0)), size: CGSize(width: 6 * s, height: 3.3 * s)))
                    ctx.fill(net, with: .color(Color(hex: 0x121412).opacity(0.05)))
                    ctx.stroke(net, with: .color(red), lineWidth: 0.4 * s)
                }
                if showLabels { labels(p, sy, s) }
                if lanes {
                    Canvas { ctx, _ in
                        for shot in shots {
                            guard let o = Self.passOrigin(shot), let lx = shot.locX, let ly = shot.locY else { continue }
                            let col = shot.isGoal ? Color(hex: 0xB3261E) : Color(hex: 0x0F5C8A)
                            let a = p(o.x, sy(o.y)), b = p(lx, sy(ly))
                            let ang = atan2(b.y - a.y, b.x - a.x)
                            let e = CGPoint(x: b.x - cos(ang) * 2.6 * s, y: b.y - sin(ang) * 2.6 * s)
                            var line = Path(); line.move(to: a); line.addLine(to: e)
                            ctx.stroke(line, with: .color(col.opacity(0.8)), style: StrokeStyle(lineWidth: 0.55 * s, dash: shot.isGoal ? [1.4 * s, 0.8 * s] : []))
                            var head = Path()
                            head.move(to: e)
                            head.addLine(to: CGPoint(x: e.x + cos(ang + 2.7) * 1.6 * s, y: e.y + sin(ang + 2.7) * 1.6 * s))
                            head.addLine(to: CGPoint(x: e.x + cos(ang - 2.7) * 1.6 * s, y: e.y + sin(ang - 2.7) * 1.6 * s))
                            head.closeSubpath()
                            ctx.fill(head, with: .color(col.opacity(0.8)))
                            ctx.fill(Path(ellipseIn: CGRect(x: a.x - 0.9 * s, y: a.y - 0.9 * s, width: 1.8 * s, height: 1.8 * s)), with: .color(col.opacity(0.8)))
                        }
                    }
                    .allowsHitTesting(false)
                }
                // shots: saves first so goals draw on top
                let pinned = shots.filter { $0.locX != nil && $0.locY != nil }
                ForEach(Array((pinned.filter { !$0.isGoal } + pinned.filter(\.isGoal)).enumerated()), id: \.offset) { _, shot in
                    dot(shot, s).position(p(shot.locX!, sy(shot.locY!)))
                        .onTapGesture { onTap?(shot) }
                }
            }
            .overlay(rinkOutline(p, s).stroke(Color(hex: 0x121412), lineWidth: 0.8 * s))
            .frame(width: geo.size.width, height: geo.size.width * vbH / vbW)
        }
        .aspectRatio(vbW / vbH, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Shot map: \(shots.filter { $0.locX != nil }.count) shots, \(shots.filter { $0.isGoal && $0.locX != nil }.count) goals")
    }

    /// Straight sides with 28 ft rounded far corners (website outline path).
    private func rinkOutline(_ p: (Double, Double) -> CGPoint, _ s: Double) -> Path {
        Path { path in
            path.move(to: p(-42.5, -1)); path.addLine(to: p(42.5, -1)); path.addLine(to: p(42.5, 47))
            path.addArc(center: p(14.5, 47), radius: 28 * s, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
            path.addLine(to: p(-14.5, 75))
            path.addArc(center: p(-14.5, 47), radius: 28 * s, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
            path.closeSubpath()
        }
    }

    @ViewBuilder private func dot(_ shot: Shot, _ s: Double) -> some View {
        if shot.isGoal {
            ZStack {
                Circle().fill(.white)
                Circle().stroke(Color(hex: 0x121412), style: StrokeStyle(lineWidth: 0.7 * s, dash: [1.2 * s, 0.7 * s]))
                Circle().fill(Color(hex: 0x121412)).frame(width: 1.5 * s, height: 1.5 * s)
            }
            .frame(width: 4.6 * s, height: 4.6 * s)
            .contentShape(Rectangle().inset(by: -6))
        } else {
            Circle().fill(Color(red: 23 / 255, green: 112 / 255, blue: 79 / 255).opacity(0.85))
                .overlay(Circle().stroke(.white, lineWidth: 0.3 * s))
                .frame(width: 2.6 * s, height: 2.6 * s)
                .contentShape(Rectangle().inset(by: -8))
        }
    }

    private func labels(_ p: @escaping (Double, Double) -> CGPoint, _ sy: @escaping (Double) -> Double, _ s: Double) -> some View {
        let items: [(String, Double, Double, Double, Double)] = [
            ("LOW SLOT", 0, 11, 2.3, 0), ("HIGH SLOT", 0, 29, 2.3, 0),
            ("HASHMARK", -10, 20, 1.8, 0), ("HASHMARK", 10, 20, 1.8, 0),
            ("DOT", -22, 16.2, 2.3, 0), ("DOT", 22, 16.2, 2.3, 0),
            ("BOTTOM OF CIRCLE", -22, 10.5, 1.7, 0), ("BOTTOM OF CIRCLE", 22, 10.5, 1.7, 0),
            ("TOP OF CIRCLE", -22, 29.5, 1.7, 0), ("TOP OF CIRCLE", 22, 29.5, 1.7, 0),
            ("LEFT POINT", -28, 52, 1.8, 0), ("MIDDLE POINT", 0, 52, 1.8, 0), ("RIGHT POINT", 28, 52, 1.8, 0),
            ("WALL", -38.2, 22, 2.3, -90), ("WALL", 38.2, 22, 2.3, 90),
            ("GOAL LINE", -19, 2.4, 2.3, 0), ("GOAL LINE", 19, 2.4, 2.3, 0), ("CREASE", 0, 2.6, 1.7, 0),
        ]
        return ForEach(Array(items.enumerated()), id: \.offset) { _, it in
            Text(it.0).font(.system(size: max(5, it.3 * s), weight: .bold)).tracking(0.2 * s)
                .foregroundStyle(Color(hex: 0x121412).opacity(0.34)).fixedSize()
                .rotationEffect(.degrees(it.4))
                .position(p(it.1, sy(it.2)))
                .allowsHitTesting(false)
        }
    }
}

struct ShotMapLegend: View {
    var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                Circle().fill(Color(red: 23 / 255, green: 112 / 255, blue: 79 / 255)).frame(width: 9, height: 9)
                Text("Save").font(.sora(12)).foregroundStyle(.white.opacity(0.7))
            }
            HStack(spacing: 6) {
                Circle().fill(.white).overlay(Circle().stroke(Color(hex: 0x121412), style: StrokeStyle(lineWidth: 1.5, dash: [2, 1.5]))).frame(width: 11, height: 11)
                Text("Goal").font(.sora(12)).foregroundStyle(.white.opacity(0.7))
            }
        }
    }
}
