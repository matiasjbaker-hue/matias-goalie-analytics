package com.alkhaldi.netrix.core

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.net.URLEncoder
import java.security.KeyStore
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** The same services the website and iPhone app use. */
object AppConfig {
    const val supabaseURL = "https://iiuqxxrrruvwvfehrzic.supabase.co"
    /** Publishable key: safe to ship in the app. Row-level security is what protects the data. */
    const val supabaseKey = "sb_publishable_b8r2Nb1BWv4cndNyEJ75dA_o40__ZPQ"
    const val apiBaseURL = "https://www.goalieiqanalytics.com"
    const val termsURL = "$apiBaseURL/terms.html"
    const val privacyURL = "$apiBaseURL/privacy.html"
    const val supportEmail = "goalieiqanalytics@gmail.com"
}

class AppError(override val message: String, val status: Int? = null) : Exception(message) {
    companion object {
        val network get() = AppError("Couldn't reach NETRIX. Check your connection and try again.")
        val signedOut get() = AppError("Your session ended. Log in again.", 401)
    }
}

/** App settings, and small secrets encrypted with a key that never leaves the phone's keystore. */
object Prefs {
    lateinit var sp: SharedPreferences private set
    fun init(c: Context) { sp = c.applicationContext.getSharedPreferences("netrix", Context.MODE_PRIVATE) }

    private const val ALIAS = "netrix.session"
    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    fun setSecret(name: String, value: String?) {
        if (value == null) { sp.edit().remove(name).apply(); return }
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        sp.edit().putString(name, Base64.encodeToString(c.iv + c.doFinal(value.toByteArray()), Base64.NO_WRAP)).apply()
    }
    fun secret(name: String): String? = sp.getString(name, null)?.let { stored ->
        runCatching {
            val b = Base64.decode(stored, Base64.NO_WRAP)
            val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, b, 0, 12)) }
            String(c.doFinal(b, 12, b.size - 12))
        }.getOrNull()
    }
}

@Serializable
data class AuthSession(val accessToken: String, val refreshToken: String, val expiresAt: Long, val userId: String, val email: String? = null) {
    val isExpiringSoon get() = expiresAt - System.currentTimeMillis() / 1000 < 60
}

internal object Http {
    val client: OkHttpClient = OkHttpClient.Builder().connectTimeout(30, TimeUnit.SECONDS).readTimeout(60, TimeUnit.SECONDS).writeTimeout(60, TimeUnit.SECONDS).build()
    private val jsonType = "application/json".toMediaType()

    suspend fun send(url: String, method: String, headers: Map<String, String>, body: String?): String = withContext(Dispatchers.IO) {
        val rb = Request.Builder().url(url).method(method, body?.toByteArray()?.toRequestBody(jsonType))
        headers.forEach { (k, v) -> rb.header(k, v) }
        val (code, text) = try { client.newCall(rb.build()).execute().use { it.code to (it.body?.string() ?: "") } } catch (e: IOException) { throw AppError.network }
        if (code !in 200..299) throw AppError(readableError(text, code), code)
        text
    }

    fun readableError(text: String, status: Int): String {
        runCatching { json.parseToJsonElement(text) as JsonObject }.getOrNull()?.let { o ->
            for (k in listOf("error_description", "msg", "message", "error")) o.str(k)?.takeIf { it.isNotEmpty() }?.let { return friendly(it) }
        }
        return when (status) {
            401, 403 -> "You don't have access to that. Try logging in again."
            404 -> "That couldn't be found."
            429 -> "Too many attempts. Wait a minute and try again."
            else -> "Something went wrong ($status). Try again."
        }
    }
    /** The app never points to purchasing, so "buy more games" messages become a neutral account status. */
    fun friendly(text: String): String {
        val l = text.lowercase()
        return when {
            "invalid login credentials" in l -> "Incorrect email or password. Please try again."
            "email not confirmed" in l -> "Confirm your email first. Check your inbox for the link."
            "user already registered" in l -> "An account with this email already exists. Log in instead."
            "no games left" in l || "buy more" in l || "paywall" in l -> "No game credits are left on this account, so this game can't be submitted right now."
            "access isn't active" in l -> "This account doesn't have active access to submit games right now."
            "row-level security" in l -> "Your account doesn't have access to do that."
            else -> text
        }
    }
}

/** Supabase Auth and the database over plain HTTPS. */
object Supabase {
    private const val KEY = "auth.session"
    private val mutex = Mutex()
    @Volatile private var loaded = false
    @Volatile private var current: AuthSession? = null
    val session: AuthSession? get() {
        if (!loaded) { current = Prefs.secret(KEY)?.let { runCatching { json.decodeFromString<AuthSession>(it) }.getOrNull() }; loaded = true }
        return current
    }
    private fun store(s: AuthSession?) { current = s; loaded = true; Prefs.setSecret(KEY, s?.let { json.encodeToString(it) }) }
    fun clearLocalSession() = store(null)

