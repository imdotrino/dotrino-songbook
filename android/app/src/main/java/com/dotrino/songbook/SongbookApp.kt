package com.dotrino.songbook

import android.content.Context
import com.dotrino.sdk.DotrinoStore
import com.dotrino.sdk.PhoneIdentity
import com.dotrino.sdk.Profile
import com.dotrino.sdk.VaultBackup
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.util.UUID

/** A song, the same shape the PWA keeps (src/lib/repo.js). */
data class Song(
    val id: String, val title: String, val artist: String, val body: String,
    val key: String? = null, val transpose: Int = 0, val speed: Int = 3, val instrument: String? = null,
    val grips: List<Grip>? = null, val source: String? = null, val created: Long, val ts: Long,
)

data class Prefs(val instrument: String = "guitar", val fontScale: Double = 1.0, val diagrams: Boolean = true)

/** The shapes in the store, the SAME as the PWA's src/lib/repo.js (so each reads what the other writes). */
object SongData {
    const val SONGS = "songbook.songs"
    const val PREFS = "songbook.prefs"

    private fun num(o: JsonObject, k: String): Double? = (o[k] as? JsonPrimitive)?.takeIf { !it.isString }?.content?.toDoubleOrNull()
    private fun str(o: JsonObject, k: String): String? = (o[k] as? JsonPrimitive)?.takeIf { it.isString }?.content

    fun fromEntry(e: JsonObject): Song {
        val id = (e["id"] as? JsonPrimitive)?.content ?: throw IllegalStateException("song without id")
        val tr = num(e, "transpose")
        val sp = num(e, "speed")
        val ts = num(e, "ts")?.toLong() ?: 0L
        val grips = (e["grips"] as? JsonArray)?.mapNotNull { g ->
            val o = g as? JsonObject ?: return@mapNotNull null
            val root = num(o, "root")?.toInt() ?: return@mapNotNull null
            val frets = (o["frets"] as? JsonArray)?.map { (it as? JsonPrimitive)?.content?.toDoubleOrNull()?.toInt() ?: return@mapNotNull null } ?: return@mapNotNull null
            Grip(root, str(o, "quality") ?: "", num(o, "bass")?.toInt() ?: root, frets)
        }
        return Song(
            id = id, title = str(e, "title") ?: "", artist = str(e, "artist") ?: "", body = str(e, "body") ?: "",
            key = str(e, "key")?.takeIf { it.isNotEmpty() },
            transpose = tr?.takeIf { it == Math.floor(it) }?.toInt() ?: 0,
            speed = sp?.let { it.coerceIn(1.0, 10.0).toInt() } ?: 3,
            instrument = str(e, "instrument")?.takeIf { it in Voicings.IDS },
            grips = grips, source = str(e, "source"),
            created = num(e, "created")?.toLong()?.takeIf { it != 0L } ?: ts, ts = ts,
        )
    }

    fun toEntry(s: Song): JsonObject = buildJsonObject {
        put("id", s.id); put("title", s.title); put("artist", s.artist); put("body", s.body)
        s.key?.let { put("key", it) }
        put("transpose", s.transpose); put("speed", s.speed)
        s.instrument?.let { put("instrument", it) }
        s.grips?.let { list ->
            put("grips", JsonArray(list.map { g -> buildJsonObject {
                put("root", g.root); put("quality", g.quality); put("bass", g.bass); put("frets", JsonArray(g.frets.map { JsonPrimitive(it) }))
            } }))
        }
        s.source?.let { put("source", it) }
        put("created", s.created); put("ts", s.ts)
    }

    fun prefsFrom(rows: List<JsonObject>): Prefs {
        val p = rows.filter { (it["id"] as? JsonPrimitive)?.content == "prefs" }.maxByOrNull { num(it, "ts") ?: 0.0 } ?: return Prefs()
        return Prefs(
            instrument = str(p, "instrument")?.takeIf { it in Voicings.IDS } ?: "guitar",
            fontScale = num(p, "fontScale") ?: 1.0,
            diagrams = (p["diagrams"] as? JsonPrimitive)?.booleanOrNull != false,
        )
    }

