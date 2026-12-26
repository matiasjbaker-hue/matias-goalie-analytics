import SwiftUI
import AVKit

/// Website "Game film" on the game page: the whole game with every tagged shot on the timeline,
/// the shot log beside it (tap to jump; the film starts 4 s before the shot), shot details with a
/// map, each shot's own clip, analyst-flagged moments, and parts the analyst cut are skipped.
struct GameFilmPanel: View {
    let metrics: GameMetrics
    let shots: [Shot]

    @State private var loaded = false
    @State private var fulls: [GameVideo] = []
    @State private var clips: [String: GameVideo] = [:]
    @State private var current: GameVideo?
    @State private var placed: [(shot: Shot, t: Double)] = []
    @State private var player: AVPlayer?
    @State private var playerError: String?
    @State private var now: Double = 0
    @State private var duration: Double = 0
    @State private var observer: Any?
    @State private var detail: PlacedShot?
    @State private var clipCue: FilmCue?
    @State private var watcher: Task<Void, Never>?
    @State private var tried: Set<String> = []

    struct PlacedShot: Identifiable { let id = UUID(); let shot: Shot; let t: Double }

    var body: some View {
        Group {
            if !loaded {
                SkeletonBlock(height: 220)
            } else if let current {
                content(current)
            }
        }
        .task { await load() }
        .onDisappear { player?.pause(); watcher?.cancel(); if let observer { player?.removeTimeObserver(observer) } }
        .sheet(item: $detail) { d in ShotDetailSheet(shot: d.shot, t: d.t, onWatchClip: { watchClip(d.shot) }) }
        .fullScreenCover(item: $clipCue) { FilmPlayerView(cue: $0) }
    }

    // MARK: Layout