    private fun tokenSession(text: String): AuthSession? {
        val o = json.parseToJsonElement(text) as? JsonObject ?: return null
        val user = o.obj("user") ?: return null
        val now = System.currentTimeMillis() / 1000
        return AuthSession(o.str("access_token") ?: return null, o.str("refresh_token") ?: return null,
            o.dbl("expires_at")?.toLong() ?: (now + (o.dbl("expires_in") ?: 3600.0).toLong()), user.str("id") ?: return null, user.str("email"))
    }

    suspend fun validSession(): AuthSession {
        val s = session ?: throw AppError.signedOut
        return if (s.isExpiringSoon) refresh(s.accessToken) else s
    }
    /** [stale] is the token that was refused; if another call already renewed it, the new one is reused. */
    suspend fun refresh(stale: String? = session?.accessToken): AuthSession = mutex.withLock {
        val s = session ?: throw AppError.signedOut
        if (s.accessToken != stale && !s.isExpiringSoon) return@withLock s
        try {
            val new = tokenSession(auth("token?grant_type=refresh_token", "POST", buildJsonObject { put("refresh_token", s.refreshToken) })) ?: throw AppError.signedOut
            store(new); new
        } catch (e: AppError) {
            if (e.status == 400 || e.status == 401) { store(null); throw AppError.signedOut }
            throw e
        }
    }

    suspend fun signIn(email: String, password: String): AuthSession {
        val t = auth("token?grant_type=password", "POST", buildJsonObject { put("email", email); put("password", password) })
        return tokenSession(t)?.also { store(it) } ?: throw AppError("Unexpected reply from the server.")
    }
    /** A session when the project signs people straight in, or null when the email must be confirmed first. */
    suspend fun signUp(email: String, password: String, metadata: JsonObject): AuthSession? =
        tokenSession(auth("signup", "POST", buildJsonObject { put("email", email); put("password", password); put("data", metadata) }))?.also { store(it) }
    suspend fun sendPasswordReset(email: String) {
        auth("recover?redirect_to=" + URLEncoder.encode(AppConfig.apiBaseURL, "UTF-8"), "POST", buildJsonObject { put("email", email) })
    }
    suspend fun updateUser(email: String? = null, password: String? = null) {
        auth("user", "PUT", buildJsonObject { email?.let { put("email", it) }; password?.let { put("password", it) } }, validSession().accessToken)
    }
    suspend fun signOut() {
        session?.let { try { auth("logout", "POST", JsonObject(emptyMap()), validSession().accessToken) } catch (e: CancellationException) { throw e } catch (_: Exception) {} }
        store(null)
    }
    private suspend fun auth(path: String, method: String, body: JsonObject, bearer: String? = null) =
        Http.send("${AppConfig.supabaseURL}/auth/v1/$path", method, buildMap { put("apikey", AppConfig.supabaseKey); bearer?.let { put("Authorization", "Bearer $it") } }, body.toString())

    suspend fun select(table: String, query: String): List<JsonObject> = rows(rest(table, query, "GET", null, null))
    suspend fun insert(table: String, row: JsonObject): List<JsonObject> = rows(rest(table, "", "POST", row, "return=representation"))
    suspend fun insertQuietly(table: String, row: JsonObject) { rest(table, "", "POST", row, "return=minimal") }
    suspend fun update(table: String, query: String, patch: JsonObject): List<JsonObject> = rows(rest(table, query, "PATCH", patch, "return=representation"))
    suspend fun rpc(name: String, args: JsonObject): String = rest("rpc/$name", "", "POST", args, null)

    private fun rows(t: String) = try { rowsOf(t) } catch (e: Exception) { throw AppError("Something in your data couldn't be read. Pull to refresh, or contact support.") }
    private suspend fun rest(table: String, query: String, method: String, body: JsonObject?, prefer: String?): String {
        val url = "${AppConfig.supabaseURL}/rest/v1/${table.replace(" ", "%20")}" + if (query.isEmpty()) "" else "?$query"
        fun h(token: String) = buildMap { put("apikey", AppConfig.supabaseKey); put("Authorization", "Bearer $token"); put("Accept", "application/json"); prefer?.let { put("Prefer", it) } }
        val s = validSession()
        return try { Http.send(url, method, h(s.accessToken), body?.toString()) } catch (e: AppError) {
            if (e.status != 401) throw e
            Http.send(url, method, h(refresh(s.accessToken).accessToken), body?.toString())
        }
    }
}

