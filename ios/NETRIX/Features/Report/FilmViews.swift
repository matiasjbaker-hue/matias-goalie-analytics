import SwiftUI
import AVKit
import Combine

/// What to play: a film (game video id) from a given second.
struct FilmCue: Identifiable, Hashable {
    let id = UUID()
    let videoId: String
    let start: Double
    let title: String
    /// The same moment in the full game film, played if the clip itself can't be.
    var fallbackVideoId: String? = nil
    var fallbackStart: Double = 0
}

/// Watches an AVPlayer item and reports why it failed, in words a person can act on.
enum FilmPlayback {
    @MainActor
    static func watch(_ item: AVPlayerItem?, onFail: @escaping @MainActor (String) -> Void) -> Task<Void, Never>? {
        guard let item else { return nil }
        return Task { @MainActor in
            for await status in item.publisher(for: \.status).values {
                if status == .failed {
                    let reason = (item.error as NSError?)?.localizedFailureReason ?? item.error?.localizedDescription ?? ""
                    onFail("This video couldn't play on iPhone." + (reason.isEmpty ? "" : " \(reason)"))
                    return
                }
                if status == .readyToPlay { return }
            }
        }
    }
}

/// Film section of a game report: the full game, every goal against, and coach moments.
struct GameFilmSection: View {
    let metrics: GameMetrics
    @EnvironmentObject private var store: GoalieStore
    @State private var films: [GameVideo] = []
    @State private var moments: [CoachMoment] = []
    @State private var loaded = false
    @State private var cue: FilmCue?

    var body: some View {
        Group {
            if !loaded {
                SkeletonBlock(height: 56)
            } else if films.isEmpty && metrics.goalClips.isEmpty {
                EmptyView()
            } else {
                VStack(alignment: .leading, spacing: NX.S.m) {
                    SectionHeader(title: "Film")
                    if let first = films.first {
                        Button { cue = FilmCue(videoId: first.id.value, start: 0, title: "vs \(metrics.game.opponentName)") } label: {
                            HStack(spacing: NX.S.m) {
                                FilmThumb(size: 52)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Watch full game").font(.sora(15, .semibold)).foregroundStyle(.white)
                                    Text(films.count > 1 ? "\(films.count) parts" : "Game film").font(.nxCaption).foregroundStyle(NX.textMuted)
                                }
                                Spacer()
                                Image(systemName: "play.circle.fill").font(.system(size: 28)).foregroundStyle(NX.ice)
                            }
                        }
                        .buttonStyle(.plain)
                        .nxCard(padding: 12, radius: 20)
                    }
                    if !metrics.goalClips.isEmpty {
                        Overline("Goals against", color: NX.textMuted).padding(.top, 4)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: NX.S.s) {
                                ForEach(Array(metrics.goalClips.enumerated()), id: \.offset) { i, clip in
                                    Button {
                                        cue = FilmCue(videoId: clip.videoId, start: max(0, clip.start - 4), title: "Goal \(i + 1)")
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            ZStack {
                                                RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.06))
                                                Image(systemName: "play.fill").foregroundStyle(.white)
                                            }
                                            .frame(width: 124, height: 72)
                                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(NX.borderSubtle))
                                            Text(timeLabel(clip.start)).font(.sora(12, .semibold)).foregroundStyle(NX.ice)
                                            Text("Goal \(i + 1)\(clip.period.map { " · P\($0)" } ?? "")").font(.nxCaption).foregroundStyle(NX.textSecondary)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Play goal \(i + 1)")
                                }
                            }
                        }
                    }
                    if !moments.isEmpty {
                        Overline("Coach moments", color: NX.textMuted).padding(.top, 4)
                        VStack(spacing: 0) {
                            ForEach(moments) { m in
                                Button {
                                    if let v = m.gameVideoId { cue = FilmCue(videoId: v, start: max(0, m.seconds - 5), title: m.title ?? "Coach moment") }
                                } label: {
                                    HStack(spacing: NX.S.m) {
                                        Text(timeLabel(m.seconds)).font(.sora(12, .semibold)).foregroundStyle(NX.ice).frame(width: 54, alignment: .leading)
                                        Text(m.title ?? "Moment").font(.nxBody).foregroundStyle(.white).lineLimit(2)
                                        Spacer()
                                        Image(systemName: "play.fill").font(.system(size: 11)).foregroundStyle(NX.textMuted)
                                    }
                                    .padding(.vertical, 12)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, NX.S.l)
                        .nxCard(padding: 0, radius: 20)
                    }
                }
            }
        }
        .task { await load() }
        .fullScreenCover(item: $cue) { FilmPlayerView(cue: $0) }
    }

    private func timeLabel(_ s: Double) -> String {
        let t = Int(s)
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }

    private func load() async {
        guard !loaded else { return }
        let gid = metrics.game.id.value
        let db = SupabaseClient.shared
        films = (try? await db.select("game_videos",
            query: "game_id=eq.\(gid)&or=(status.is.null,status.neq.clip)&select=*&order=part_order.asc.nullsfirst,created_at.asc")) ?? []
        if let goalie = store.goalieId {
            moments = (try? await db.select("coach_moments", query: "goalie_id=eq.\(goalie)&game_id=eq.\(gid)&select=*&order=t_seconds.asc")) ?? []
        }
        loaded = true
    }
}