    private func content(_ full: GameVideo) -> some View {
        let goals = placed.filter { $0.shot.isGoal }.count
        let unplaced = shots.count - placed.count
        let parts = partVideos
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Game film").font(.fgSection).foregroundStyle(.white)
                Spacer()
            }
            if parts.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    FGRangePill(options: parts.map(\.id.value), selection: Binding(get: { full.id.value }, set: { id in
                        if let v = parts.first(where: { $0.id.value == id }) { Task { await choose(v) } }
                    }), title: { id in "Part \((parts.firstIndex { $0.id.value == id } ?? 0) + 1)" })
                }
            }
            Text(placed.isEmpty ? "The full game. Tagged shots appear on the timeline once they're linked to this video."
                 : "\(placed.count) tagged shot\(placed.count == 1 ? "" : "s") on the timeline (\(placed.count - goals) saves, \(goals) goal\(goals == 1 ? "" : "s")).\(unplaced > 0 ? " \(unplaced) shot\(unplaced == 1 ? " isn't" : "s aren't") linked to the film." : "")")
                .font(.sora(13)).foregroundStyle(.white.opacity(0.65))

            // Player (16:9)
            Color.black.aspectRatio(16 / 9, contentMode: .fit).overlay {
                if let player {
                    VideoPlayer(player: player)
                } else if let playerError {
                    VStack(spacing: 10) {
                        Label(playerError, systemImage: "exclamationmark.circle").font(.sora(13)).foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                        Button("Try again") { self.playerError = nil; tried = []; Task { await startPlayer(full) } }
                            .font(.sora(13, .semibold)).foregroundStyle(NX.ice)
                    }
                    .padding()
                } else {
                    Button { Task { await startPlayer(full) } } label: {
                        GeometryReader { g in
                            ZStack {
                                Image("HeroPhoto").resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).clipped()
                                    .overlay(NX.royal.opacity(0.55))
                                Image(systemName: "play.circle.fill").font(.system(size: 54)).foregroundStyle(.white)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Play the game film")
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.1)))

            timeline(full)

            if !full.flags.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    FGCardLabel(text: "Moments to review (\(full.flags.count))")
                    Text("Flagged for film sessions: not always a shot. Each one starts a few seconds before.")
                        .font(.nxCaption).foregroundStyle(NX.textMuted)
                    ForEach(Array(full.flags.enumerated()), id: \.offset) { _, f in
                        Button { jump(f.t) } label: {
                            HStack(spacing: 10) {
                                Text(clock(f.t)).font(.sora(12, .semibold)).foregroundStyle(NX.warning).monospacedDigit()
                                Text(f.note.isEmpty ? "Moment" : f.note).font(.sora(13)).foregroundStyle(.white).lineLimit(2)
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .fgCard(padding: 16)
            }

            // Shot log
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    FGCardLabel(text: "Shot log")
                    Spacer()
                    Text("\(placed.count) shots").font(.sora(12)).foregroundStyle(.white.opacity(0.5))
                }
                .padding(.bottom, 8)
                if placed.isEmpty {
                    Text("No shots linked to the film yet.").font(.sora(13)).foregroundStyle(.white.opacity(0.6)).padding(.vertical, 8)
                }
                ForEach(Array(placed.enumerated()), id: \.offset) { i, x in
                    shotRow(x.shot, x.t)
                    if i < placed.count - 1 { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }
                }
            }
            .fgCard(padding: 16)
        }
    }

    private func shotRow(_ s: Shot, _ t: Double) -> some View {
        let isCurrent = now >= t - 4 && now <= t + 3 && player != nil
        return HStack(spacing: 10) {
            Button { jump(t); detail = PlacedShot(shot: s, t: t) } label: {
                HStack(spacing: 10) {
                    Text(clock(t)).font(.sora(12, .semibold)).foregroundStyle(NX.ice).monospacedDigit().frame(width: 52, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.isGoal ? "Goal" : "Save").font(.sora(14, .semibold)).foregroundStyle(s.isGoal ? NX.error : .white)
                        Text(subtitle(s)).font(.sora(12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if s.gameVideoId != nil {
                Button { watchClip(s) } label: {
                    Image(systemName: "play.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 32, height: 32).background(Circle().fill(Color.white.opacity(0.1)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Watch clip")
            }
        }
        .padding(.vertical, 9)
        .background(isCurrent ? NX.ice.opacity(0.08) : .clear)
        .accessibilityElement(children: .combine)
    }

    private func subtitle(_ s: Shot) -> String {
        var parts = ["P\(s.period ?? "?")"]
        let z = ShotRules.zoneDisplay(s); if !z.isEmpty { parts.append(z) }
        if let g = s.grade { parts.append(g + (s.xg.map { String(format: " (xG %.2f)", $0) } ?? "")) }
        return parts.joined(separator: " · ")
    }

    private func timeline(_ full: GameVideo) -> some View {
        let d = max(duration, full.durationSeconds ?? 0, (placed.map(\.t).max() ?? 0) + 30)
        return GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08)).frame(height: 8)
                ForEach(Array(full.cuts.enumerated()), id: \.offset) { _, r in
                    Rectangle().fill(Color.white.opacity(0.18))
                        .frame(width: max(2, w * (min(r.upperBound, d) - r.lowerBound) / d), height: 8)
                        .offset(x: w * r.lowerBound / d)
                }
                ForEach(Array(placed.enumerated()), id: \.offset) { _, x in
                    Capsule().fill(x.shot.isGoal ? NX.error : NX.success)
                        .frame(width: 3, height: x.shot.isGoal ? 22 : 16)
                        .offset(x: w * min(1, x.t / d) - 1.5)
                        .onTapGesture { jump(x.t); detail = PlacedShot(shot: x.shot, t: x.t) }
                }
                ForEach(Array(full.flags.enumerated()), id: \.offset) { _, f in
                    Image(systemName: "flag.fill").font(.system(size: 9)).foregroundStyle(NX.warning)
                        .offset(x: w * min(1, f.t / d) - 4, y: -14)
                }
                if player != nil {
                    Rectangle().fill(.white).frame(width: 2, height: 26).offset(x: w * min(1, now / d) - 1)
                }
            }
            .frame(height: 30)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { v in seek(max(0, min(d, Double(v.location.x / w) * d))) })
        }
        .frame(height: 30)
        .accessibilityLabel("Film timeline with \(placed.count) shots. Tap to jump.")
    }

    // MARK: Data

    private var partVideos: [GameVideo] {
        fulls.filter { v in v.parentVideoId != nil || fulls.contains { $0.parentVideoId == v.id.value } }
            .sorted { ($0.partOrder ?? .infinity, $0.createdAt ?? .distantPast) < ($1.partOrder ?? .infinity, $1.createdAt ?? .distantPast) }
    }

    private func load() async {
        guard !loaded else { return }
        let gid = metrics.game.id.value
        #if DEBUG
        if AppState.debugScreen != nil {
            let sample: [GameVideo] = (try? JSONDecoder().decode([GameVideo].self, from: Data(#"[{"id":\#(499 + (Int(gid) ?? 1)),"game_id":\#(gid),"status":"ready","review_status":"approved","duration_seconds":4200,"period_marks":{"_flags":[{"t":1830,"note":"Post integration on the wraparound"}],"_cuts":[[1300,1600]]}}]"#.utf8))) ?? []
            fulls = sample; current = sample.first; if let c = current { placed = place(c) }; loaded = true; return
        }
        #endif
        let videos: [GameVideo] = (try? await SupabaseClient.shared.select("game_videos", query: "game_id=eq.\(gid)&select=*&order=created_at.asc")) ?? []
        fulls = videos.filter { ($0.status ?? "") != "clip" && ($0.reviewStatusRaw ?? "approved") == "approved" }
        clips = Dictionary(videos.filter { $0.status == "clip" }.map { ($0.id.value, $0) }, uniquingKeysWith: { a, _ in a })
        // The full video the shots were tagged on (most shots placed wins); a split upload shows one part at a time.
        var best = fulls.last(where: { $0.storagePath != nil }) ?? fulls.last, bestList = best.map(place) ?? []
        for v in fulls { let l = place(v); if l.count > bestList.count { best = v; bestList = l } }
        if partVideos.count > 1 { best = partVideos.first; bestList = best.map(place) ?? [] }
        current = best
        placed = bestList
        loaded = true
    }

    private func place(_ v: GameVideo) -> [(shot: Shot, t: Double)] {
        shots.compactMap { s in FilmTiming.time(of: s, in: v, clips: clips).map { (s, $0) } }.sorted { $0.t < $1.t }
    }

    private func choose(_ v: GameVideo) async {
        player?.pause(); if let observer { player?.removeTimeObserver(observer) }
        player = nil; observer = nil; now = 0; duration = 0
        current = v
        placed = place(v)
    }

    // MARK: Playback

    private func startPlayer(_ full: GameVideo) async {
        tried.insert(full.id.value)
        do {
            let url = try await APIClient.watchURL(gameVideoId: full.id.value)
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            let p = AVPlayer(url: url)
            observer = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { t in
                let sec = t.seconds
                Task { @MainActor in
                    now = sec
                    if let d = p.currentItem?.duration.seconds, d.isFinite { duration = d }
                    // Skip the parts the analyst cut (warm-up, intermissions).
                    if p.rate > 0, let cut = full.cuts.first(where: { sec >= $0.lowerBound && sec < $0.upperBound - 0.05 }) {
                        p.seek(to: CMTime(seconds: cut.upperBound, preferredTimescale: 600))
                    }
                }
            }
            watcher?.cancel()
            watcher = FilmPlayback.watch(p.currentItem) { message in
                p.pause()
                if !tryAnotherCopy(after: full) { player = nil; playerError = message }
            }
            player = p
            p.play()
        } catch {
            if !tryAnotherCopy(after: full) { playerError = error.localizedDescription }
        }
    }

    /// A game can have more than one copy of its film (a re-upload). If the one picked won't
    /// play, try the next copy before showing an error. Split films (Part 1, Part 2) are
    /// different footage, so they aren't swapped.
    private func tryAnotherCopy(after failed: GameVideo) -> Bool {
        guard partVideos.count <= 1,
              let next = fulls.reversed().first(where: { !tried.contains($0.id.value) && $0.storagePath != nil }) else { return false }
        Task {
            await choose(next)
            await startPlayer(next)
        }
        return true
    }

    /// Website goFilmJump: start 4 seconds before the shot.
    private func jump(_ t: Double) { seek(max(0, t - 4)) }

    private func seek(_ t: Double) {
        guard let current else { return }
        Haptics.select()
        if let player {
            player.seek(to: CMTime(seconds: t, preferredTimescale: 600)); player.play()
        } else {
            Task {
                await startPlayer(current)
                await player?.seek(to: CMTime(seconds: t, preferredTimescale: 600))
            }
        }
    }

    private func watchClip(_ s: Shot) {
        guard let v = s.gameVideoId else { return }
        player?.pause()
        // If the clip won't load, the full-game film plays the same moment (4 s before the shot).
        let t = current.flatMap { FilmTiming.time(of: s, in: $0, clips: clips) }
        clipCue = FilmCue(videoId: v, start: s.clipStart ?? 0, title: "\(s.isGoal ? "Goal" : "Save") · P\(s.period ?? "?")",
                          fallbackVideoId: t == nil ? nil : current?.id.value, fallbackStart: max(0, (t ?? 0) - 4))
    }

    private func clock(_ s: Double) -> String {
        let t = Int(s)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}

/// Website goFilmSelect detail: the facts about one shot and where it came from.
struct ShotDetailSheet: View {
    let shot: Shot
    let t: Double?
    let onWatchClip: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let s = shot
        let flags = [(s.rush, "Rush"), (s.isReboundShot, "Rebound"), (s.screened, "Screened"), (s.breakaway, "Breakaway"),
                     (s.crossIce, "Royal road"), (s.deflection, "Deflection")].filter(\.0).map(\.1)
        let facts: [(String, String)] = [
            ("Result", s.isGoal ? "Goal" : "Save"),
            ("Time in film", t.map(clock) ?? "—"),
            ("Period", s.period.map { $0.uppercased() == "OT" ? "OT" : "P\($0)" } ?? "—"),
            ("Strength", s.strength ?? "—"),
            ("Location", ShotRules.zoneDisplay(s).isEmpty ? "—" : ShotRules.zoneDisplay(s)),
            ("Shot type", s.shotTypeRaw ?? "—"),
            ("Release", s.releaseType.flatMap { ShotRules.releaseLabel[$0] } ?? "—"),
            ("Shot quality", s.grade.map { $0 + (s.xg.map { String(format: " (xG %.2f)", $0) } ?? "") } ?? "—"),
            ("Situation", flags.isEmpty ? "—" : flags.joined(separator: ", ")),
        ]
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(t.map { "Shot at \(clock($0))" } ?? "Shot details").font(.sora(20, .semibold)).foregroundStyle(.white)
                    Spacer()
                    CircleIconButton(systemName: "xmark") { dismiss() }.accessibilityLabel("Close")
                }
                VStack(spacing: 0) {
                    ForEach(Array(facts.enumerated()), id: \.offset) { i, f in
                        HStack {
                            Text(f.0).font(.sora(13)).foregroundStyle(.white.opacity(0.6))
                            Spacer()
                            Text(f.1).font(.sora(14, .semibold))
                                .foregroundStyle(f.0 == "Result" ? (s.isGoal ? NX.error : NX.success) : .white)
                                .multilineTextAlignment(.trailing)
                        }
                        .padding(.vertical, 10)
                        if i < facts.count - 1 { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }
                    }
                }
                .fgCard(padding: 16)
                VStack(alignment: .leading, spacing: 10) {
                    ShotMapView(shots: s.locX != nil ? [s] : [], showLabels: true)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    Text(s.locX.map { x in "Released \(String(format: "%.1f", (hypot(x, s.locY ?? 0) * 10).rounded() / 10)) ft from the net." } ?? "No release point tagged for this shot.")
                        .font(.nxCaption).foregroundStyle(NX.textMuted)
                }
                .fgCard(padding: 16)
                if s.gameVideoId != nil {
                    Button("Watch clip") { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { onWatchClip() } }
                        .buttonStyle(.nxPrimary)
                }
            }
            .padding(NX.margin)
        }
        .background(FG.base)
        .presentationDetents([.large])
        .presentationBackground(FG.base)
    }

    private func clock(_ s: Double) -> String {
        let t = Int(s)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}
