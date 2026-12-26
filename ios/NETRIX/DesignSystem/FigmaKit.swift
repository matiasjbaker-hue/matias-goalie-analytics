import SwiftUI

// Components measured from the Figma file "NETRIX X Klyvo" (page 02–05, NEW EXPLORATION column,
// "Prototype · Home A · Score hero"). Values are Figma's own, not approximations.

enum FG {
    static let base = Color(hex: 0x0B0E14)
    static let cardTop = Color(hex: 0x262A33).opacity(0.92)
    static let cardBottom = Color(hex: 0x14171D).opacity(0.92)
    static let litTop = Color(hex: 0xA9CBFF)
    static let litBottom = Color(hex: 0x4F86E8)
    static let barBottom = Color(hex: 0x3D6BFF)
    static let glow = Color(hex: 0x3D6BFF)
}

// MARK: - Card

struct FGCardBackground: View {
    var radius: CGFloat = 26
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(LinearGradient(colors: [FG.cardTop, FG.cardBottom], startPoint: .top, endPoint: .bottom))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(0.20), location: 0),
                                                         .init(color: .white.opacity(0.06), location: 0.5),
                                                         .init(color: .white.opacity(0.03), location: 1)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1)
            )
    }
}

extension View {
    /// Figma card: 26 radius, #262A33→#14171D at 92%, top-lit hairline border.
    func fgCard(padding: CGFloat = 20, radius: CGFloat = 26) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FGCardBackground(radius: radius))
    }
}

// MARK: - Text styles

extension Font {
    static let fgSection = Font.sora(18, .semibold)        // "This season", "Recent analysis"
    static let fgCardLabel = Font.sora(12)                 // card titles, 6% tracking, 60% white
    static let fgCardValue = Font.sora(34, .light)         // card numbers, -3% tracking
    static let fgUnit = Font.sora(14)                      // "%", "games", 45% white
}

struct FGCardLabel: View {
    let text: String
    var body: some View {
        HStack(spacing: 3) {
            Text(text).font(.fgCardLabel).tracking(12 * 0.06).foregroundStyle(.white.opacity(0.6)).lineLimit(1).minimumScaleFactor(0.8)
            StatInfoButton(label: text)
        }
    }
}

struct FGValue: View {
    let value: String
    var unit: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value).font(.fgCardValue).tracking(34 * -0.03).foregroundStyle(.white).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            if let unit { Text(unit).font(.fgUnit).foregroundStyle(.white.opacity(0.45)) }
        }
    }
}

// MARK: - Delta pill (green/red, arrow in a filled circle)

