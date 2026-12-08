package com.dotrino.songbook

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * SHARE NEARBY: the message that travels (sealed) from one device to another and how it is
 * MERGED into the receiver's library without deleting anything. The PWA's `src/lib/share.js`,
 * checked against the golden vectors (`shareCases`, `shareRead`, `sharePrints`, `listKeys`).
 * Format and rules: docs/compartir.md.
 */
object Share {
    const val T = "songbook.share"
    const val V = 1
    private const val MAX_SONGS = 20000
    private const val MAX_LISTS = 1000

    /** The fields of a song that travel. The star and the lists are each person's own: no. */
    private val SONG_FIELDS = listOf("id", "title", "artist", "body", "key", "transpose", "speed", "instrument", "grips", "shapes", "source", "created", "ts")

    data class ShareList(val id: String, val name: String, val order: List<String>)
    /** [songs]: each song as it travels (only [SONG_FIELDS]). */
    data class Payload(val nick: String, val songs: List<JsonObject>, val lists: List<ShareList>)

    /** A song of the receiver's library, as the merge needs it. */
    data class LocalSong(val id: String, val title: String, val artist: String, val body: String, val lists: List<String>? = null)
    data class LocalList(val id: String, val name: String, val order: List<String>, val created: Long? = null, val ts: Long? = null)

    data class Merge(
        /** New songs (each with the lists it got in [JsonObject] key `lists`). */
        val addSongs: List<JsonObject>,
        val addLists: List<LocalList>,
        val updateLists: List<LocalList>,
        /** Songs of the receiver that join a list: their whole new `lists`. */
        val patchSongs: List<Pair<String, List<String>>>,
        val skipped: Int,
        val copies: Int,
    )

    private fun pick(s: JsonObject): JsonObject = buildJsonObject {
        for (k in SONG_FIELDS) { val v = s[k]; if (v != null && v !is JsonNull) put(k, v) }
    }

    /** The message to send: the songs (no star, no lists) and the lists with their order (only songs that travel). */
    fun build(nick: String, songs: List<Song>, lists: List<SongList>): JsonObject {
        val ids = songs.map { it.id }.toSet()
        return toJson(Payload(nick, songs.map { pick(SongData.toEntry(it)) },
            lists.filter { it.id != SongData.STARRED }.map { l -> ShareList(l.id, l.name, l.order.filter { it in ids }) }))
    }

    fun toJson(p: Payload): JsonObject = buildJsonObject {
        put("t", T); put("v", V); put("nick", p.nick)
        put("songs", JsonArray(p.songs))
        put("lists", buildJsonArray {
            for (l in p.lists) add(buildJsonObject {
                put("id", l.id); put("name", l.name)
                put("order", buildJsonArray { l.order.forEach { add(JsonPrimitive(it)) } })
            })
        })
    }

    private fun str(o: JsonObject, k: String): String? = (o[k] as? JsonPrimitive)?.takeIf { it.isString }?.content

    /** What arrived, checked: a well-formed share message, or null (something else, another version, broken). */
    fun read(msg: JsonElement?): Payload? {
        val m = msg as? JsonObject ?: return null
        if (str(m, "t") != T) return null
        val v = (m["v"] as? JsonPrimitive)?.takeIf { !it.isString }?.content?.toDoubleOrNull()
        if (v != V.toDouble()) return null
        val rawSongs = m["songs"] as? JsonArray ?: return null
        if (rawSongs.size > MAX_SONGS) return null
        val rawLists = when (val l = m["lists"]) { null, is JsonNull -> JsonArray(emptyList()); is JsonArray -> l; else -> return null }
        if (rawLists.size > MAX_LISTS) return null
        val songs = rawSongs.map { e ->
            val s = e as? JsonObject ?: return null
            if (str(s, "id").isNullOrEmpty()) return null
            if (str(s, "title") == null || str(s, "body") == null) return null
            JsonObject(pick(s) + ("artist" to JsonPrimitive(str(s, "artist") ?: "")))
        }
        val lists = rawLists.map { e ->
            val l = e as? JsonObject ?: return null
            val id = str(l, "id")
            if (id.isNullOrEmpty() || id == SongData.STARRED) return null
            val name = str(l, "name")?.trim()
            val order = l["order"] as? JsonArray
            if (name.isNullOrEmpty() || order == null) return null
            ShareList(id, name, order.mapNotNull { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content?.takeIf { s -> s.isNotEmpty() } }.distinct())
        }
        val nick = str(m, "nick")?.let { if (it.length > 60) it.substring(0, 60) else it } ?: ""
        return Payload(nick, songs, lists)
    }

    /** The fingerprint of a song: title, artist and lyrics as they are (ends trimmed, line breaks as `\n`), case-sensitive. */
    fun print(title: String, artist: String?, body: String): String =
        listOf(title.trim(), (artist ?: "").trim(), body.replace(Regex("\r\n?"), "\n").trim()).joinToString("\u0000")

