package com.alkhaldi.netrix.core

import kotlin.math.abs
import kotlin.math.hypot

// The website's game page: same inputs, same rules, so Android, iPhone and the site always agree.

object ShotRules {
    fun norm(s: String?) = (s ?: "").trim().lowercase().replace('_', ' ').replace('-', ' ').split(' ').filter { it.isNotEmpty() }.joinToString(" ")

    // Rink geometry in feet (website SHOT_MAP).
    const val halfWidth = 42.5; const val blueLineY = 64.0; const val creaseR = 6.0; const val circleR = 15.0; const val dotX = 22.0; const val dotY = 20.0
    private const val pointSplit = 14.0
    private val landmarks = listOf(Triple("Low slot", 0.0, 11.0), Triple("High slot", 0.0, 29.0), Triple("Hashmark", 10.0, 20.0),
        Triple("Dot", 22.0, 20.0), Triple("Bottom of circle", 24.0, 9.0), Triple("Top of circle", 22.0, 31.0))
    private val sidedBases = setOf("hashmark", "dot", "bottom of circle", "top of circle", "wall", "goal line")
    val zoneOrder = listOf("Crease", "Low slot", "High slot", "Left goal line", "Right goal line", "Left bottom of circle", "Right bottom of circle",
        "Left dot", "Right dot", "Left hashmark", "Right hashmark", "Left top of circle", "Right top of circle", "Left wall", "Right wall",
        "Left point", "Middle point", "Right point")

    fun classify(x: Double, y: Double): String {
        val ax = abs(x)
        if (y >= 42) return "Point"
        if (ax >= 33) return "Wall"
        if (y >= 0 && hypot(x, y) <= creaseR) return "Crease"
        if (y < 6) return "Goal line"
        return landmarks.minBy { hypot(ax - it.second, y - it.third) }.first
    }
    private fun sided(base: String, x: Double): String {
        val key = base.lowercase()
        if (key == "point") return if (x < -pointSplit) "Left point" else if (x > pointSplit) "Right point" else "Middle point"
        return if (key in sidedBases) (if (x < 0) "Left " else "Right ") + key else base
    }
    fun zoneFromPin(x: Double, y: Double) = sided(classify(x, y), x)
    fun zoneDisplay(s: Shot) = if (s.locX != null && s.locY != null) zoneFromPin(s.locX, s.locY) else s.location ?: ""

    fun periodKey(p: String?) = when ((p ?: "").trim().lowercase().removePrefix("p")) {
        "1", "1st" -> "1"; "2", "2nd" -> "2"; "3", "3rd" -> "3"; "ot", "overtime" -> "OT"; else -> null
    }

    enum class Strength { EVEN, OUTNUMBERED, ADVANTAGE, UNTAGGED }
    fun strength(s: String?): Strength {
        val m = Regex("^([3-6])v([3-6])$").find(s ?: "") ?: return Strength.UNTAGGED
        val (a, b) = m.destructured.let { it.component1().toInt() to it.component2().toInt() }
        return if (a == b) Strength.EVEN else if (a < b) Strength.OUTNUMBERED else Strength.ADVANTAGE
    }
    val releaseLabel = mapOf("one_timer" to "One-timer", "catch_and_release" to "Catch and release", "quick_release" to "Quick release",
        "extended_possession" to "Extended possession (over 2 s)")
}

/** Totals for a list of tagged shots (website: calculateAdvancedForShots). */
class ShotAdvanced(list: List<Shot>) {
    val shots = list.size
    val goals = list.count { it.isGoal }
    val xGA = list.sumOf { it.xg ?: 0.0 }
    val saves get() = maxOf(0, shots - goals)
    val actualSV get() = if (shots > 0) saves.toDouble() / shots * 100 else 0.0
    val expectedSV get() = if (shots > 0) (1 - xGA / shots) * 100 else 0.0
    val gsax get() = xGA - goals
    val grades = linkedMapOf("A+" to 0, "A" to 0, "B" to 0, "C" to 0).also { g -> list.forEach { s -> g.merge(s.grade ?: "C", 1, Int::plus) } }
}

