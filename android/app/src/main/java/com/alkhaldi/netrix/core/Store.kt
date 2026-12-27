package com.alkhaldi.netrix.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import java.time.Instant

enum class GameStatus(val title: String) { PENDING("Pending"), IN_REVIEW("In review"), COMPLETED("Completed"), NEEDS_ACTION("Needs action") }

/** One row in History / Recent analysis: an analysed game, or film still being reviewed. */
data class GameEntry(val metrics: GameMetrics? = null, val video: GameVideo? = null) {
    val id get() = metrics?.let { "g-${it.game.id}" } ?: "v-${video!!.id}"
    val title get() = "vs " + (metrics?.game?.opponentName ?: video?.requested?.opponent ?: "Opponent")
    val date: Instant? get() = if (metrics != null) metrics.game.date else DateParse.parse(video?.requested?.date) ?: video?.createdAt
    val status get() = if (metrics != null) GameStatus.COMPLETED else when (video!!.reviewStatus) {
        ReviewStatus.RECEIVED -> GameStatus.PENDING; ReviewStatus.IN_REVIEW -> GameStatus.IN_REVIEW
        ReviewStatus.NEEDS_ATTENTION -> GameStatus.NEEDS_ACTION; ReviewStatus.APPROVED -> GameStatus.COMPLETED
    }
}

data class InboxItem(val id: String, val kind: Kind, val title: String, val body: String, val date: Instant, val route: Route?) {
    enum class Kind { REPORT, REVIEW, ATTENTION, FEEDBACK, SUBMITTED }
}

/** Every page that can be pushed on top of a tab. */
sealed interface Route {
    data class GamePage(val m: GameMetrics) : Route
    data class Request(val v: GameVideo) : Route
    data class Opponent(val name: String) : Route
    enum class Page : Route { SKILLS, PATTERNS, PERIODS, SITUATIONS, REBOUNDS, PUCK, OPPONENTS, ADMIN, PERSONAL, ATHLETE, TEAM, NOTIFICATIONS, ACCOUNT, HELP, INBOX, SCOUT }
}

/** Everything shown for one goalie: their own account, or the goalie a coach picked. */
class GoalieStore {
    var profile by mutableStateOf<Profile?>(null); internal set
    var games by mutableStateOf<List<GameMetrics>>(emptyList()); internal set
    var requests by mutableStateOf<List<GameVideo>>(emptyList()); internal set
    var notes by mutableStateOf<List<CoachNote>>(emptyList()); internal set
    var access by mutableStateOf<GoalieAccess?>(null); internal set
    var approvedFilms by mutableStateOf<List<GameVideo>>(emptyList()); internal set
    var isLoading by mutableStateOf(false); private set
    var hasLoaded by mutableStateOf(false); internal set
    var error by mutableStateOf<AppError?>(null)
    var shotsByGame: Map<String, List<Shot>> = emptyMap(); internal set
    var periodsByGame: Map<String, List<PeriodStatRow>> = emptyMap(); internal set
    var reboundsByGame: Map<String, List<ReboundControl>> = emptyMap(); internal set
    var puckByGame: Map<String, List<PuckRow>> = emptyMap(); internal set
    var goalieId: String? = null; internal set
    private var seenTick by mutableIntStateOf(0)

