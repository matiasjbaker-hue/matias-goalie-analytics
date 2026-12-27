package com.alkhaldi.netrix.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonObject
import java.time.Duration
import java.time.Instant
import java.util.UUID

/** A link to game film the signed-in person sent. Shows as a pending game until the film is added. */
@Serializable
data class FilmLink(
    val serverId: String? = null, val ownerId: String? = null, val localId: String = UUID.randomUUID().toString(), val url: String,
    val opponent: String, val date: String, val jersey: String? = null, val goalieName: String? = null, val teamGoals: Int? = null,
    val opponentGoals: Int? = null, val createdAt: Long = System.currentTimeMillis(),
) {
    val requestId get() = "link-" + (serverId ?: localId)
    val created: Instant get() = Instant.ofEpochMilli(createdAt)
}

object FilmLinks {
    /** A link nobody matched to a game stops showing as pending after this long. */
    private const val maxAge = 60L * 86400 * 1000
    private const val hosts = "com|net|org|ca|tv|io|be|co|app|us|uk|ly|me|gl|link|video|edu|gov|info|dev|eu|de|fr|se|fi|cz|ch|to|cc"
    private val pattern = Regex("(?i)(?<![@\\w.-])(?:https?://[^\\s<>\"]+|(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\\.)+(?:$hosts)(?![\\w@-])(?!\\.[a-z0-9])(?::\\d+)?(?:[/?#][^\\s<>\"]*)?)")

    /** The film URL in whatever was pasted: "drive.google.com/…" without https, or a link inside a message. */
    fun cleanURL(pasted: String): String? = pattern.findAll(pasted.trim()).firstNotNullOfOrNull { m ->
        var s = m.value.trimEnd('.', ',', ';', ':', '!', '?', '\'', ')', ']', '}')
        if (m.value.contains('(') && m.value.trimEnd('.', ',').endsWith(')')) s += ")"
        if (!s.lowercase().startsWith("http")) s = "https://$s"
        s.takeIf { it.substringAfter("://").substringBefore('/').contains('.') }
    }

    private fun key(user: String) = "filmLinks.$user"
    private fun saved(user: String): List<FilmLink> = Prefs.sp.getString(key(user), null)?.let { runCatching { json.decodeFromString<List<FilmLink>>(it) }.getOrNull() } ?: emptyList()
    private fun remember(l: FilmLink, user: String) {
        val all = listOf(l) + saved(user).filter { it.localId != l.localId && (l.serverId == null || it.serverId != l.serverId) }
        Prefs.sp.edit().putString(key(user), json.encodeToString(all.filter { fresh(it) })).apply()
    }
    private fun fresh(l: FilmLink) = l.createdAt > System.currentTimeMillis() - maxAge

    suspend fun send(link: FilmLink, note: String?, game: String) {
        val user = Supabase.session?.userId ?: throw AppError.signedOut
        remember(link.copy(ownerId = user, serverId = Api.sendFilmLink(link, note, game)), user)
    }
    /** Fixes the opponent and date. A link the server never saved is sent again with the right details. */
    suspend fun update(link: FilmLink, opponent: String, date: String) {
        val user = Supabase.session?.userId ?: throw AppError.signedOut
        var new = link.copy(opponent = opponent, date = date)
        if (link.serverId != null) Api.updateFilmLink(link.serverId, opponent, date)
        else new = new.copy(serverId = Api.sendFilmLink(new, "Corrected game details for a link already sent. Was: ${link.date} vs ${link.opponent}.", "$date vs $opponent"))
        remember(new, user)
    }

    private val oldText = Regex("^(\\d{4}-\\d{2}-\\d{2}) vs (.+?) \\((?:Home|Away|Neutral)\\)")
    fun row(o: JsonObject): FilmLink? {
        var opponent = o.str("opponent") ?: ""; var date = o.str("game_date") ?: ""
        // Links sent from version 1.0 only carry "2026-12-20 vs Hawks (Home), final 3-2".
        if (opponent.isEmpty()) oldText.find(o.str("game_text") ?: "")?.let { date = it.groupValues[1]; opponent = it.groupValues[2] }
        val id = o.str("id") ?: return null
        if (opponent.isEmpty()) return null
        return FilmLink(id, o.str("user_id"), url = o.str("url") ?: "", opponent = opponent, date = date, jersey = o.str("jersey"), goalieName = o.str("goalie_name"),
            createdAt = (DateParse.parse(o.str("created_at")) ?: Instant.now()).toEpochMilli())
    }

    /** Links still waiting for film to be added, for the goalie on screen. */
    suspend fun pending(goalieId: String, goalieName: String?, games: List<Game>, films: List<GameVideo>): List<FilmLink> {
        val user = Supabase.session?.userId ?: return emptyList()
        val local = saved(user)
        val links = quietly { Supabase.select("film_links", "or=(user_id.eq.$goalieId,user_id.eq.$user)&select=*&order=created_at.desc&limit=200") }?.let { rows ->
            val server = rows.mapNotNull(::row)
            server + local.filter { l -> l.serverId == null && server.none { it.url == l.url } }
        } ?: local
        val name = ShotRules.norm(goalieName)
        return unmatched(links.filter { l ->
            // A coach's links name the goalie they're for; a goalie's own don't.
            val forName = ShotRules.norm(l.goalieName)
            fresh(l) && if (forName.isEmpty()) l.ownerId == goalieId else forName == name
        }, games, films)
    }

    /** Drops links whose game is already in the app: same opponent within 3 days, or film added that day after the link. */
    fun unmatched(links: List<FilmLink>, games: List<Game>, films: List<GameVideo>): List<FilmLink> {
        val known = games.map { it.opponentName to it.date } + films.map { (it.requested?.opponent ?: "") to DateParse.parse(it.requested?.date) }
        val gameDay = games.associate { it.id to (it.dateString?.take(10) ?: "") }
        val used = mutableSetOf<String>()
        return links.sortedBy { it.createdAt }.filter { l ->
            val opp = ShotRules.norm(l.opponent); val day = DateParse.parse(l.date)
            if (known.any { (o, d) -> ShotRules.norm(o) == opp && d != null && day != null && Duration.between(day, d).abs().seconds < 3.5 * 86400 }) return@filter false
            val film = films.firstOrNull { f -> f.id !in used && (f.createdAt ?: Instant.MIN).isAfter(l.created) && ((f.gameId?.let { gameDay[it] } ?: f.requested?.date) == l.date) }
            if (film != null) { used += film.id; false } else true
        }
    }
}

/** For reads the screen can live without: null when they fail, but cancellation still stops the work. */
suspend fun <T> quietly(block: suspend () -> T): T? = try { block() } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (_: Exception) { null }