struct FGDelta: View {
    let text: String
    /// true = good (green), false = bad (red), nil = neutral.
    let good: Bool?
    let up: Bool
    var body: some View {
        let c = good == nil ? Color.white.opacity(0.7) : (good! ? NX.success : NX.error)
        HStack(spacing: 6) {
            Text(text).font(.sora(14, .semibold)).foregroundStyle(c).monospacedDigit()
            ZStack {
                Circle().fill(LinearGradient(colors: [c, c.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                Image(systemName: up ? "arrow.up.right" : "arrow.down.right")
                    .font(.system(size: 9, weight: .heavy)).foregroundStyle(FG.base)
            }
            .frame(width: 20, height: 20)
        }
        .padding(.leading, 10).padding(.trailing, 4).padding(.vertical, 4)
        .background(Capsule().fill(LinearGradient(colors: [c.opacity(0.22), c.opacity(0.10)], startPoint: .top, endPoint: .bottom)))
        .overlay(Capsule().stroke(c.opacity(0.18), lineWidth: 1))
    }
}

// MARK: - Mini graphs

/// Glowing line with an end marker (Figma "Glow chart").
struct FGGlowLine: View {
    let values: [Double]
    var body: some View {
        GeometryReader { geo in
            let pts = points(in: geo.size)
            ZStack(alignment: .topLeading) {
                if pts.count >= 2 {
                    path(pts).stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)).blur(radius: 8)
                    path(pts).stroke(LinearGradient(stops: [.init(color: .white.opacity(0.15), location: 0), .init(color: .white.opacity(0.85), location: 0.6), .init(color: .white, location: 1)],
                                                    startPoint: .leading, endPoint: .trailing),
                                     style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    if let last = pts.last {
                        Path { p in p.move(to: CGPoint(x: last.x, y: last.y + 6)); p.addLine(to: CGPoint(x: last.x, y: geo.size.height)) }
                            .stroke(LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0)], startPoint: .top, endPoint: .bottom), lineWidth: 2)
                        Circle().fill(.white).frame(width: 12, height: 12).position(last)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
    private func points(in size: CGSize) -> [CGPoint] {
        guard values.count >= 2, let lo = values.min(), let hi = values.max() else { return [] }
        let span = max(hi - lo, 0.0001)
        let inset: CGFloat = 6
        return values.enumerated().map { i, v in
            CGPoint(x: inset + (size.width - inset * 2) * CGFloat(i) / CGFloat(values.count - 1),
                    y: inset + (size.height - inset * 2) * CGFloat(1 - (v - lo) / span))
        }
    }
    private func path(_ pts: [CGPoint]) -> Path {
        Path { p in
            p.move(to: pts[0])
            for i in 1..<pts.count {
                let a = pts[i - 1], b = pts[i], mid = (a.x + b.x) / 2
                p.addCurve(to: b, control1: CGPoint(x: mid, y: a.y), control2: CGPoint(x: mid, y: b.y))
            }
        }
    }
}

/// Grid of 13pt squares, 8 per row (Figma "Games analysed"). One square per game; lit = true.
struct FGDotGrid: View {
    let cells: [Bool]
    var columns = 8
    var rows = 3
    var body: some View {
        let total = columns * rows
        let shown = Array(cells.suffix(total))
        let padded = shown + Array(repeating: false, count: max(0, total - shown.count))
        VStack(alignment: .leading, spacing: 3) {
            ForEach(0..<rows, id: \.self) { r in
                HStack(spacing: 4.5) {
                    ForEach(0..<columns, id: \.self) { c in
                        let i = r * columns + c
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(padded[i] ? AnyShapeStyle(LinearGradient(colors: [FG.litTop, FG.litBottom], startPoint: .top, endPoint: .bottom))
                                            : AnyShapeStyle(Color.white.opacity(0.07)))
                            .frame(width: 13, height: 13)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Thin vertical bars, 3pt wide with 3pt gaps (Figma "Shots faced"). Empty slots are dim.
struct FGBarStrip: View {
    let values: [Double]
    var slots = 24
    var body: some View {
        GeometryReader { geo in
            let shown = Array(values.suffix(slots))
            // Few games: fewer, evenly spread bars rather than a row of empty slots.
            let slots = min(self.slots, max(shown.count, 12))
            let hi = max(shown.max() ?? 1, 0.0001)
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(0..<slots, id: \.self) { i in
                    let idx = i - (slots - shown.count)
                    if idx >= 0 {
                        Capsule().fill(LinearGradient(colors: [FG.litTop, FG.barBottom], startPoint: .top, endPoint: .bottom))
                            .frame(width: 3, height: max(6, geo.size.height * CGFloat(shown[idx] / hi)))
                            .frame(maxWidth: .infinity)
                    } else {
                        Capsule().fill(Color.white.opacity(0.12)).frame(width: 3, height: 8).frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Segmented pill (Month / Season)

struct FGRangePill<T: Hashable>: View {
    let options: [T]
    @Binding var selection: T
    let title: (T) -> String
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { o in
                Button {
                    if selection != o { Haptics.select() }
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { selection = o }
                } label: {
                    Text(title(o)).font(.sora(12, .semibold))
                        .foregroundStyle(selection == o ? NX.navy : .white.opacity(0.6))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background { if selection == o { Capsule().fill(NX.cream) } }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == o ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.white.opacity(0.06)))
        .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 1))
    }
}

// MARK: - Glass pill (percentile badge under the gauge)

struct FGGlassPill<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        HStack(spacing: 6) { content }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(.ultraThinMaterial).environment(\.colorScheme, .dark).opacity(0.6))
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
    }
}

// MARK: - Score gauge (300pt, 59 ticks over 300°)

struct FGGauge: View {
    /// 0...1, the real value (0.917 for a .917 save percentage).
    let fraction: Double
    var ticks = 59
    @State private var shown: Double = 0
    var body: some View {
        GeometryReader { geo in
            let r = min(geo.size.width, geo.size.height) / 2
            let current = Int((shown * Double(ticks - 1)).rounded())
            ZStack {
                ForEach(0..<ticks, id: \.self) { i in
                    let t = Double(i) / Double(ticks - 1)
                    let lit = i < current && shown > 0
                    let isCurrent = i == current && shown > 0
                    Capsule()
                        .fill(isCurrent ? NX.cream.opacity(0.92) : (lit ? NX.ice.opacity(0.45 + 0.46 * t) : Color.white.opacity(0.14)))
                        .frame(width: isCurrent ? 4 : 3, height: 18)
                        .offset(y: -r + 23)
                        .rotationEffect(.degrees(-150 + t * 300))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onAppear { withAnimation(.easeOut(duration: 1.1)) { shown = min(max(fraction, 0), 1) } }
        .onChange(of: fraction) { _, f in withAnimation(.easeOut(duration: 0.6)) { shown = min(max(f, 0), 1) } }
        .accessibilityHidden(true)
    }
}

// MARK: - Film thumbnail (52pt, Figma: photo under a royal tint)

struct FGThumb: View {
    var size: CGFloat = 52
    var body: some View {
        Image("HeroPhoto").resizable().scaledToFill()
            .frame(width: size, height: size)
            .overlay(NX.royal.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Status chip (Figma: 10pt semibold on a 14% tint)

struct FGStatusChip: View {
    let status: GameStatus
    var body: some View {
        let c: Color = switch status {
        case .completed: NX.success
        case .inReview, .pending: NX.ice
        case .needsAction: NX.warning
        }
        HStack(spacing: 5) {
            Circle().fill(c).frame(width: 6, height: 6)
            Text(status.rawValue).font(.sora(10, .semibold)).foregroundStyle(c)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(c.opacity(0.14)))
    }
}
