package com.alkhaldi.netrix.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import java.time.Instant
import java.util.UUID

enum class Role { goalie, coach, admin }

data class Profile(
    val id: String, val fullName: String?, val role: Role, val team: String?, val season: String?, val birthYear: Int?,
    val catches: String?, val heightIn: Int?, val weightLbs: Int?, val level: String?, val league: String?, val avatarURL: String?,
) {
    private val parts get() = (fullName ?: "").split(" ").filter { it.isNotEmpty() }
    val firstName get() = parts.firstOrNull() ?: ""
    val lastName get() = parts.drop(1).joinToString(" ")
    val initials get() = parts.take(2).joinToString("") { it.first().uppercase() }.ifEmpty { "N" }
    /** The onboarding steps fill these; an account without them is sent through setup. */
    val needsSetup get() = role == Role.goalie && (catches == null || team.isNullOrEmpty())

    companion object {
        fun of(o: JsonObject) = Profile(o.str("id") ?: "", o.str("full_name"), Role.entries.firstOrNull { it.name == o.str("role") } ?: Role.goalie,
            o.str("team"), o.str("season"), o.int("birth_year"), o.str("catches"), o.int("height_in"), o.int("weight_lbs"),
            o.str("level"), o.str("league"), o.str("avatar_url"))
    }
}

data class Game(
    val id: String, val userId: String?, val dateString: String?, val opponent: String?, val homeAway: String?, val teamGoals: Int?,
    val opponentGoals: Int?, val shotsAgainst: Int?, val saves: Int?, val goalsAgainst: Int?, val minutesPlayed: Double?,
    val gameLength: Double?, val season: String?, val team: String?, val result: String?, val shutoutFlag: Boolean,
) {
    val date: Instant? = DateParse.parse(dateString)
    val opponentName get() = opponent?.takeIf { it.isNotEmpty() } ?: "Opponent"

    companion object {
        private fun firstNonZero(vararg v: Int?) = v.firstOrNull { it != null && it != 0 }
        /** Same field fallbacks as the website (gameShots / gameSaves / gameGoals / gameMinutes). */
        fun of(o: JsonObject) = Game(
            o.str("id") ?: UUID.randomUUID().toString(), o.str("user_id"), o.str("date"), o.str("opponent"), o.str("home_away"),
            o.int("team_goals"), o.int("opponent goals") ?: o.int("opponent_goals"),
            firstNonZero(o.int("shots"), o.int("shots_against"), o.int("shots_faced")), o.int("saves") ?: o.int("save_count"),
            firstNonZero(o.int("goals_against"), o.int("goals"), o.int("ga")) ?: o.int("goals_against"),
            listOf("minutes", "minutes_played", "goalie_minutes").firstNotNullOfOrNull { k -> o.dbl(k)?.takeIf { it > 0 } },
            o.dbl("game_length"), o.str("season"), o.str("team"),
            listOf("result", "outcome").firstNotNullOfOrNull { k -> o.str(k)?.takeIf { it.isNotEmpty() } }, o.siteBool("shutout"))
    }
}

