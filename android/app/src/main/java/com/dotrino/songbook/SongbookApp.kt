package com.dotrino.songbook

import android.content.Context
import com.dotrino.sdk.DotrinoStore
import com.dotrino.sdk.PhoneIdentity
import com.dotrino.sdk.Profile
import com.dotrino.sdk.VaultBackup
import com.dotrino.sdk.VaultSyncRunner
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
    val key: String? = null, val transpose: Int = 0, val speed: Int = 3,
    /** The instruments shown at once (one strip each); null = the prefs' ones. */
    val instruments: List<String>? = null,
    /** The instrument of the imported grips (`grips` only fit that one). */
    val instrument: String? = null,
    val grips: List<Grip>? = null,
    /** The chosen variant of each chord: `instrument|chord` (whole song) or `instrument|chord@line.segment` (one occurrence) → frets (`x,3,2,0,1,0`). */
    val shapes: Map<String, String>? = null,
    val star: Boolean = false,
    val source: String? = null, val created: Long, val ts: Long,
    /** The entry as read, so that writing it back keeps fields this version does not know. */
    val raw: JsonObject? = null,
)

/** In the store (travels with the account): only the default instruments. */
data class Prefs(val instruments: List<String> = listOf("guitar"))

/** How a song looks on THIS device (the PWA's src/lib/view.js): not synced. */
data class Look(val fontScale: Double = 1.0, val diagrams: Boolean = true)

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
            id = id, title = str(e, "title") ?: "", artist = str(e, "artist") ?: "", body = SongText.fixChordNames(str(e, "body") ?: ""),
            key = str(e, "key")?.takeIf { it.isNotEmpty() },
            transpose = tr?.takeIf { it == Math.floor(it) }?.toInt() ?: 0,
            speed = sp?.let { it.coerceIn(1.0, 10.0).toInt() } ?: 3,
            instruments = instrumentsOf(e["instruments"]),
            instrument = str(e, "instrument")?.takeIf { it in Voicings.IDS },
            grips = grips,
            shapes = (e["shapes"] as? JsonObject)?.mapNotNull { (k, v) ->
                val x = (v as? JsonPrimitive)?.takeIf { it.isString }?.content
                if (x != null && SHAPE_KEY.matches(k)) k to x else null
            }?.toMap()?.takeIf { it.isNotEmpty() },
            star = (e["star"] as? JsonPrimitive)?.booleanOrNull == true,
            source = str(e, "source"),
            created = num(e, "created")?.toLong()?.takeIf { it != 0L } ?: ts, ts = ts,
            raw = e,
        )
    }

    private val SHAPE_KEY = Regex("^[a-z]+\\|.+$")

    /** The known instruments of a stored list, in the canonical order; null if none. */
    fun instrumentsOf(v: kotlinx.serialization.json.JsonElement?): List<String>? {
        val got = (v as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }?.toSet() ?: return null
        return Voicings.IDS.filter { it in got }.takeIf { it.isNotEmpty() }
    }

    /** The frets of a variant as text, to store it (`shapeKey` in the PWA). */
    fun shapeKey(frets: List<Int?>) = frets.joinToString(",") { it?.toString() ?: "x" }

    private val KNOWN = setOf("id", "title", "artist", "body", "key", "transpose", "speed", "instruments", "instrument", "grips", "shapes", "star", "source", "created", "ts")

    fun toEntry(s: Song): JsonObject = buildJsonObject {
        // What this version does not know goes back as it came (the PWA may be ahead).
        s.raw?.forEach { (k, v) -> if (k !in KNOWN) put(k, v) }
        put("id", s.id); put("title", s.title); put("artist", s.artist); put("body", s.body)
        s.key?.let { put("key", it) }
        put("transpose", s.transpose); put("speed", s.speed)
        s.instruments?.let { l -> put("instruments", JsonArray(l.map { JsonPrimitive(it) })) }
        s.instrument?.let { put("instrument", it) }
        s.shapes?.let { m -> put("shapes", buildJsonObject { m.forEach { (k, v) -> put(k, v) } }) }
        if (s.star) put("star", true)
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
        return instrumentsOf(p["instruments"])?.let { Prefs(it) } ?: Prefs()
    }

    fun prefsEntry(p: Prefs) = buildJsonObject {
        put("id", "prefs"); put("instruments", JsonArray(p.instruments.map { JsonPrimitive(it) })); put("ts", System.currentTimeMillis())
    }

    /** A new or changed song from a draft (`makeSong` in the PWA): rewriting raises `ts`. */
    fun make(d: SongDraft, prev: Song? = null): Song {
        val now = System.currentTimeMillis()
        return Song(
            id = prev?.id ?: UUID.randomUUID().toString(), title = d.title, artist = d.artist, body = SongText.fixChordNames(d.body),
            key = d.key?.takeIf { it.isNotEmpty() }, transpose = d.transpose ?: prev?.transpose ?: 0, speed = (d.speed ?: prev?.speed ?: 3).coerceIn(1, 10),
            instrument = (d.instrument ?: prev?.instrument)?.takeIf { it in Voicings.IDS }, grips = d.grips ?: prev?.grips,
            instruments = prev?.instruments, shapes = prev?.shapes, star = prev?.star ?: false,
            source = d.source ?: prev?.source, created = prev?.created ?: now, ts = now, raw = prev?.raw,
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
    /** The vault backup, run by the library (state and «Sync now» in the profile menu). */
    private var sync: VaultSyncRunner? = null
    private val bootLock = Mutex()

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
            val backup = p.vault?.let { VaultBackup(p, s) { k -> k == SongData.SONGS } }
            sync = VaultSyncRunner(backup) { onChange?.invoke() }.start()
            profile = p; store = s
        }
    }

    private fun need(): DotrinoStore = store ?: throw IllegalStateException("songbook: not booted")

    fun list(): List<Song> = need().listThread(SongData.SONGS).map(SongData::fromEntry)
    fun prefs(): Prefs = SongData.prefsFrom(need().listThread(SongData.PREFS))

    /** Font size and diagrams: of this device, not synced (the PWA keeps them in localStorage). */
    fun look(context: Context): Look {
        val sp = context.getSharedPreferences("songbook.view", Context.MODE_PRIVATE)
        return Look(
            fontScale = sp.getFloat("fontScale", 1f).toDouble().coerceIn(0.7, 2.0),
            diagrams = sp.getBoolean("diagrams", true),
        )
    }

    fun saveLook(context: Context, l: Look) {
        context.getSharedPreferences("songbook.view", Context.MODE_PRIVATE).edit()
            .putFloat("fontScale", l.fontScale.toFloat()).putBoolean("diagrams", l.diagrams).apply()
    }
    fun savePrefs(p: Prefs) = need().appendMessage(SongData.PREFS, SongData.prefsEntry(p))

    fun save(s: Song): Song { need().appendMessage(SongData.SONGS, SongData.toEntry(s)); syncSoon(1_500); return s }

    /** Many at once (an import): one write in the store. */
    fun saveMany(songs: List<Song>) {
        need().change { it.merge(mapOf(SongData.SONGS to songs.map(SongData::toEntry))) }
        syncSoon(1_500)
    }

    fun remove(id: String) { need().removeMessage(SongData.SONGS, id); syncSoon(1_500) }

    fun syncSoon(wait: Long) { sync?.syncSoon(wait) }
}
