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
    val key: String? = null, val transpose: Int = 0,
    /** The instrument of the imported grips (`grips` only fit that one). */
    val instrument: String? = null,
    val grips: List<Grip>? = null,
    /** The chosen variant of each chord: `instrument|chord` (whole song) or `instrument|chord@line.segment` (one occurrence) → frets (`x,3,2,0,1,0`). */
    val shapes: Map<String, String>? = null,
    val star: Boolean = false,
    /** The ids of the lists it is in. */
    val lists: List<String>? = null,
    val source: String? = null, val created: Long, val ts: Long,
    /** The entry as read, so that writing it back keeps fields this version does not know. */
    val raw: JsonObject? = null,
)

/**
 * How songs look on THIS device (the PWA's src/lib/view.js): the instruments shown (the same in
 * every song), font size and diagrams. Not synced: each device plays its own instrument.
 */
data class Look(val instruments: List<String> = listOf("guitar"), val fontScale: Double = 1.0, val diagrams: Boolean = true, val tabs: Boolean = true, val scrollSpeed: Int = 3, val autoStart: Boolean = false, val keepAwake: Boolean = false)

/** The scroll speed goes from 1 to this (the PWA's `SCROLL_MAX`). */
const val SCROLL_MAX = 10

/** Pixels (dp) per second of each speed, as `scrollPxPerSecond` in the PWA: 1 = 2, 10 = 70, each step ×1.48. */
fun scrollPxPerSecond(n: Int): Double = 2 * Math.pow(35.0, (n - 1).toDouble() / (SCROLL_MAX - 1))

/** A list of songs (the PWA's `songbook.lists`): its songs say they are in it, the list keeps their order. */
data class SongList(val id: String, val name: String, val order: List<String> = emptyList(), val created: Long, val ts: Long, val raw: JsonObject? = null)

/** The shapes in the store, the SAME as the PWA's src/lib/repo.js (so each reads what the other writes). */
object SongData {
    const val SONGS = "songbook.songs"
    const val LISTS = "songbook.lists"
    /** The record of `songbook.lists` that keeps the order of the starred songs (the filter «★»); not a list. */
    const val STARRED = "starred"

    /** List ids without repeats; null if none. */
    fun ids(v: kotlinx.serialization.json.JsonElement?): List<String>? =
        (v as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content?.takeIf { s -> s.isNotEmpty() } }?.distinct()?.takeIf { it.isNotEmpty() }

    fun listFrom(e: JsonObject): SongList? {
        val id = (e["id"] as? JsonPrimitive)?.content ?: return null
        val name = str(e, "name")?.takeIf { it.isNotEmpty() } ?: return null
        val ts = num(e, "ts")?.toLong() ?: 0L
        return SongList(id, name, ids(e["order"]) ?: emptyList(), num(e, "created")?.toLong()?.takeIf { it != 0L } ?: ts, ts, e)
    }

    fun listEntry(l: SongList): JsonObject = buildJsonObject {
        l.raw?.forEach { (k, v) -> if (k !in setOf("id", "name", "order", "created", "ts")) put(k, v) }
        put("id", l.id); put("name", l.name); put("order", JsonArray(l.order.map { JsonPrimitive(it) }))
        put("created", l.created); put("ts", l.ts)
    }

    private fun num(o: JsonObject, k: String): Double? = (o[k] as? JsonPrimitive)?.takeIf { !it.isString }?.content?.toDoubleOrNull()
    private fun str(o: JsonObject, k: String): String? = (o[k] as? JsonPrimitive)?.takeIf { it.isString }?.content