data class BreakdownRow(val label: String, val shots: Int, val saves: Int?, val goals: Int) {
    val svPct get() = if (shots > 0) (shots - goals).toDouble() / shots * 100 else null
}

data class PeriodDetail(val key: String, val label: String, val list: List<Shot>, val adv: ShotAdvanced, val hdShots: Int, val hdSV: Double?, val pinned: Int,
                        val even: Pair<Int, Double?>, val outnumbered: Pair<Int, Double?>, val advantage: Pair<Int, Double?>)

data class ReboundZoneRow(val label: String, val held: Int, val reb: Int, val goals: Int) {
    val ctrlPct get() = if (held + reb > 0) held.toDouble() / (held + reb) * 100 else null
}

class PuckSummary private constructor(rows: List<PuckRow>) {
    data class Row(val label: String, val a: Int, val b: Int) { val pct get() = if (a > 0) b.toDouble() / a * 100 else null }
    private val sum = { k: String -> rows.sumOf { it.n(k) }.roundedAway().toInt() }
    val rimsFaced = sum("rims_faced"); val rimsStopped = sum("rims_stopped")
    val passAttempts = sum("pass_attempts"); val passesCompleted = sum("passes_completed")
    val rimRows: List<Row>; val passRows: List<Row>
    init {
        val rims = rimKinds.map { (k, label, high) -> high to Row(label, sum("rims_faced_$k"), sum("rims_stopped_$k")) }
        val untypedF = maxOf(0, rimsFaced - rims.sumOf { it.second.a }); val untypedS = maxOf(0, rimsStopped - rims.sumOf { it.second.b })
        rimRows = rims.filter { !it.first || it.second.a > 0 || it.second.b > 0 }.map { it.second } +
            if (untypedF > 0 || untypedS > 0) listOf(Row("Not broken down (older entries)", untypedF, untypedS)) else emptyList()
        val passes = passKinds.map { (k, label) -> Row(label, sum("pass_attempts_$k"), sum("passes_completed_$k")) }.toMutableList()
        // Passes with no recorded type count as forehand.
        val ta = passes.sumOf { it.a }; val tc = passes.sumOf { it.b }
        passes[0] = passes[0].copy(a = passes[0].a + maxOf(0, passAttempts - ta), b = passes[0].b + maxOf(0, passesCompleted - tc))
        passRows = passes.filter { it.a > 0 || it.b > 0 }
    }
    companion object {
        val rimKinds = listOf(Triple("forehand_ice", "Forehand, on the ice", false), Triple("backhand_ice", "Backhand, on the ice", false),
            Triple("forehand_high", "Forehand, up high", true), Triple("backhand_high", "Backhand, up high", true))
        val passKinds = listOf("forehand" to "Forehand", "backhand" to "Backhand", "stretch" to "Stretch pass")
        fun of(rows: List<PuckRow>) = if (rows.isEmpty()) null else PuckSummary(rows)
    }
}

private fun svOf(l: List<Shot>) = if (l.isEmpty()) null else l.count { !it.isGoal }.toDouble() / l.size * 100

class GameReport(val metrics: GameMetrics, val shots: List<Shot>, periods: List<PeriodStatRow>, rebounds: List<ReboundControl>, puckRows: List<PuckRow>) {
    val adv = if (shots.isEmpty()) null else ShotAdvanced(shots)
    val svAboveExpected get() = adv?.let { it.actualSV - it.expectedSV }

