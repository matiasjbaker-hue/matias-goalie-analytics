import SwiftUI

/// What every abbreviated stat in the app stands for and measures. The definitions follow the
/// website's own formulas (index.html), so the ⓘ never says something the number doesn't do.
struct StatTerm: Identifiable, Hashable {
    let id: String
    let short: String
    let full: String
    let definition: String
}

enum StatGlossary {
    static let svPct = StatTerm(id: "sv", short: "SV%", full: "Save percentage",
        definition: "The share of shots on goal you stopped: saves ÷ shots against. 91.7 means 917 saves for every 1,000 shots.")
    static let xsvPct = StatTerm(id: "xsv", short: "xSV%", full: "Expected save percentage",
        definition: "The save percentage an average goalie would have on the same shots, from the shot model's goal chance for each tagged shot (1 − expected goals ÷ shots). Beat it and you stopped more than the shots predicted.")
    static let gsax = StatTerm(id: "gsax", short: "GSAx", full: "Goals saved above expected",
        definition: "Expected goals against minus the goals you actually allowed on tagged shots. +1.5 means 1.5 fewer goals went in than an average goalie would have allowed on those shots; below zero means more.")
    static let gaa = StatTerm(id: "gaa", short: "GAA", full: "Goals against average",
        definition: "Goals allowed per 60 minutes. Minutes are scaled to your league's game length, so shorter games aren't penalised.")
    static let xga = StatTerm(id: "xga", short: "xGA", full: "Expected goals against",
        definition: "The goals an average goalie would allow on the shots you faced: the sum of every tagged shot's goal chance from the shot model.")
    static let per60 = StatTerm(id: "per60", short: "/ 60", full: "Per 60 minutes",
        definition: "A total scaled to a full 60-minute game, so games of different lengths compare fairly. Shots against / 60 is how busy you were.")
    static let hd = StatTerm(id: "hd", short: "HD SV%", full: "High-danger save percentage",
        definition: "Your save percentage on high-danger shots: from the crease, the slot, the dots and the hash marks, or within 12 feet.")
    static let grades = StatTerm(id: "grade", short: "A+ / A / B / C", full: "Shot grades",
        definition: "Each tagged shot graded by its goal chance in the shot model: A+ is 15% or more, A is 8–15%, B is 3–8%, C is under 3%. A+ and A are the most dangerous chances.")
    static let record = StatTerm(id: "record", short: "W-L-OT", full: "Record: wins, losses, overtime",
        definition: "Games won, lost, and lost in overtime or tied, from the result entered for each game.")
    static let gp = StatTerm(id: "gp", short: "GP", full: "Games played",
        definition: "Analysed games in the range you picked.")
    static let strength = StatTerm(id: "strength", short: "ES / PP / PK", full: "Strength",
        definition: "Even strength (same number of skaters), power play (your team has more) and penalty kill (your team has fewer), from the strength tagged on each shot.")
    static let rebound = StatTerm(id: "rebound", short: "Good rebound %", full: "Good rebound percentage",
        definition: "The share of tracked rebounds you controlled or steered somewhere safe, glove saves included, out of all tracked rebounds.")
    static let svMinusX = StatTerm(id: "svx", short: "SV% − xSV%", full: "Save % above expected",
        definition: "Your save percentage minus the expected save percentage, in percentage points. Above zero means you stopped more than the shots predicted.")
    static let shutout = StatTerm(id: "so", short: "SO", full: "Shutouts",
        definition: "Games where you faced at least one shot and allowed no goals, or the game was marked as a shutout.")

    /// Abbreviations found in a label, most specific first ("Exp SV%" is xSV%, not SV%).
    static func terms(in label: String) -> [StatTerm] {
        var text = label
        var found: [StatTerm] = []
        func take(_ term: StatTerm, _ patterns: [String], caseSensitive: Bool = true) {
            for p in patterns {
                let opts: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
                if text.range(of: p, options: opts) != nil {
                    if !found.contains(term) { found.append(term) }
                    text = text.replacingOccurrences(of: p, with: " ", options: opts)
                }
            }
        }
        take(svMinusX, ["SV% − xSV%", "SV% - xSV%"])
        take(hd, ["HD SV%", "High-danger SV%", "High-Danger SV%", "High-danger"], caseSensitive: false)
        take(xsvPct, ["xSV%", "Expected SV%", "Exp SV%", "Exp. SV%"])
        take(gsax, ["GSAx"])
        take(xga, ["xGA", "Expected GA"])
        take(gaa, ["GAA"])
        take(svPct, ["SV%"])
        take(per60, ["/ 60", "/60"])
        take(record, ["W-L-OT"])
        take(grades, ["A+", "shot grade"], caseSensitive: false)
        take(strength, ["Even strength", "Power play", "Penalty kill"], caseSensitive: false)
        take(rebound, ["Good rebound %", "rebound %"], caseSensitive: false)
        if text.range(of: #"\bGP\b"#, options: .regularExpression) != nil { found.append(gp) }
        if text.range(of: #"\b(PP|PK|ES)\b"#, options: .regularExpression) != nil, !found.contains(strength) { found.append(strength) }
        return found
    }
}

/// The small ⓘ beside an abbreviated stat. Tapping it shows the full name and what it measures.
struct StatInfoButton: View {
    let terms: [StatTerm]
    var tint: Color = .white.opacity(0.45)
    @State private var open = false

    init(_ terms: [StatTerm], tint: Color = .white.opacity(0.45)) { self.terms = terms; self.tint = tint }
    init(label: String, tint: Color = .white.opacity(0.45)) { self.init(StatGlossary.terms(in: label), tint: tint) }

    var body: some View {
        if !terms.isEmpty {
            Button { Haptics.select(); open = true } label: {
                Image(systemName: "info.circle").font(.system(size: 11, weight: .medium)).foregroundStyle(tint)
                    // A finger-sized target around a small icon.
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .padding(.vertical, -8)
            .padding(.horizontal, -6)
            .accessibilityLabel("What is \(terms.map(\.full).joined(separator: ", "))?")
            .popover(isPresented: $open, attachmentAnchor: .point(.top), arrowEdge: .bottom) {
                StatInfoCard(terms: terms)
                    .presentationCompactAdaptation(.popover)
            }
        }
    }
}

struct StatInfoCard: View {
    let terms: [StatTerm]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(terms) { t in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(t.short).font(.sora(13, .bold)).foregroundStyle(NX.ice)
                        Text(t.full).font(.sora(14, .semibold)).foregroundStyle(.white)
                    }
                    Text(t.definition).font(.sora(13)).foregroundStyle(.white.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
        .background(Color(hex: 0x1A1E27))
        .environment(\.colorScheme, .dark)
    }
}

/// A stat's name with its ⓘ when it's abbreviated.
struct StatName: View {
    let text: String
    var font: Font = .sora(12)
    var color: Color = .white.opacity(0.5)
    var body: some View {
        HStack(spacing: 3) {
            Text(text).font(font).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.75)
            StatInfoButton(label: text)
        }
    }
}