    fun fromEntry(e: JsonObject): Song {
        val id = (e["id"] as? JsonPrimitive)?.content ?: throw IllegalStateException("song without id")
        val tr = num(e, "transpose")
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
            instrument = str(e, "instrument")?.takeIf { it in Voicings.IDS },
            grips = grips,
            shapes = (e["shapes"] as? JsonObject)?.mapNotNull { (k, v) ->
                val x = (v as? JsonPrimitive)?.takeIf { it.isString }?.content
                if (x != null && SHAPE_KEY.matches(k)) k to x else null
            }?.toMap()?.takeIf { it.isNotEmpty() },
            star = (e["star"] as? JsonPrimitive)?.booleanOrNull == true,
            lists = ids(e["lists"]),
            source = str(e, "source"),
            created = num(e, "created")?.toLong()?.takeIf { it != 0L } ?: ts, ts = ts,
            raw = e,
        )
    }

    private val SHAPE_KEY = Regex("^[a-z]+\\|.+$")

    /** The known instruments of a list, in the canonical order; null if none. */
    fun instrumentsOf(got: Collection<String>): List<String>? = Voicings.IDS.filter { it in got }.takeIf { it.isNotEmpty() }

    /** The frets of a variant as text, to store it (`shapeKey` in the PWA). */
    fun shapeKey(frets: List<Int?>) = frets.joinToString(",") { it?.toString() ?: "x" }

    // `instruments` and `speed` stay here although songs no longer have them (they are of the device
    // now, in [Look]): listed as known, an old song's value is dropped when it is written back, as the PWA does.
    private val KNOWN = setOf("id", "title", "artist", "body", "key", "transpose", "speed", "instruments", "instrument", "grips", "shapes", "star", "lists", "source", "created", "ts")

    fun toEntry(s: Song): JsonObject = buildJsonObject {
        // What this version does not know goes back as it came (the PWA may be ahead).
        s.raw?.forEach { (k, v) -> if (k !in KNOWN) put(k, v) }
        put("id", s.id); put("title", s.title); put("artist", s.artist); put("body", s.body)
        s.key?.let { put("key", it) }
        put("transpose", s.transpose)
        s.instrument?.let { put("instrument", it) }
        s.shapes?.let { m -> put("shapes", buildJsonObject { m.forEach { (k, v) -> put(k, v) } }) }
        if (s.star) put("star", true)
        s.lists?.takeIf { it.isNotEmpty() }?.let { l -> put("lists", JsonArray(l.map { JsonPrimitive(it) })) }
        s.grips?.let { list ->
            put("grips", JsonArray(list.map { g -> buildJsonObject {
                put("root", g.root); put("quality", g.quality); put("bass", g.bass); put("frets", JsonArray(g.frets.map { JsonPrimitive(it) }))
            } }))
        }
        s.source?.let { put("source", it) }
        put("created", s.created); put("ts", s.ts)
    }

    /** A new or changed song from a draft (`makeSong` in the PWA): rewriting raises `ts`. */
    fun make(d: SongDraft, prev: Song? = null): Song {
        val now = System.currentTimeMillis()
        return Song(
            id = prev?.id ?: UUID.randomUUID().toString(), title = d.title, artist = d.artist, body = SongText.fixChordNames(d.body),
            key = d.key?.takeIf { it.isNotEmpty() }, transpose = d.transpose ?: prev?.transpose ?: 0,
            instrument = (d.instrument ?: prev?.instrument)?.takeIf { it in Voicings.IDS }, grips = d.grips ?: prev?.grips,
            shapes = prev?.shapes, star = prev?.star ?: false, lists = prev?.lists,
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
            val backup = p.vault?.let { VaultBackup(p, s) { k -> k == SongData.SONGS || k == SongData.LISTS } }
            sync = VaultSyncRunner(backup) { onChange?.invoke() }.start()
            profile = p; store = s
        }
    }

    private fun need(): DotrinoStore = store ?: throw IllegalStateException("songbook: not booted")

    fun list(): List<Song> = need().listThread(SongData.SONGS).map(SongData::fromEntry)
    /** Instruments, font size and diagrams: of this device, not synced (the PWA keeps them in localStorage). */
    fun look(context: Context): Look {
        val sp = context.getSharedPreferences("songbook.view", Context.MODE_PRIVATE)
        return Look(
            instruments = SongData.instrumentsOf(sp.getString("instruments", "")!!.split(",")) ?: Look().instruments,
            fontScale = sp.getFloat("fontScale", 1f).toDouble().coerceIn(0.7, 2.0),
            diagrams = sp.getBoolean("diagrams", true),
            tabs = sp.getBoolean("tabs", true),
            scrollSpeed = sp.getInt("scrollSpeed", 3).coerceIn(1, SCROLL_MAX),
            autoStart = sp.getBoolean("autoStart", false),
            keepAwake = sp.getBoolean("keepAwake", false),
        )
    }

    fun saveLook(context: Context, l: Look) {
        context.getSharedPreferences("songbook.view", Context.MODE_PRIVATE).edit()
            .putString("instruments", l.instruments.joinToString(","))
            .putFloat("fontScale", l.fontScale.toFloat()).putBoolean("diagrams", l.diagrams).putBoolean("tabs", l.tabs).putInt("scrollSpeed", l.scrollSpeed).putBoolean("autoStart", l.autoStart).putBoolean("keepAwake", l.keepAwake).apply()
    }

    fun save(s: Song): Song { need().appendMessage(SongData.SONGS, SongData.toEntry(s)); syncSoon(1_500); return s }

    /** Many at once (an import): one write in the store. */
    fun saveMany(songs: List<Song>) {
        need().change { it.merge(mapOf(SongData.SONGS to songs.map(SongData::toEntry))) }
        syncSoon(1_500)
    }

    fun remove(id: String) { need().removeMessage(SongData.SONGS, id); syncSoon(1_500) }

    fun lists(): List<SongList> = need().listThread(SongData.LISTS).mapNotNull(SongData::listFrom)
    fun saveList(l: SongList): SongList { need().appendMessage(SongData.LISTS, SongData.listEntry(l)); syncSoon(1_500); return l }
    fun removeList(id: String) { need().removeMessage(SongData.LISTS, id); syncSoon(1_500) }

    fun syncSoon(wait: Long) { sync?.syncSoon(wait) }
}