    val periodRows: List<BreakdownRow> = periods.groupBy { r ->
        when (val p = ShotRules.norm(r.period)) { "1", "1st" -> "1"; "2", "2nd" -> "2"; "3", "3rd" -> "3"; "ot" -> "OT"; else -> if (p == "OT") p else "?" }
    }.let { g ->
        listOf("1" to "1st", "2" to "2nd", "3" to "3rd", "OT" to "OT", "?" to "Unspecified").mapNotNull { (k, label) ->
            g[k]?.let { l -> BreakdownRow(label, l.sumOf { it.shotsAgainst }, l.sumOf { it.saves }, l.sumOf { it.goalsAgainst }) }
        }
    }
    private fun row(label: String, l: List<Shot>) = if (l.isEmpty()) null else BreakdownRow(label, l.size, null, l.count { it.isGoal })
    val situationRows = listOfNotNull(row("Rush", shots.filter { it.rush }), row("Rebound", shots.filter { it.isReboundShot }), row("Screened", shots.filter { it.screened }),
        row("Breakaway", shots.filter { it.breakaway }), row("Royal Road", shots.filter { it.crossIce }), row("Deflection", shots.filter { it.deflection })).sortedByDescending { it.shots }
    val shotTypeRows = listOf("Wrist", "Slap", "Snap", "Flick", "Backhand", "Deke", "Wraparound").mapNotNull { label ->
        val k = label.lowercase(); row(label, shots.filter { it.shotType == k || it.shotType == "$k shot" })
    }.sortedByDescending { it.shots }
    val gradeRows = listOf("A+", "A", "B", "C").mapNotNull { g -> row(g, shots.filter { (it.grade ?: "C") == g }) }

    val reboundZones = listOf(
        ReboundZoneRow("Glove", rebounds.sumOf { it.gloveCaught }, rebounds.sumOf { it.gloveRebound }, rebounds.sumOf { it.gloveGoal }),
        ReboundZoneRow("Blocker", rebounds.sumOf { it.blockerGood }, rebounds.sumOf { it.blockerBad }, rebounds.sumOf { it.blockerGoal }),
        ReboundZoneRow("Midsection", rebounds.sumOf { it.midsectionGood }, rebounds.sumOf { it.midsectionBad }, rebounds.sumOf { it.midsectionGoal }),
        ReboundZoneRow("Pads / Stick", rebounds.sumOf { it.padStickGood }, rebounds.sumOf { it.padStickBad }, rebounds.sumOf { it.padStickGoal }),
    ).filter { it.held + it.reb + it.goals > 0 }
    val reboundGood = rebounds.sumOf { it.good }
    val reboundSample = reboundGood + rebounds.sumOf { it.bad }
    val reboundGoodPct = if (reboundSample > 0) reboundGood.toDouble() / reboundSample * 100 else null
    val puck = PuckSummary.of(puckRows)
    private val hd = shots.filter { it.isHighDangerByLocation }
    val hdShots = hd.size
    val hdSV = svOf(hd)
    val periodDetail = periodDetail(shots)

    fun value(key: String): Double? = when (key) {
        "svPct" -> metrics.svPct; "gsax" -> adv?.gsax; "svAboveExpected" -> svAboveExpected; "gaa" -> metrics.gaa; "hdSV" -> hdSV
        "reboundGoodPct" -> reboundGoodPct; "expectedSV" -> adv?.expectedSV; "shotsAgainst" -> metrics.shotsAgainst.toDouble(); else -> null
    }

    companion object {
        /** Website buildPeriodDetail (high danger here = A+ / A grade). */
        fun periodDetail(shots: List<Shot>) = listOf("1" to "1st", "2" to "2nd", "3" to "3rd", "OT" to "OT").mapNotNull { (key, label) ->
            val l = shots.filter { ShotRules.periodKey(it.period) == key }
            if (l.isEmpty()) return@mapNotNull null
            fun st(s: ShotRules.Strength) = l.filter { ShotRules.strength(it.strength) == s }.let { it.size to svOf(it) }
            val high = l.filter { it.isHighDanger }
            PeriodDetail(key, label, l, ShotAdvanced(l), high.size, svOf(high), l.count { it.locX != null && it.locY != null },
                st(ShotRules.Strength.EVEN), st(ShotRules.Strength.OUTNUMBERED), st(ShotRules.Strength.ADVANTAGE))
        }
    }
}

/** Shots / goals / SV% / xGA / GSAx for a list of shots (website subsetStats). */
class SubsetStats(list: List<Shot>) {
    val shots = list.size
    val goals = list.count { it.isGoal }
    val xga = if (list.isEmpty()) null else list.sumOf { it.xg ?: 0.0 }
    val sv = svOf(list)
    val gsax get() = xga?.let { it - goals }
}