    suspend fun load(id: String, force: Boolean = false) {
        if (isLoading && goalieId == id) return
        if (!force && hasLoaded && goalieId == id) return
        if (goalieId != id) reset()
        goalieId = id; isLoading = true; error = null
        try {
            coroutineScope {
                val db = Supabase; val u = "eq.$id"
                fun optional(table: String, q: String) = async { quietly { db.select(table, q) } ?: emptyList() }
                val profileQ = async { db.select("profiles", "id=$u&select=*") }
                val gamesQ = async { db.select("Games", "user_id=$u&select=*&order=date.desc") }
                val shotsQ = async { db.select("Shots", "user_id=$u&select=*") }
                val reboundsQ = optional("goalierebound_control", "user_id=$u&select=*")
                val videosQ = optional("game_videos", "user_id=$u&parent_video_id=is.null&select=*&order=created_at.desc")
                val notesQ = optional("coach_notes", "goalie_id=$u&select=*&order=created_at.desc")
                val accessQ = optional("goalie_access", "user_id=$u&select=*")
                val periodsQ = optional("Period Stats", "user_id=$u&select=*")
                val puckQ = optional("puck_playing", "user_id=$u&select=*")
                val p = profileQ.await().firstOrNull()?.let(Profile::of)
                val gameRows = gamesQ.await().map(Game::of)
                val videos = videosQ.await().map(GameVideo::of).filter { it.status != "clip" }
                val shots = shotsQ.await().map(Shot::of).groupBy { it.gameId ?: "" }
                val rebounds = reboundsQ.await().map(ReboundControl::of).groupBy { it.gameId ?: "" }
                val periods = periodsQ.await().map(PeriodStatRow::of).groupBy { it.gameId ?: "" }
                val puck = puckQ.await().map(PuckRow::of).groupBy { it.gameId ?: "" }
                val links = FilmLinks.pending(id, p?.fullName, gameRows, videos)
                val noteRows = notesQ.await().map(CoachNote::of); val accessRow = accessQ.await().firstOrNull()?.let(GoalieAccess::of)
                // The goalie was switched while this was loading: drop the answer.
                if (goalieId != id) return@coroutineScope
                shotsByGame = shots; reboundsByGame = rebounds; periodsByGame = periods; puckByGame = puck
                profile = p; setGames(gameRows)
                requests = videos.filter { it.gameId == null && it.reviewStatus != ReviewStatus.APPROVED } + links.map(GameVideo::of)
                notes = noteRows; access = accessRow; approvedFilms = videos.filter { it.gameId != null }
                hasLoaded = true
            }
        } catch (e: CancellationException) { throw e
        } catch (e: AppError) { if (goalieId == id) error = e
        } catch (e: Exception) { if (goalieId == id) error = AppError(e.message ?: "Something went wrong. Try again.")
        } finally { if (goalieId == id) isLoading = false }
    }
    internal fun setGames(rows: List<Game>) {
        games = rows.map { GameMetrics(it, shotsByGame[it.id] ?: emptyList(), reboundsByGame[it.id] ?: emptyList()) }.sortedByDescending { it.game.date ?: Instant.MIN }
    }
    fun reset() {
        profile = null; games = emptyList(); requests = emptyList(); notes = emptyList(); access = null; approvedFilms = emptyList()
        shotsByGame = emptyMap(); periodsByGame = emptyMap(); reboundsByGame = emptyMap(); puckByGame = emptyMap(); hasLoaded = false; isLoading = false; goalieId = null; error = null
    }

    val entries get() = (requests.map { GameEntry(video = it) } + games.map { GameEntry(metrics = it) }).sortedByDescending { it.date ?: Instant.MIN }
    /** Home's short list: up to two games still being worked on, then the newest reports. */
    val recentEntries get() = entries.let { e -> (e.filter { it.video != null }.take(2) + e.filter { it.metrics != null }).take(3) }

