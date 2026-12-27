package com.alkhaldi.netrix.core

import kotlinx.serialization.json.*
import java.math.BigDecimal
import java.math.RoundingMode
import java.time.*
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.floor

// Columns in the existing database were added over time and some hold numbers as text, so every
// numeric or ID field reads from either form (same rules as the iPhone app's Models.swift).

val json = Json { ignoreUnknownKeys = true; encodeDefaults = true; explicitNulls = false }

private fun JsonObject.prim(k: String): JsonPrimitive? = (this[k] as? JsonPrimitive)?.takeIf { it !is JsonNull }

/** Swift's rounded(): halves go away from zero. */
fun Double.roundedAway(): Double = if (this < 0) -floor(-this + 0.5) else floor(this + 0.5)

private fun wholeText(d: Double): String = if (d == floor(d) && kotlin.math.abs(d) < 1e15) d.toLong().toString() else d.toString()

fun JsonObject.str(k: String): String? = prim(k)?.let { p ->
    if (p.isString) p.content else if (p.booleanOrNull != null) null else p.longOrNull?.toString() ?: p.doubleOrNull?.let(::wholeText)
}
fun JsonObject.dbl(k: String): Double? = prim(k)?.let { p ->
    if (p.isString) p.content.trim().toDoubleOrNull() else p.booleanOrNull?.let { if (it) 1.0 else 0.0 } ?: p.doubleOrNull
}
fun JsonObject.int(k: String): Int? = dbl(k)?.takeIf { it.isFinite() }?.roundedAway()?.toInt()
fun JsonObject.boolOrNull(k: String): Boolean? = prim(k)?.let { p -> if (!p.isString) p.booleanOrNull ?: int(k)?.let { it != 0 } else int(k)?.let { it != 0 } }
/** Website shotBoolean(): true, 1, "1", "true", "yes", "y", "x". */
fun JsonObject.siteBool(k: String): Boolean = prim(k)?.let { p ->
    if (p.isString) p.content.trim().lowercase() in setOf("1", "true", "yes", "y", "x") else p.booleanOrNull ?: (p.doubleOrNull == 1.0)
} ?: false
fun JsonObject.obj(k: String): JsonObject? = this[k] as? JsonObject
fun JsonObject.arr(k: String): JsonArray? = this[k] as? JsonArray

fun rowsOf(text: String): List<JsonObject> =
    if (text.isBlank()) emptyList() else (json.parseToJsonElement(text) as JsonArray).mapNotNull { it as? JsonObject }

object DateParse {
    fun parse(s: String?): Instant? {
        if (s.isNullOrEmpty()) return null
        if (s.length == 10) day(s)?.let { return it }
        val t = s.replaceFirst(' ', 'T').replace(Regex("([+-]\\d{2})$"), "$1:00")
        runCatching { return OffsetDateTime.parse(t).toInstant() }
        return day(s.take(10))
    }
    private fun day(s: String): Instant? = runCatching { LocalDate.parse(s).atStartOfDay(ZoneId.systemDefault()).toInstant() }.getOrNull()
}

object Fmt {
    /** Like C's %.nf (exact value, ties to even), which is what the iPhone app prints with. */
    fun f(v: Double, digits: Int = 1): String =
        if (!v.isFinite()) "—" else BigDecimal(v).setScale(digits, RoundingMode.HALF_EVEN).toPlainString()
    fun pct(v: Double?, digits: Int = 1) = v?.let { f(it, digits) } ?: "—"
    fun num(v: Double?, digits: Int = 1) = pct(v, digits)
    fun signed(v: Double?, digits: Int = 1): String {
        if (v == null || !v.isFinite()) return "—"
        var p = 1.0; repeat(digits) { p *= 10 }
        val r = (v * p).roundedAway() / p
        return (if (r > 0) "+" else "") + f(r, digits)
    }
    private fun d(p: String, i: Instant) = DateTimeFormatter.ofPattern(p, Locale.getDefault()).withZone(ZoneId.systemDefault()).format(i)
    fun shortDate(i: Instant) = d("EEE d MMM", i)
    fun longDate(i: Instant) = d("EEE d MMM yyyy", i)
    fun monthYear(i: Instant) = d("MMMM yyyy", i)
    fun dayMonth(i: Instant) = d("d MMM", i)
    fun dayMonthTime(i: Instant) = d("d MMM, h:mm a", i)
    fun isoDay(i: Instant): String = LocalDateTime.ofInstant(i, ZoneId.systemDefault()).toLocalDate().toString()
    fun relative(i: Instant?): String {
        if (i == null) return ""
        val s = Duration.between(i, Instant.now()).seconds
        val a = kotlin.math.abs(s)
        val (n, unit) = when {
            a < 60 -> a to "second"; a < 3600 -> a / 60 to "minute"; a < 86400 -> a / 3600 to "hour"; a < 7 * 86400 -> a / 86400 to "day"
            a < 30 * 86400L -> a / (7 * 86400) to "week"; a < 365 * 86400L -> a / (30 * 86400L) to "month"; else -> a / (365 * 86400L) to "year"
        }
        val t = "$n $unit" + if (n == 1L) "" else "s"
        return if (s >= 0) "$t ago" else "in $t"
    }
}

val String.isPlausibleEmail: Boolean get() { val p = split("@").filter { it.isNotEmpty() }; return p.size == 2 && p[1].contains('.') && length < 255 }