/** KPI deltas (website GO_METRICS). */
class GameKPI(val key: String, val label: String, val better: Better, private val flat: Double, val fmt: (Double) -> String, val dfmt: (Double) -> String) {
    enum class Better { HIGHER, LOWER, NONE }
    enum class Tone { UP, DOWN, FLAT }
    /** UP = good for the goalie, DOWN = bad, FLAT = no real change or no direction. */
    fun tone(d: Double) = if (abs(d) <= flat || better == Better.NONE) Tone.FLAT else if (if (better == Better.HIGHER) d > 0 else d < 0) Tone.UP else Tone.DOWN
    companion object {
        private val pc = { v: Double -> Fmt.f(v) + "%" }
        private val pts = { v: Double -> Fmt.signed(v) + " pts" }
        val all = listOf(
            GameKPI("svPct", "SV%", Better.HIGHER, 0.05, pc, pts), GameKPI("gsax", "GSAx", Better.HIGHER, 0.05, { Fmt.signed(it, 2) }, { Fmt.signed(it) }),
            GameKPI("svAboveExpected", "SV% vs Expected", Better.HIGHER, 0.05, pts, pts), GameKPI("gaa", "GAA", Better.LOWER, 0.005, { Fmt.f(it, 2) }, { Fmt.signed(it, 2) }),
            GameKPI("hdSV", "High-Danger SV%", Better.HIGHER, 0.05, pc, pts), GameKPI("reboundGoodPct", "Rebound Control", Better.HIGHER, 0.05, pc, pts),
            GameKPI("expectedSV", "Expected SV%", Better.NONE, 0.05, pc, pts),
            GameKPI("shotsAgainst", "Shots Against", Better.NONE, 0.5, { it.roundedAway().toInt().toString() }, { (if (it > 0) "+" else "") + it.roundedAway().toInt() }))
        fun kpi(key: String) = all.first { it.key == key }
    }
}

/** Season-to-date numbers before a game (website goPriorAggregate): totals, not averages of percentages. */
class PriorAggregate private constructor(val values: Map<String, Double>) {
    companion object {
        fun of(reports: List<GameReport>): PriorAggregate? {
            if (reports.isEmpty()) return null
            val v = mutableMapOf<String, Double>()
            val shots = reports.sumOf { it.metrics.shotsAgainst }
            val mins = reports.sumOf { it.metrics.rateMinutes }
            if (shots > 0) v["svPct"] = reports.sumOf { it.metrics.saves }.toDouble() / shots * 100
            if (mins > 0) v["gaa"] = reports.sumOf { it.metrics.goals } / mins * 60
            val rows = reports.flatMap { it.shots }
            if (rows.isNotEmpty()) {
                val a = ShotAdvanced(rows)
                v["gsax"] = a.gsax / maxOf(1, reports.count { it.shots.isNotEmpty() })
                v["svAboveExpected"] = a.actualSV - a.expectedSV
                v["expectedSV"] = a.expectedSV
                svOf(rows.filter { it.isHighDangerByLocation })?.let { v["hdSV"] = it }
            }
            val total = reports.sumOf { it.reboundSample }
            if (total > 0) v["reboundGoodPct"] = reports.sumOf { it.reboundGood }.toDouble() / total * 100
            v["shotsAgainst"] = shots.toDouble() / reports.size
            return PriorAggregate(v)
        }
    }
}

/** Where a shot sits in a full game video, in seconds (website goFilmShotTime). */
object FilmTiming {
    private val clipName = Regex("_(\\d+)_(\\d+(?:\\.\\d+)?)s\\.mp4$")
    fun time(shot: Shot, full: GameVideo, clips: Map<String, GameVideo>): Double? {
        full.marks.times[shot.shotKey]?.let { return it }
        if (shot.gameVideoId == full.id && shot.clipStart != null) return shot.clipStart + 4
        val m = shot.gameVideoId?.let { clips[it] }?.storagePath?.let { clipName.find(it) } ?: return null
        return if (m.groupValues[1] == full.id) m.groupValues[2].toDouble() + 4 else null
    }
}