/** The website's serverless endpoints (api/ in the repo). Each checks the caller's token server-side. */
object Api {
    data class PartUrl(val number: Int, val url: String)
    data class StartUpload(val key: String, val uploadId: String, val partSize: Long, val parts: List<PartUrl>)
    @Serializable data class Part(val PartNumber: Int, val ETag: String)

    private fun partUrls(o: JsonObject) = o.arr("partUrls")?.mapNotNull { p -> (p as? JsonObject)?.let { x -> PartUrl(x.int("partNumber") ?: return@let null, x.str("url") ?: return@let null) } } ?: emptyList()

    suspend fun startUpload(fileName: String, size: Long, contentType: String, ownerId: String?): StartUpload {
        val o = post("api/video/r2-start-upload", buildJsonObject { put("fileName", fileName); put("fileSizeBytes", size); put("contentType", contentType); ownerId?.let { put("ownerId", it) } })
        return StartUpload(o.str("key") ?: throw bad(), o.str("uploadId") ?: throw bad(), o.dbl("partSize")?.toLong() ?: throw bad(), partUrls(o))
    }
    /** Fresh part links for an upload already under way (the originals last 24 hours). */
    suspend fun resignParts(key: String, uploadId: String, numbers: List<Int>): Map<Int, String> = partUrls(post("api/video/r2-start-upload", buildJsonObject {
        putJsonObject("resume") { put("key", key); put("uploadId", uploadId); putJsonArray("partNumbers") { numbers.forEach { add(it) } } }
    })).associate { it.number to it.url }
    suspend fun completeUpload(key: String, uploadId: String, parts: List<Part>, expectedSize: Long) {
        post("api/video/r2-complete-upload", buildJsonObject { put("key", key); put("uploadId", uploadId); put("parts", json.encodeToJsonElement(parts)); put("expectedSize", expectedSize) })
    }
    suspend fun abortUpload(key: String, uploadId: String) {
        try { post("api/video/r2-complete-upload", buildJsonObject { put("key", key); put("uploadId", uploadId); put("abort", true) }) } catch (e: CancellationException) { throw e } catch (_: Exception) {}
    }

    /** Emails the link to the analysts and saves it. Returns the saved row's id (null if only the email went out). */
    suspend fun sendFilmLink(l: FilmLink, note: String?, game: String): String? = post("api/admin/film-link", buildJsonObject {
        put("url", l.url); put("game", game); put("opponent", l.opponent); put("date", l.date)
        note?.takeIf { it.isNotEmpty() }?.let { put("note", it) }
        l.jersey?.takeIf { it.isNotEmpty() }?.let { put("jerseyColor", it) }
        l.goalieName?.takeIf { it.isNotEmpty() }?.let { put("goalie", it) }
    }).str("id")
    suspend fun updateFilmLink(id: String, opponent: String, date: String) {
        post("api/admin/film-link", buildJsonObject { put("updateId", id); put("opponent", opponent); put("date", date) })
    }
    suspend fun scout(action: String, season: String = ""): JsonObject = post("api/scout", buildJsonObject { put("action", action); put("season", season) }, bearer = true)

    /** A signed link (30 minutes) to stream a game film or clip the caller can see. */
    suspend fun watchURL(gameVideoId: String): String {
        suspend fun ask() = post("api/video/get-watch-url", buildJsonObject { put("gameVideoId", gameVideoId) }).str("url") ?: throw AppError("This film isn't available to watch yet.")
        return try { ask() } catch (e: AppError) {
            when { e.status == 401 -> { Supabase.refresh(); ask() }; e.message == AppError.network.message || (e.status ?: 0) >= 500 -> { delay(1000); ask() }; else -> throw e }
        }
    }
    suspend fun deleteAccount(userId: String) { post("api/admin/delete-account", buildJsonObject { put("targetId", userId) }) }

    private fun bad() = AppError("Unexpected reply from the server.")
    suspend fun post(path: String, fields: JsonObject, bearer: Boolean = false): JsonObject {
        val s = Supabase.validSession()
        val body = if (bearer) fields else JsonObject(fields + ("accessToken" to JsonPrimitive(s.accessToken)))
        val t = Http.send("${AppConfig.apiBaseURL}/$path", "POST", if (bearer) mapOf("Authorization" to "Bearer ${s.accessToken}") else emptyMap(), body.toString())
        if (t.isBlank()) return JsonObject(emptyMap())
        return runCatching { json.parseToJsonElement(t) as JsonObject }.getOrElse { throw bad() }
    }
}