data class Shot(
    val id: String?, val shotId: String?, val gameId: String?, val outcome: String?, val xg: Double?, val grade: String?,
    val rebound: String?, val strength: String?, val period: String?, val gameVideoId: String?, val clipStart: Double?, val clipEnd: Double?,
    val rush: Boolean, val screened: Boolean, val breakaway: Boolean, val crossIce: Boolean, val deflection: Boolean, val isReboundShot: Boolean,
    val shotTypeRaw: String?, val location: String?, val locX: Double?, val locY: Double?, val distance: Double, val releaseType: String?,
    val oneTimerFlag: Boolean, val passLowToHigh: Boolean, val doubleRoyalRoad: Boolean, val tripleRoyalRoad: Boolean,
    val turnoverShot: Boolean, val drawShot: Boolean, val prePassLocation: String?, val prePassX: Double?, val prePassY: Double?,
    val reboundTag: String?, val possessionSeconds: Double?, val isGoal: Boolean,
) {
    val shotType get() = ShotRules.norm(shotTypeRaw)
    val shotKey get() = shotId ?: id ?: ""
    val isOneTimer get() = releaseType == "one_timer" || shotType == "one timer" || oneTimerFlag
    /** Website releaseCategory: explicit tag first, else possession time against a 2 s threshold. */
    val releaseCategory get() = when {
        releaseType == "extended_possession" -> "extended"
        releaseType in setOf("one_timer", "catch_and_release", "quick_release") -> "quick"
        possessionSeconds != null -> if (possessionSeconds > 2) "extended" else "quick"
        else -> "unknown"
    }
    /** Any royal road tag (old triple tags still count). */
    val isRoyalRoad get() = crossIce || doubleRoyalRoad || tripleRoyalRoad
    val reboundKind: String? get() {
        val t = reboundTag?.takeIf { it.isNotEmpty() } ?: return null
        return when {
            t.endsWith("_goal") -> "goal"
            t == "glove_caught" || t.endsWith("_good") -> "good"
            t == "glove_rebound" || t.endsWith("_bad") -> "bad"
            else -> null
        }
    }
    val reboundZone get() = reboundTag?.let { t -> listOf("glove", "blocker", "midsection", "pad_stick").firstOrNull { t.startsWith(it) } }
    /** Website isHighDanger: within 12 ft, or a crease / slot / hashmark / dot location. */
    val isHighDangerByLocation: Boolean get() {
        if (distance > 0 && distance <= 12) return true
        val l = ShotRules.norm(location)
        return l == "crease" || l == "dot" || "slot" in l || "hash" in l || l == "high danger"
    }
    val isHighDanger get() = grade == "A+" || grade == "A"

    companion object {
        fun of(o: JsonObject): Shot {
            fun first(vararg k: String) = k.firstNotNullOfOrNull { n -> o.str(n)?.takeIf { it.isNotEmpty() } }
            fun pair(a: String, b: String): Pair<Double?, Double?> {
                val x = o.dbl(a); val y = o.dbl(b)
                return if (x != null && y != null && x.isFinite() && y.isFinite()) x to y else null to null
            }
            val loc = pair("loc_x", "loc_y"); val pre = pair("pre_pass_x", "pre_pass_y")
            return Shot(o.str("id"), o.str("shot_id"), o.str("game_id"), o.str("outcome"), o.dbl("xg"), o.str("xg_grade"), o.str("rebound"),
                o.str("strength"), o.str("period"), o.str("game_video_id"), o.dbl("clip_start_seconds"), o.dbl("clip_end_seconds"),
                o.siteBool("rush"), o.siteBool("screened"), o.siteBool("breakaway"), o.siteBool("cross_ice"), o.siteBool("deflection"),
                o.siteBool("rebound") || o.siteBool("is_rebound") || o.siteBool("rebound_shot"),
                first("shot_type", "type"), first("location", "shot_location"), loc.first, loc.second,
                listOf("distance", "shot_distance").firstNotNullOfOrNull { k -> o.dbl(k)?.takeIf { it != 0.0 } } ?: 0.0, o.str("release_type"),
                o.siteBool("one_timer"), o.siteBool("pass_low_to_high"), o.siteBool("double_royal_road"), o.siteBool("triple_royal_road"),
                o.siteBool("turnover_shot"), o.siteBool("draw_shot"), o.str("pre_pass_location"), pre.first, pre.second,
                o.str("rebound_tag"), o.dbl("possession_duration_seconds"),
                listOf("outcome", "result", "shot_result", "event").any { (o.str(it) ?: "").trim().lowercase() == "goal" })
        }
    }
}

data class CoachMoment(val id: String, val gameId: String?, val gameVideoId: String?, val seconds: Double, val title: String?, val authorName: String?) {
    companion object { fun of(o: JsonObject) = CoachMoment(o.str("id") ?: UUID.randomUUID().toString(), o.str("game_id"), o.str("game_video_id"), o.dbl("t_seconds") ?: 0.0, o.str("title"), o.str("author_name")) }
}

data class ReboundControl(
    val gameId: String?, val gloveCaught: Int, val gloveRebound: Int, val gloveGoal: Int, val blockerGood: Int, val blockerBad: Int, val blockerGoal: Int,
    val midsectionGood: Int, val midsectionBad: Int, val midsectionGoal: Int, val padStickGood: Int, val padStickBad: Int, val padStickGoal: Int,
) {
    // Website getReboundTotals(): glove catches count as good, glove rebounds as bad.
    val good get() = gloveCaught + blockerGood + midsectionGood + padStickGood
    val bad get() = gloveRebound + blockerBad + midsectionBad + padStickBad
    val goalsFromRebounds get() = blockerGoal + midsectionGoal + padStickGoal + gloveGoal
    companion object {
        fun of(o: JsonObject): ReboundControl {
            fun n(k: String) = o.int(k) ?: 0
            return ReboundControl(o.str("game_id"), n("glove_caught"), n("glove_rebound"), n("glove_goal"), n("blocker_good"), n("blocker_bad"), n("blocker_goal"),
                n("midsection_good"), n("midsection_bad"), n("midsection_goal"), n("pad_stick_good"), n("pad_stick_bad"), n("pad_stick_goal"))
        }
    }
}

@Serializable
data class RequestedGame(
    val date: String? = null, val opponent: String? = null, val home_away: String? = null, val team_goals: Int? = null, val opponent_goals: Int? = null,
    val season: String? = null, val goalie_note: String? = null, val focus_areas: List<String>? = null, val shots_faced: Int? = null,
    val saves: Int? = null, val minutes_played: Int? = null, val capture: Map<String, String>? = null,
)

