package com.alkhaldi.netrix

import com.alkhaldi.netrix.core.*
import org.junit.Assert.*
import org.junit.Test

class CoreTest {
    private fun game(j: String) = Game.of(rowsOf("[$j]").first())
    private fun shots(j: String) = rowsOf(j).map(Shot::of)

    @Test fun gameNumbersMatchTheIPhoneApp() {
        val g = game("""{"id":1,"date":"2026-12-24","shots_against":"28","saves":26,"goals_against":2,"minutes_played":34,"game_length":34,"result":"W"}""")
        val m = GameMetrics(g, emptyList(), emptyList())
        assertEquals("92.9", Fmt.pct(m.svPct)); assertEquals("2.00", Fmt.f(m.gaa!!, 2)); assertEquals(GameMetrics.Outcome.WIN, m.outcome); assertNull(m.gsax)
    }
    @Test fun totalsFallBackToTaggedShots() {
        val s = shots("""[{"game_id":1,"outcome":"Goal","xg":"0.2","xg_grade":"A+"},{"game_id":1,"outcome":"save","xg":0.1,"xg_grade":"A"},{"game_id":1,"result":"save","xg":0.02,"xg_grade":"C"}]""")
        val m = GameMetrics(game("""{"id":1}"""), s, emptyList())
        assertEquals(3, m.shotsAgainst); assertEquals(1, m.goals); assertEquals(2, m.saves)
        assertEquals("-0.68", Fmt.signed(m.gsax, 2)); assertEquals("50.0", Fmt.pct(m.highDangerSvPct)); assertEquals(1, m.goals("A+"))
    }
    @Test fun lenientColumns() {
        val s = shots("""[{"rush":"yes","screened":1,"rebound":"x","cross_ice":false,"possession_duration_seconds":3}]""").first()
        assertTrue(s.rush && s.screened && s.isReboundShot && !s.isRoyalRoad); assertEquals("extended", s.releaseCategory)
    }
    @Test fun zonesAndStrength() {
        assertEquals("Crease", ShotRules.zoneFromPin(0.0, 4.0)); assertEquals("Left point", ShotRules.zoneFromPin(-30.0, 50.0)); assertEquals("Low slot", ShotRules.zoneFromPin(4.0, 8.0))
        assertEquals(ShotRules.Strength.OUTNUMBERED, ShotRules.strength("4v5")); assertEquals(ShotRules.Strength.UNTAGGED, ShotRules.strength("7v5"))
    }
    @Test fun seasons() {
        assertTrue(GoalieStore.seasonRank("2026-27") > GoalieStore.seasonRank("2026 Fall")); assertTrue(GoalieStore.seasonRank("2026 Pre-Season") < GoalieStore.seasonRank("2026"))
    }
    @Test fun pastedLinks() {
        val d = "https://drive.google.com/file/d/abc123/view"
        assertEquals(d, FilmLinks.cleanURL(d)); assertEquals(d, FilmLinks.cleanURL("drive.google.com/file/d/abc123/view")); assertEquals(d, FilmLinks.cleanURL("Here's the game: $d."))
        assertEquals("https://www.youtube.com/watch?v=x1", FilmLinks.cleanURL("  www.youtube.com/watch?v=x1\n")); assertEquals("http://example.com/a", FilmLinks.cleanURL("http://example.com/a"))
        assertEquals("https://youtu.be/x1", FilmLinks.cleanURL("youtu.be/x1"))
        for (bad in listOf("", "game film", "coach@team.com", "first.last@team.com", "game.mp4")) assertNull(bad, FilmLinks.cleanURL(bad))
    }
    @Test fun linkStopsPendingOnceTheGameIsIn() {
        val l = FilmLink(url = "https://a.com/x", opponent = "River City", date = "2026-12-20")
        assertEquals(1, FilmLinks.unmatched(listOf(l), listOf(game("""{"id":1,"date":"2026-12-10","opponent":"river city"}""")), emptyList()).size)
        assertEquals(0, FilmLinks.unmatched(listOf(l), listOf(game("""{"id":1,"date":"2026-12-21","opponent":"river city"}""")), emptyList()).size)
    }
    @Test fun rounding() { assertEquals("0.2", Fmt.f(0.25)); assertEquals("+1.4", Fmt.signed(1.35)); assertEquals("0.0", Fmt.signed(-0.04)) }
}