    fun prefsEntry(p: Prefs) = buildJsonObject {
        put("id", "prefs"); put("instrument", p.instrument); put("fontScale", p.fontScale); put("diagrams", p.diagrams); put("ts", System.currentTimeMillis())
    }

    /** A new or changed song from a draft (`makeSong` in the PWA): rewriting raises `ts`. */
    fun make(d: SongDraft, prev: Song? = null): Song {
        val now = System.currentTimeMillis()
        return Song(
            id = prev?.id ?: UUID.randomUUID().toString(), title = d.title, artist = d.artist, body = d.body,
            key = d.key?.takeIf { it.isNotEmpty() }, transpose = d.transpose ?: prev?.transpose ?: 0, speed = (d.speed ?: prev?.speed ?: 3).coerceIn(1, 10),
            instrument = (d.instrument ?: prev?.instrument)?.takeIf { it in Voicings.IDS }, grips = d.grips ?: prev?.grips,
            source = d.source ?: prev?.source, created = prev?.created ?: now, ts = now,
        )
    }
}

/**
 * The songs of this process: ONE per app. The store is THIS account's (`songbook-<pid>`), and
 * when the phone is paired the backup in the vault carries the thread `songbook.songs` to the
 * PWA and the other devices of the account, and back.
 */
object SongbookApp {
    @Volatile var profile: Profile? = null; private set
    private var store: DotrinoStore? = null
    private var backup: VaultBackup? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var syncJob: Job? = null
    private var loop: Job? = null
    private val bootLock = Mutex()
    private val syncLock = Mutex()

    /** Called (on any thread) when the songs changed from outside (the vault). */
    @Volatile var onChange: (() -> Unit)? = null

    class BootError(message: String, val code: String) : Exception(message)

    suspend fun boot(context: Context) = bootLock.withLock {
        if (store != null) return@withLock
        val ctx = context.applicationContext
        withContext(Dispatchers.IO) {
            val p = try { PhoneIdentity(ctx).profile() } catch (e: Profile.ProfileError) { throw BootError(e.message ?: e.code, e.code) }
            val account = (p.pid ?: "default").lowercase().replace(Regex("[^a-z0-9-]"), "-")
            val s = DotrinoStore(ctx, "songbook-$account")
            s.listThread(SongData.SONGS)
            backup = p.vault?.let { VaultBackup(p, s) { k -> k == SongData.SONGS } }
            profile = p; store = s
        }
        if (backup != null) loop = scope.launch { while (true) { syncSoon(0); delay(5 * 60_000) } }
    }

    private fun need(): DotrinoStore = store ?: throw IllegalStateException("songbook: not booted")

    fun list(): List<Song> = need().listThread(SongData.SONGS).map(SongData::fromEntry)
    fun prefs(): Prefs = SongData.prefsFrom(need().listThread(SongData.PREFS))
    fun savePrefs(p: Prefs) = need().appendMessage(SongData.PREFS, SongData.prefsEntry(p))

    fun save(s: Song): Song { need().appendMessage(SongData.SONGS, SongData.toEntry(s)); syncSoon(1_500); return s }

    /** Many at once (an import): one write in the store. */
    fun saveMany(songs: List<Song>) {
        need().change { it.merge(mapOf(SongData.SONGS to songs.map(SongData::toEntry))) }
        syncSoon(1_500)
    }

    fun remove(id: String) { need().removeMessage(SongData.SONGS, id); syncSoon(1_500) }

    fun syncSoon(wait: Long) {
        val b = backup ?: return
        syncJob?.cancel()
        syncJob = scope.launch {
            delay(wait)
            try {
                val r = syncLock.withLock { b.sync() }
                if (r.changed.isNotEmpty()) onChange?.invoke()
            } catch (e: Exception) { android.util.Log.w("songbook", "vault backup", e) }
        }
    }
}