    /** A list name to compare: no accents, no capitals, no spaces at the ends. */
    fun listKey(s: String): String =
        java.text.Normalizer.normalize(s, java.text.Normalizer.Form.NFD).replace(Regex("\\p{M}"), "").lowercase(java.util.Locale.ROOT).trim()

    /** JavaScript's truthiness, for `s.created || now`. */
    private fun truthy(e: JsonElement): Boolean = when (e) {
        is JsonNull -> false
        is JsonPrimitive -> if (e.isString) e.content.isNotEmpty() else e.content != "false" && (e.content.toDoubleOrNull()?.let { it != 0.0 && !it.isNaN() } ?: true)
        else -> true
    }

    private fun printOf(s: JsonObject) = print(str(s, "title") ?: "", str(s, "artist"), str(s, "body") ?: "")

    /**
     * MERGES what arrived into the receiver's library. Nothing of theirs is deleted or changed: it only adds.
     * Same fingerprint → not added; a known id but different → a COPY with a new id; new → as is,
     * no star, `ts = now`. A list with a known id or the same name gets the missing songs at the
     * end; otherwise it is created. The receiver's songs that join a list only gain that list.
     */
    fun merge(localSongs: List<LocalSong>, localLists: List<LocalList>, incoming: Payload, newId: () -> String, now: Long): Merge {
        val byPrint = HashMap<String, String>()
        for (s in localSongs) byPrint.putIfAbsent(print(s.title, s.artist, s.body), s.id)
        val taken = localSongs.map { it.id }.toMutableSet()
        val idMap = HashMap<String, String>()
        val added = LinkedHashMap<String, JsonObject>()
        var skipped = 0
        var copies = 0
        for (s in incoming.songs) {
            val p = printOf(s)
            val sid = str(s, "id")!!
            val have = byPrint[p]
            if (have != null) { idMap[sid] = have; skipped++; continue }
            var id = sid
            if (id in taken) { id = newId(); copies++ }
            taken.add(id); byPrint[p] = id; idMap[sid] = id
            added[id] = JsonObject(s + mapOf(
                "id" to JsonPrimitive(id),
                "created" to (s["created"]?.takeIf { truthy(it) } ?: JsonPrimitive(now)),
                "ts" to JsonPrimitive(now),
            ))
        }
        val songLists = HashMap<String, MutableList<String>>()
        val gains = LinkedHashMap<String, LinkedHashSet<String>>()
        val addLists = mutableListOf<LocalList>()
        val updated = LinkedHashMap<String, LocalList>()
        // The lists being built, mutable while merging.
        class Work(val id: String, val name: String, val order: MutableList<String>, val created: Long?, val ts: Long?, val isNew: Boolean)
        val newWork = mutableListOf<Work>()
        val updWork = LinkedHashMap<String, Work>()
        for (l in incoming.lists) {
            val members = l.order.mapNotNull { idMap[it] }.distinct()
            val w: Work = newWork.firstOrNull { it.id == l.id || listKey(it.name) == listKey(l.name) }
                ?: updWork[l.id]
                ?: (localLists.firstOrNull { it.id == l.id } ?: localLists.firstOrNull { listKey(it.name) == listKey(l.name) })?.let { t ->
                    updWork[t.id] ?: Work(t.id, t.name, t.order.toMutableList(), t.created, t.ts, false)
                }
                ?: Work(l.id, l.name, mutableListOf(), now, now, true).also { newWork.add(it) }
            val before = w.order.size
            for (id in members) {
                if (id !in w.order) w.order.add(id)
                if (id in added) {
                    val cur = songLists.getOrPut(id) { mutableListOf() }
                    if (w.id !in cur) cur.add(w.id)
                } else {
                    val cur = localSongs.firstOrNull { it.id == id }?.lists ?: emptyList()
                    if (w.id !in cur) gains.getOrPut(id) { LinkedHashSet() }.add(w.id)
                }
            }
            if (!w.isNew && (w.order.size != before || updWork.containsKey(w.id))) updWork[w.id] = w
        }
        for (w in newWork) addLists.add(LocalList(w.id, w.name, w.order.toList(), w.created, w.ts))
        for (w in updWork.values) updated[w.id] = LocalList(w.id, w.name, w.order.toList(), w.created, now)
        val addSongs = added.values.map { s ->
            val ls = songLists[str(s, "id")]
            if (ls.isNullOrEmpty()) s else JsonObject(s + ("lists" to buildJsonArray { ls.forEach { add(JsonPrimitive(it)) } }))
        }
        val patch = gains.map { (id, g) ->
            val cur = localSongs.firstOrNull { it.id == id }?.lists ?: emptyList()
            id to (cur + g.filter { it !in cur })
        }
        return Merge(addSongs, addLists, updated.values.toList(), patch, skipped, copies)
    }
}