enum class ReviewStatus(val raw: String) { RECEIVED("received"), IN_REVIEW("in_review"), APPROVED("approved"), NEEDS_ATTENTION("needs_attention") }

/** The parts of game_videos.period_marks the film player uses. */
data class PeriodMarks(val times: Map<String, Double> = emptyMap(), val cuts: List<ClosedRange<Double>> = emptyList(), val flags: List<Pair<Double, String>> = emptyList()) {
    companion object {
        fun of(o: JsonObject?): PeriodMarks {
            if (o == null) return PeriodMarks()
            val t = o.obj("_published")?.obj("times")
            return PeriodMarks(
                t?.keys?.mapNotNull { k -> t.dbl(k)?.takeIf { it.isFinite() }?.let { k to it } }?.toMap() ?: emptyMap(),
                o.arr("_cuts")?.mapNotNull { c ->
                    val v = (c as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.doubleOrNull } ?: return@mapNotNull null
                    if (v.size >= 2 && v[1] > v[0]) v[0]..v[1] else null
                }?.sortedBy { it.start } ?: emptyList(),
                o.arr("_flags")?.mapNotNull { f -> (f as? JsonObject)?.let { x -> x.dbl("t")?.let { it to (x.str("note") ?: "") } } }?.sortedBy { it.first } ?: emptyList())
        }
    }
}

data class GameVideo(
    val id: String, val userId: String? = null, val gameId: String? = null, val requested: RequestedGame? = null, val status: String? = null,
    val reviewStatusRaw: String? = null, val createdAt: Instant? = null, val approvedAt: Instant? = null, val adminNote: String? = null,
    val parentVideoId: String? = null, val storagePath: String? = null, val durationSeconds: Double? = null, val partOrder: Double? = null,
    val marks: PeriodMarks = PeriodMarks(), val link: FilmLink? = null,
) {
    val reviewStatus get() = ReviewStatus.entries.firstOrNull { it.raw == reviewStatusRaw } ?: ReviewStatus.RECEIVED
    companion object {
        fun of(o: JsonObject) = GameVideo(o.str("id") ?: UUID.randomUUID().toString(), o.str("user_id"), o.str("game_id"),
            o.obj("requested_game")?.let { runCatching { json.decodeFromJsonElement<RequestedGame>(it) }.getOrNull() },
            o.str("status"), o.str("review_status"), DateParse.parse(o.str("created_at")), DateParse.parse(o.str("approved_at")), o.str("admin_note"),
            o.str("parent_video_id"), o.str("storage_path"), o.dbl("duration_seconds"), o.dbl("part_order"), PeriodMarks.of(o.obj("period_marks")))
        /** A film link shown as a pending game. */
        fun of(l: FilmLink) = GameVideo(l.requestId, requested = RequestedGame(l.date, l.opponent, team_goals = l.teamGoals, opponent_goals = l.opponentGoals),
            status = "link", reviewStatusRaw = "received", createdAt = l.created, link = l)
    }
}

data class CoachNote(val id: String, val text: String, val gameId: String?, val createdAt: Instant?) {
    companion object { fun of(o: JsonObject) = CoachNote(o.str("id") ?: UUID.randomUUID().toString(), o.str("text") ?: "", o.str("game_id"), DateParse.parse(o.str("created_at"))) }
}

data class GoalieAccess(val plan: String?, val status: String?, val gameCredits: Int?, val accessUntil: Instant?) {
    val isActive get() = status in setOf("comp", "trial", "active") && (accessUntil == null || accessUntil.isAfter(Instant.now()))
    companion object { fun of(o: JsonObject) = GoalieAccess(o.str("plan"), o.str("status"), o.int("game_credits"), DateParse.parse(o.str("access_until"))) }
}

data class PeriodStatRow(val gameId: String?, val period: String?, val shotsAgainst: Int, val saves: Int, val goalsAgainst: Int) {
    companion object {
        fun of(o: JsonObject): PeriodStatRow {
            fun nz(vararg k: String) = k.firstNotNullOfOrNull { n -> o.int(n)?.takeIf { it != 0 } } ?: 0
            return PeriodStatRow(o.str("game_id"), o.str("period") ?: o.str("period_number"), nz("shots", "shots_against", "shots_faced"), o.int("saves") ?: 0, nz("goals_against", "goals", "ga"))
        }
    }
}

data class PuckRow(val gameId: String?, val values: Map<String, Double>) {
    fun n(k: String) = values[k] ?: 0.0
    companion object {
        fun of(o: JsonObject) = PuckRow(o.str("game_id"), o.keys.filter { it.startsWith("rims_") || it.startsWith("pass") }.mapNotNull { k -> o.dbl(k)?.let { k to it } }.toMap())
    }
}