    // Seasons (same rules as the website's season picker)
    private var picked by mutableStateOf(runCatching { Prefs.sp.getString("selectedSeason", null) }.getOrNull())
    var selectedSeason: String? get() = picked; set(v) { picked = v; Prefs.sp.edit().putString("selectedSeason", v).apply() }
    val seasons: List<String> get() {
        val seen = linkedMapOf<String, String>()
        games.forEach { g -> normalizeSeason(g.game.season).takeIf { it.isNotEmpty() }?.let { seen.getOrPut(it) { g.game.season!!.trim() } } }
        return seen.entries.sortedWith(compareByDescending<Map.Entry<String, String>> { seasonRank(it.key) }.thenBy { it.key }).map { it.value }
    }
    val currentSeason: String? get() = when {
        picked == ALL -> ALL
        picked != null && games.any { normalizeSeason(it.game.season) == normalizeSeason(picked) } -> picked
        else -> seasons.firstOrNull()
    }
    val seasonTitle get() = currentSeason?.takeIf { it != ALL } ?: "All games"
    val seasonGames: List<GameMetrics> get() {
        val s = currentSeason?.takeIf { it != ALL } ?: return games
        return normalizeSeason(s).let { k -> games.filter { normalizeSeason(it.game.season) == k } }
    }
    fun games(p: StatPeriod): List<GameMetrics> {
        val days = when (p) { StatPeriod.SEASON -> return seasonGames; StatPeriod.MONTH -> 30L; StatPeriod.WEEK -> 7L }
        val from = Instant.now().minusSeconds(days * 86400)
        return seasonGames.filter { it.game.date?.isAfter(from) == true }
    }
    fun report(m: GameMetrics) = m.game.id.let { GameReport(m, shotsByGame[it] ?: emptyList(), periodsByGame[it] ?: emptyList(), reboundsByGame[it] ?: emptyList(), puckByGame[it] ?: emptyList()) }
    val seasonShots get() = seasonGames.flatMap { shotsByGame[it.game.id] ?: emptyList() }
    val seasonRebounds get() = seasonGames.flatMap { reboundsByGame[it.game.id] ?: emptyList() }
    val seasonPuck get() = seasonGames.flatMap { puckByGame[it.game.id] ?: emptyList() }
    val seasonPeriods get() = seasonGames.flatMap { periodsByGame[it.game.id] ?: emptyList() }
    /** The selected season's games, oldest first (website: gameOverviewGames). */
    val chronologicalSeasonGames get() = seasonGames.sortedWith(compareBy<GameMetrics> { it.game.date ?: Instant.MIN }.thenBy { it.game.id.toLongOrNull() ?: 0 })
    fun note(g: Game) = notes.firstOrNull { it.gameId == g.id }
    val latestNote get() = notes.firstOrNull()
    fun approvedAt(g: Game) = approvedFilms.firstOrNull { it.gameId == g.id }?.approvedAt

    val inbox: List<InboxItem> get() = (games.take(30).map { m ->
        InboxItem("g${m.game.id}", InboxItem.Kind.REPORT, "Report ready", "vs ${m.game.opponentName}" + (m.svPct?.let { " · ${Fmt.pct(it)}% save percentage" } ?: ""),
            approvedAt(m.game) ?: m.game.date ?: Instant.EPOCH, Route.GamePage(m))
    } + requests.map { r ->
        val opp = r.requested?.opponent ?: "your game"; val at = r.createdAt ?: Instant.EPOCH; val to = Route.Request(r)
        when (r.reviewStatus) {
            ReviewStatus.NEEDS_ATTENTION -> InboxItem("r${r.id}", InboxItem.Kind.ATTENTION, "Needs your attention", r.adminNote ?: "The analyst needs something from you for vs $opp.", at, to)
            ReviewStatus.IN_REVIEW -> InboxItem("r${r.id}", InboxItem.Kind.REVIEW, "In review", "An analyst is reviewing vs $opp.", at, to)
            else -> InboxItem("r${r.id}", InboxItem.Kind.SUBMITTED, "Game submitted", "vs $opp is waiting for an analyst.", at, to)
        }
    } + notes.take(20).map { InboxItem("n${it.id}", InboxItem.Kind.FEEDBACK, "Coach feedback", it.text, it.createdAt ?: Instant.EPOCH, null) }).sortedByDescending { it.date }
    val unreadCount: Int get() {
        seenTick
        val seen = Prefs.sp.getLong("inbox.seen.${goalieId ?: ""}", 0)
        return if (seen == 0L) (if (inbox.isEmpty()) 0 else 1) else inbox.count { it.date.toEpochMilli() > seen }
    }
    fun markInboxSeen() { Prefs.sp.edit().putLong("inbox.seen.${goalieId ?: ""}", System.currentTimeMillis()).apply(); seenTick++ }

    companion object {
        const val ALL = "__all__"
        fun normalizeSeason(v: String?) = ShotRules.norm(v).let { if (it == "2026 pre season") "2026 preseason" else it }
        private val rangeRe = Regex("\\d{4}\\s*[-–/]\\s*\\d{2,4}")
        /** Newer seasons rank higher; a "2026-27" range outranks other labels from the same year. */
        fun seasonRank(v: String?): Int {
            val s = normalizeSeason(v); val pre = "preseason" in s
            return (Regex("\\d{4}").find(s)?.value?.toInt() ?: 0) * 10 + (if (pre) 0 else 1) + if (!pre && rangeRe.containsMatchIn((v ?: "").lowercase())) 2 else 0
        }
    }
}
