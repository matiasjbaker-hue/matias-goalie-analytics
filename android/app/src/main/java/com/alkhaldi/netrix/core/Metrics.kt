package com.alkhaldi.netrix.core

/** Numbers shown in the app, computed the same way the website and the iPhone app compute them. */
class GameMetrics(val game: Game, shots: List<Shot>, rebounds: List<ReboundControl>) {
    val taggedShots = shots.size
    val taggedGoalsCount = shots.count { it.isGoal }
    val shotsAgainst: Int; val goals: Int; val saves: Int
    val minutes = game.minutesPlayed
    val xGA: Double? = shots.mapNotNull { it.xg }.takeIf { it.isNotEmpty() }?.sum()
    val highDangerShots = shots.count { it.isHighDanger }
    val highDangerSaves = shots.count { it.isHighDanger && !it.isGoal }
    val reboundGood = rebounds.sumOf { it.good }
    val reboundTracked = rebounds.sumOf { it.good + it.bad }
    /** Grade to (shots, saves). */
    val gradeCounts = shots.groupBy { it.grade ?: "—" }.mapValues { (_, l) -> l.size to l.count { !it.isGoal } }

    data class GoalClip(val videoId: String, val start: Double, val period: String?)
    val goalClips = shots.filter { it.isGoal && it.gameVideoId != null && it.clipStart != null }
        .map { GoalClip(it.gameVideoId!!, it.clipStart!!, it.period) }.sortedBy { it.start }

    init {
        // Prefer the game's own totals; fall back to tagged shots when totals weren't entered.
        val fromGame = game.shotsAgainst ?: 0
        shotsAgainst = if (fromGame > 0) fromGame else shots.size
        goals = game.goalsAgainst ?: if (fromGame > 0) maxOf(0, fromGame - (game.saves ?: fromGame)) else taggedGoalsCount
        saves = game.saves ?: maxOf(0, shotsAgainst - goals)
    }

    val svPct get() = if (shotsAgainst > 0) saves.toDouble() / shotsAgainst * 100 else null
    /** Minutes scaled to a 60-minute game (website: gameRateMinutes). */
    val rateMinutes get() = (minutes ?: 60.0) * 60 / (game.gameLength?.takeIf { it > 0 } ?: 60.0)
    val gaa get() = if (rateMinutes > 0) goals / rateMinutes * 60 else null
    val gsax get() = if (xGA != null && taggedShots > 0) xGA - taggedGoalsCount else null
    val expectedSvPct get() = if (xGA != null && taggedShots > 0) (1 - xGA / taggedShots) * 100 else null
    val highDangerSvPct get() = if (highDangerShots > 0) highDangerSaves.toDouble() / highDangerShots * 100 else null
    val reboundGoodPct get() = if (reboundTracked > 0) reboundGood.toDouble() / reboundTracked * 100 else null
    val shotsPer60 get() = if (rateMinutes > 0 && shotsAgainst > 0) shotsAgainst / rateMinutes * 60 else null
    val isShutout get() = (shotsAgainst > 0 && goals == 0) || game.shutoutFlag

    enum class Outcome { WIN, LOSS, OT_OR_TIE }
    val outcome get() = when ((game.result ?: "").trim().lowercase().replace('_', ' ').replace('-', ' ')) {
        "w", "win" -> Outcome.WIN
        "l", "loss" -> Outcome.LOSS
        "otl", "ot", "overtime loss", "t", "tie", "tied" -> Outcome.OT_OR_TIE
        else -> null
    }
    fun goals(grade: String) = gradeCounts[grade]?.let { it.first - it.second } ?: 0

    override fun equals(other: Any?) = other is GameMetrics && other.game.id == game.id
    override fun hashCode() = game.id.hashCode()
}

enum class StatPeriod(val title: String) { WEEK("Week"), MONTH("Month"), SEASON("Season") }

/** Totals over a set of games (a season, a month...). */
class SummaryMetrics(val games: List<GameMetrics>) {
    val count get() = games.size
    val shotsAgainst = games.sumOf { it.shotsAgainst }
    val saves = games.sumOf { it.saves }
    val goals = games.sumOf { it.goals }
    val taggedShots = games.sumOf { it.taggedShots }
    val rateMinutes = games.sumOf { it.rateMinutes }
    val svPct get() = if (shotsAgainst > 0) saves.toDouble() / shotsAgainst * 100 else null
    val gaa get() = if (count > 0 && rateMinutes > 0) goals / rateMinutes * 60 else null
    val shotsPer60 get() = if (count > 0 && rateMinutes > 0) shotsAgainst / rateMinutes * 60 else null
    val goalsPerGame get() = if (count > 0) goals.toDouble() / count else null
    val shotsPerGame get() = if (count > 0) shotsAgainst.toDouble() / count else null
    val savesPerGame get() = if (count > 0) saves.toDouble() / count else null
    val gsax get() = games.mapNotNull { it.gsax }.takeIf { it.isNotEmpty() }?.sum()
    val xGA get() = games.mapNotNull { it.xGA }.takeIf { it.isNotEmpty() }?.sum()
    private fun ratio(a: Int, b: Int) = if (b > 0) a.toDouble() / b * 100 else null
    val highDangerSvPct get() = ratio(games.sumOf { it.highDangerSaves }, games.sumOf { it.highDangerShots })
    val reboundGoodPct get() = ratio(games.sumOf { it.reboundGood }, games.sumOf { it.reboundTracked })
    val expectedSvPct get() = if (taggedShots > 0) (1 - (xGA ?: 0.0) / taggedShots) * 100 else null
    val record get() = Triple(games.count { it.outcome == GameMetrics.Outcome.WIN }, games.count { it.outcome == GameMetrics.Outcome.LOSS }, games.count { it.outcome == GameMetrics.Outcome.OT_OR_TIE })
    val recordText get() = if (count > 0) record.let { "${it.first}-${it.second}-${it.third}" } else "—"
    val shutouts get() = games.count { it.isShutout }
    /** Actual SV% on tagged shots minus expected SV% (website: overviewSVDelta). */
    val svDeltaVsExpected: Double? get() {
        val x = xGA ?: return null
        if (taggedShots == 0) return null
        val g = games.sumOf { it.taggedGoalsCount }
        return (taggedShots - g).toDouble() / taggedShots * 100 - (1 - x / taggedShots) * 100
    }
    /** Games per .020 save-percentage band (website: svDistributionChart). */
    val svDistribution get() = svBands.map { (label, lo, hi) ->
        label to games.count { it.shotsAgainst > 0 && (it.saves.toDouble() / it.shotsAgainst).let { p -> p >= lo && p < hi } }
    }
    val gaDistribution get() = (0..maxOf(4, games.maxOfOrNull { it.goals } ?: 0)).map { n -> n to games.count { it.goals == n } }
    val goalsByGrade get() = listOf("A+", "A", "B", "C").map { g -> g to games.sumOf { it.goals(g) } }
    companion object {
        val svBands = listOf(Triple("<.880", Double.NEGATIVE_INFINITY, .880), Triple(".880", .880, .900), Triple(".900", .900, .920),
            Triple(".920", .920, .940), Triple(".940", .940, .960), Triple(".960+", .960, Double.POSITIVE_INFINITY))
    }
}