/// Full-screen player: fetches a short-lived signed link, then streams from the cue point. If the
/// clip can't be played and the shot is on the full game film, it plays that moment instead.
struct FilmPlayerView: View {
    let cue: FilmCue
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var error: String?
    @State private var note: String?
    @State private var watcher: Task<Void, Never>?
    @State private var attempt = 0

    var body: some View {
        // The close button gets its own bar above the video, so it never sits on the player's controls.
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    CircleIconButton(systemName: "xmark") { player?.pause(); dismiss() }.accessibilityLabel("Close")
                    Text(cue.title).font(.nxLabel).foregroundStyle(.white).lineLimit(1)
                    Spacer()
                }
                if let note { Text(note).font(.nxCaption).foregroundStyle(.white.opacity(0.7)).padding(.leading, 4) }
            }
            .padding(.horizontal, NX.margin).padding(.vertical, 8)
            ZStack {
            if let player, error == nil {
                VideoPlayer(player: player)
            } else if let error {
                VStack(spacing: NX.S.m) {
                    Image(systemName: "exclamationmark.circle").font(.system(size: 28)).foregroundStyle(NX.error)
                    Text(error).font(.nxBody).foregroundStyle(.white).multilineTextAlignment(.center)
                    Button("Try again") { self.error = nil; player = nil; attempt += 1 }
                        .font(.nxLabel).foregroundStyle(NX.ice).padding(.top, 4)
                }
                .padding(NX.S.x3).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.black.ignoresSafeArea())
        .task(id: attempt) { await start() }
        .onDisappear { player?.pause(); watcher?.cancel() }
    }

    private func start() async {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        do {
            try await play(cue.videoId, at: cue.start)
        } catch let clipError {
            // The clip didn't load: fall back to the same moment in the full game film.
            if let full = cue.fallbackVideoId, full != cue.videoId {
                do {
                    try await play(full, at: cue.fallbackStart)
                    note = "Playing this moment from the full game film."
                    return
                } catch {}
            }
            self.error = clipError.localizedDescription
            Haptics.error()
        }
    }

    private func play(_ videoId: String, at start: Double) async throws {
        let url = try await APIClient.watchURL(gameVideoId: videoId)
        let p = AVPlayer(url: url)
        if start > 0 { await p.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }
        watcher?.cancel()
        watcher = FilmPlayback.watch(p.currentItem) { message in
            p.pause()
            if let full = cue.fallbackVideoId, full != videoId {
                Task {
                    do { try await play(full, at: cue.fallbackStart); note = "Playing this moment from the full game film." }
                    catch { self.error = message }
                }
            } else {
                self.error = message
            }
        }
        player = p
        p.play()
    }
}
