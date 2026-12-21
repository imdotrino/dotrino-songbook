package com.dotrino.songbook

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * The core has to answer EXACTLY what the PWA's core answers: test-vectors/vectors.json is
 * written by the PWA (`node scripts/native-vectors.mjs`) and read here and in the iOS tests.
 */
class CoreTest {
    private val v: JsonObject = Json.parseToJsonElement(
        javaClass.classLoader!!.getResource("vectors.json")!!.readText()
    ).jsonObject

    private fun s(e: JsonElement?): String? = (e as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content
    private fun ints(e: JsonElement?): List<Int> = e!!.jsonArray.map { it.jsonPrimitive.int }

    @Test fun chords() {
        for (c in v["chords"]!!.jsonArray.map { it.jsonObject }) {
            val name = s(c["name"])!!
            val want = c["chord"] as? JsonObject
            val got = Chords.parse(name)
            if (want == null) { assertNull(name, got) } else {
                assertEquals(name, want["root"]!!.jsonPrimitive.int, got!!.root)
                assertEquals(name, s(want["quality"]), got.quality)
                assertEquals(name, s(want["bass"])?.toInt(), got.bass)
                assertEquals(name, want["latin"]!!.jsonPrimitive.booleanOrNull, got.latin)
                assertEquals(name, want["flat"]!!.jsonPrimitive.booleanOrNull, got.flat)
                assertEquals(name, s(c["format"]), Chords.format(got))
                val iv = Chords.intervals(got.quality)
                assertEquals("$name core", ints(c["intervals"]!!.jsonObject["core"]), iv.core.sorted())
                assertEquals("$name optional", ints(c["intervals"]!!.jsonObject["optional"]), iv.optional.sorted())
            }
            assertEquals("$name +2", s(c["up2"]), Chords.transpose(name, 2))
            assertEquals("$name -3", s(c["down3"]), Chords.transpose(name, -3))
            assertEquals("$name +1b", s(c["up1flat"]), Chords.transpose(name, 1, true))
            assertEquals("$name +1#", s(c["up1sharp"]), Chords.transpose(name, 1, false))
        }
    }

    @Test fun voicings() {
        for (c in v["voicings"]!!.jsonArray.map { it.jsonObject }) {
            val name = s(c["name"])!!
            val inst = s(c["instrument"])!!
            val want = c["voicings"]!!.jsonArray.map { o ->
                val x = o.jsonObject
                Voicing(x["frets"]!!.jsonArray.map { s(it)?.toInt() }, x["base"]!!.jsonPrimitive.int, s(x["barre"])?.toInt())
            }
            assertEquals("$inst $name", want, Voicings.forChord(name, inst))
        }
    }

    private fun lineJson(l: Line): JsonElement {
        fun segs(list: List<Segment>) = JsonArray(list.map { g ->
            JsonObject(mapOf("chord" to (g.chord?.let { JsonPrimitive(it) } ?: JsonNull), "text" to JsonPrimitive(g.text), "ann" to JsonPrimitive(g.ann)))
        })
        return when (l) {
            is Line.Section -> JsonObject(mapOf("kind" to JsonPrimitive("section"), "label" to JsonPrimitive(l.label)))
            is Line.Pair -> JsonObject(mapOf("kind" to JsonPrimitive("pair"), "segments" to segs(l.segments)))
            is Line.Chords -> JsonObject(mapOf("kind" to JsonPrimitive("chords"), "segments" to segs(l.segments)))
            is Line.Lyric -> JsonObject(mapOf("kind" to JsonPrimitive("lyric"), "text" to JsonPrimitive(l.text)))
            is Line.Tab -> JsonObject(mapOf("kind" to JsonPrimitive("tab"), "text" to JsonPrimitive(l.text)))
            Line.Blank -> JsonObject(mapOf("kind" to JsonPrimitive("blank")))
        }
    }

    /** The PWA leaves `ann` out of ChordPro segments: absent = false. */
    private fun withAnn(e: JsonElement): JsonElement {
        val o = e.jsonObject
        val segs = o["segments"] ?: return o
        return JsonObject(o + ("segments" to JsonArray(segs.jsonArray.map { g ->
            val x = g.jsonObject
            JsonObject(mapOf("chord" to (x["chord"] ?: JsonNull), "text" to x["text"]!!, "ann" to (x["ann"] ?: JsonPrimitive(false))))
        })))
    }

    @Test fun songs() {
        for (c in v["songs"]!!.jsonArray.map { it.jsonObject }) {
            val body = s(c["body"])!!
            val p = SongText.parse(body)
            val parsed = c["parsed"]!!.jsonObject
            assertEquals(body, parsed["lines"]!!.jsonArray.map(::withAnn), p.lines.map(::lineJson))
            val chords = parsed["chords"]!!.jsonArray.map { s(it)!! }
            assertEquals(body, chords, p.chords)
            assertEquals(body, c["tabLines"]!!.jsonArray.map { it.toString().toInt() }, SongText.tabLines(p.lines).toList())
            for ((k, list) in c["transposed"]!!.jsonObject) {
                val tr = SongText.transposer(p.chords, k.toInt())
                assertEquals("$body $k", list.jsonArray.map { s(it)!! }, p.chords.map(tr))
            }
            for ((k, key) in c["keys"]!!.jsonObject) assertEquals("$body key $k", s(key), SongText.displayKey(null, p.chords, k.toInt()))
        }
    }

    @Test fun texts() {
        for (c in v["texts"]!!.jsonArray.map { it.jsonObject }) {
            val d = Importers.parseText(s(c["text"])!!, s(c["name"])!!)
            val w = c["draft"]!!.jsonObject
            val label = s(c["text"])!!
            assertEquals(label, s(w["title"]), d.title)
            assertEquals(label, s(w["artist"]), d.artist)
            assertEquals(label, s(w["body"]), d.body)
            assertEquals(label, s(w["key"]), d.key)
            assertEquals(label, s(w["transpose"])?.toInt(), d.transpose)
            assertEquals(label, s(w["instrument"]), d.instrument)
            assertEquals(label, s(w["source"]), d.source)
            assertEquals(label, w["grips"]?.jsonArray?.map(::grip), d.grips)
        }
    }

    private fun grip(e: JsonElement): Grip {
        val o = e.jsonObject
        return Grip(o["root"]!!.jsonPrimitive.int, s(o["quality"])!!, o["bass"]!!.jsonPrimitive.int, ints(o["frets"]))
    }

    @Test fun namesLinesGripsDisplay() {
        for (c in v["names"]!!.jsonArray.map { it.jsonObject }) {
            val sp = c["split"]!!.jsonObject
            assertEquals(s(c["name"]), s(sp["artist"])!! to s(sp["title"])!!, Importers.splitName(s(c["name"])!!))
        }
        for (c in v["lines"]!!.jsonArray.map { it.jsonObject }) {
            assertEquals(s(c["line"]), c["chordLine"]!!.jsonPrimitive.booleanOrNull, SongText.isChordLine(s(c["line"])!!))
        }
        val g = v["grips"]!!.jsonObject
        assertEquals(g["grips"]!!.jsonArray.map(::grip), Importers.parseGrips(s(g["value"])!!))
        for (c in v["display"]!!.jsonArray.map { it.jsonObject }) {
            assertEquals(s(c["out"]), SongText.displayKey(s(c["key"]), c["chords"]!!.jsonArray.map { s(it)!! }, c["semis"]!!.jsonPrimitive.int))
        }
    }

    @Test fun sources() {
        val ug = """<div class="js-store" data-content="{&quot;store&quot;:{&quot;page&quot;:{&quot;data&quot;:{&quot;results&quot;:[{&quot;type&quot;:&quot;Chords&quot;,&quot;tab_url&quot;:&quot;https://tabs.ultimate-guitar.com/tab/a/b-chords-1&quot;,&quot;song_name&quot;:&quot;Canción&quot;,&quot;artist_name&quot;:&quot;Grupo&quot;,&quot;version&quot;:2,&quot;rating&quot;:4.84,&quot;votes&quot;:12},{&quot;type&quot;:&quot;Tab&quot;,&quot;tab_url&quot;:&quot;x/tab/y&quot;}]}}}}"></div>"""
        val hits = Sources.ultimateGuitar.parseSearch(ug)
        assertEquals(listOf(Hit("ug", "Canción", "Grupo", "https://tabs.ultimate-guitar.com/tab/a/b-chords-1", "Chords · v2 · 4.8 ★ · 12")), hits)
        val ugSong = """<div class="js-store" data-content="{&quot;store&quot;:{&quot;page&quot;:{&quot;data&quot;:{&quot;tab&quot;:{&quot;song_name&quot;:&quot;S&quot;,&quot;artist_name&quot;:&quot;A&quot;,&quot;tonality_name&quot;:&quot;G&quot;},&quot;tab_view&quot;:{&quot;wiki_tab&quot;:{&quot;content&quot;:&quot;[ch]G[/ch]  [ch]C[/ch]\r\nletra&quot;}}}}}}"></div>"""
        assertEquals(Fetched("S", "A", "G  C\nletra", "G", "u"), Sources.ultimateGuitar.parseSong(ugSong, "u"))
        val cc = """suggest_callback({"response":{"docs":[{"t":"1","d":"x"},{"t":2,"d":"grupo","u":"tema","m":"Tema","a":"Grupo"}]}})"""
        assertEquals(listOf(Hit("cifraclub", "Tema", "Grupo", "https://www.cifraclub.com/grupo/tema/")), Sources.cifraClub.parseSearch(cc))
        val ccSong = """<h1 class="t1">Tema</h1><h2 class="t3"><a href="/g/">Grupo</a></h2><span id="cifra_tom">Tom: <a>Am</a></span><div class="cifra_cnt g-fix"><pre>[Intro] <b>Am</b>  <b>G</b><br>
<b>Am</b>      <b>G</b>
canción &amp; letra</pre></div>"""
        assertEquals(Fetched("Tema", "Grupo", "[Intro] Am  G\n\nAm      G\ncanción & letra", "Am", "u"), Sources.cifraClub.parseSong(ccSong, "u"))
        val lc = """<div id="s_main"><table><tr><td><a href="/grupo/">Grupo</a></td><td><ul><li id='r0'>Hotel Califórnia</li><li id='r1'><a href="#">Otra</a></li></ul></td></tr></table></div>""" +
            """<script>var fns=['hotel_california','otra_cancion'];var NMAX=1;</script><script>function lOpen(n,v) { fn=''+hds[NMAX-n]+'/'+fns[n]; }</script>"""
        assertEquals(listOf(
            Hit("lacuerda", "Hotel Califórnia", "Grupo", "https://acordes.lacuerda.net/grupo/hotel_california.shtml"),
            Hit("lacuerda", "Otra", "Grupo", "https://acordes.lacuerda.net/grupo/otra_cancion.shtml"),
        ), Sources.laCuerda.parseSearch(lc))
        val any = """<html><head><title>Grupo - Tema | Sitio</title></head><body><script>var C = 1</script><div><p>C   G</p><p>la letra</p><p>Am  F</p><p>otra</p></div></body></html>"""
        assertEquals(Fetched("Tema", "Grupo", "C   G\nla letra\nAm  F\notra", null, "https://example.com/x"), Sources.parseAnyPage(any, "https://example.com/x"))
    }

    /** Cifra Club's 2026 page, as the in-app browser sees it: JSON-LD, the key in a button, zero-width spaces. */
    @Test fun cifraClubNewPage() {
        val html = """<html><head><script type="application/ld+json">{"@context":"https://schema.org","@type":["MusicRecording","Article"],"name":"Grupo - Tema","byArtist":{"@type":"MusicGroup","name":"Grupo"}}</script></head><body>""" +
            """<h2 class="u-srOnly">Menú principal</h2><h1><span>Tema</span><span>(Cifra verificada)</span></h1>""" +
            """<div><span>Tono<!-- -->: </span> <button type="button" class="eVroG" data-anchor="--chord-tone">Em</button></div>""" +
            "<pre class=\"_crVx\">[Intro]\n\u200B   <b>Em</b>   <b>B7</b>\n\u200Bletra</pre></body></html>"
        val r = Sources.cifraClub.parseSong(html, "https://www.cifraclub.com/grupo/tema/")
        assertEquals(Fetched("Tema", "Grupo", "[Intro]\n   Em   B7\nletra", "Em", "https://www.cifraclub.com/grupo/tema/"), r)
    }

    @Test fun fixesLatinChords() {
        for (f in v["fixes"]!!.jsonArray) {
            val o = f.jsonObject
            assertEquals(s(o["body"]), s(o["out"]), SongText.fixChordNames(s(o["body"])!!))
        }
    }

    /** Writing a song back keeps what this version does not know (the PWA may be ahead). */
    @Test fun keepsUnknownFields() {
        val e = Json.parseToJsonElement("""{"id":"a","title":"T","artist":"","body":"C","transpose":0,"speed":3,
            "instruments":["ukulele","guitar"],"shapes":{"guitar|C":"x,3,2,0,1,0","guitar|C@0.0":"x,3,5,5,5,3"},"star":true,
            "future":{"x":1},"created":1,"ts":2}""").jsonObject
        val song = SongData.fromEntry(e)
        assertEquals(true, song.star)
        assertEquals("x,3,5,5,5,3", song.shapes!!["guitar|C@0.0"])
        val out = SongData.toEntry(song.copy(transpose = 2))
        assertEquals(e["future"], out["future"])
        assertEquals(e["shapes"], out["shapes"])
        assertNull(out["instruments"])   // of the device now (Look), not of the song
        assertNull(out["speed"])         // also of the device now
        assertEquals(true, out["star"]!!.jsonPrimitive.booleanOrNull)
        assertEquals(2, out["transpose"]!!.jsonPrimitive.int)
        assertNull(SongData.toEntry(song.copy(star = false))["star"])
    }

    /** The tuner gives what the PWA gives: same tone (synth), frequency within ±0.05 Hz, same note and string. */
    @Test fun tuner() {
        val list = v["tuner"]!!.jsonArray
        check(list.isNotEmpty())
        for (e in list.map { it.jsonObject }) {
            val f = e["freq"]!!.jsonPrimitive.content.toDouble()
            val sr = e["sampleRate"]!!.jsonPrimitive.content.toDouble()
            val h = e["harmonics"]!!.jsonArray.map { it.jsonPrimitive.content.toDouble() }
            val p = TunerCore.detectPitch(TunerCore.synth(f, sr, e["n"]!!.jsonPrimitive.int, h), sr)
            val want = s(e["detected"])?.toDouble()
            if (want == null) { assertNull("$f", p); continue }
            org.junit.Assert.assertEquals("$f", want, p!!.freq, 0.05)
            assertEquals("$f note", e["note"]!!.jsonObject["midi"]!!.jsonPrimitive.int, TunerCore.noteOf(p.freq).midi)
            assertEquals("$f name", s(e["note"]!!.jsonObject["name"]), TunerCore.noteOf(p.freq).name)
            val inst = Voicings.INSTRUMENTS.getValue(s(e["instrument"])!!)
            assertEquals("$f string", e["string"]!!.jsonPrimitive.int, TunerCore.nearestString(p.freq, inst.tuning).index)
        }
        assertEquals("up", TunerCore.tuneDirection(-20.0))
        assertEquals("in", TunerCore.tuneDirection(3.0))
        assertEquals("down", TunerCore.tuneDirection(12.0))
    }

    @Test fun tunerBand() {
        for (e in v["tunerBand"]!!.jsonArray.map { it.jsonObject }) {
            val sr = e["sampleRate"]!!.jsonPrimitive.content.toDouble()
            val want = e["impulse"]!!.jsonArray.map { it.jsonPrimitive.content.toDouble() }
            val imp = DoubleArray(want.size).also { it[0] = 1.0 }
            val got = TunerCore.BandFilter(sr).process(imp)
            want.forEachIndexed { i, w -> org.junit.Assert.assertEquals("$sr [$i]", w, got[i], 1e-9) }
        }
    }

    @Test fun tunerReadings() {
        val chroma = TunerCore.Chromatic()
        val stable = TunerCore.Stabilizer(listOf(40, 45, 50, 55, 59, 64))
        val list = v["tunerReadings"]!!.jsonArray.map { it.jsonObject }
        check(list.isNotEmpty())
        for (e in list) {
            val f = s(e["freq"])?.toDouble()
            val t = e["t"]!!.jsonPrimitive.content.toDouble()
            val r = f?.let { TunerCore.Pitch(it, e["clarity"]!!.jsonPrimitive.content.toDouble()) }
            val c = chroma.push(r, t)
            val st = stable.push(r, t)
            val wc = e["chromatic"] as? JsonObject
            if (wc == null) assertNull("t=$t chromatic", c) else {
                org.junit.Assert.assertEquals("t=$t chroma freq", wc["freq"]!!.jsonPrimitive.content.toDouble(), c!!.freq, 1e-6)
                assertEquals("t=$t chroma midi", wc["midi"]!!.jsonPrimitive.int, c.midi)
                org.junit.Assert.assertEquals("t=$t chroma cents", wc["cents"]!!.jsonPrimitive.content.toDouble(), c.cents, 1e-6)
            }
            val ws = e["stable"] as? JsonObject
            if (ws == null) assertNull("t=$t stable", st) else {
                org.junit.Assert.assertEquals("t=$t stable freq", ws["freq"]!!.jsonPrimitive.content.toDouble(), st!!.freq, 1e-6)
                assertEquals("t=$t stable index", ws["index"]!!.jsonPrimitive.int, st.index)
                org.junit.Assert.assertEquals("t=$t stable cents", ws["cents"]!!.jsonPrimitive.content.toDouble(), st.cents, 1e-6)
            }
        }
    }

    /** The auto start answers what the PWA answers: templates, chroma of synthetic chords, and the listener. */
    @Test fun listen() {
        for (e in v["listenTemplates"]!!.jsonArray.map { it.jsonObject }) {
            val name = s(e["name"])!!
            val want = (e["template"] as? JsonArray)?.map { it.jsonPrimitive.content.toDouble() }
            val got = Listen.chordTemplate(name)
            if (want == null) { assertNull(name, got); continue }
            want.forEachIndexed { i, w -> org.junit.Assert.assertEquals("$name [$i]", w, got!![i], 1e-6) }
        }
        val byName = mutableMapOf<String, DoubleArray>()
        for (e in v["listenChroma"]!!.jsonArray.map { it.jsonObject }) {
            val name = s(e["name"])!!
            val notes = ints(e["notes"])
            val x = DoubleArray(8192) { i ->
                var y = 0.0
                for (m in notes) for (h in 1..5) y += Math.sin(2 * Math.PI * (440.0 * Math.pow(2.0, (m - 69) / 12.0)) * h * i / 48000) / Math.pow(h.toDouble(), 1.5)
                0.05 * y
            }
            val got = Listen.chroma(Listen.spectrum(x), 48000.0, 8192)
            val want = e["chroma"]!!.jsonArray.map { it.jsonPrimitive.content.toDouble() }
            want.forEachIndexed { i, w -> org.junit.Assert.assertEquals("$name [$i]", w, got[i], 1e-6) }
            byName[name] = want.toDoubleArray()
        }
        val listener = Listen.ChordListener(v["listenSong"]!!.jsonArray.map { it.jsonPrimitive.content })
        for (e in v["listenSeq"]!!.jsonArray.map { it.jsonObject }) {
            val chord = s(e["chord"])
            val t = e["t"]!!.jsonPrimitive.content.toDouble()
            val out = e["out"]!!.jsonObject
            val r = listener.push(chord?.let { byName.getValue(it) }, t)
            assertEquals("t=$t heard", s(out["heard"]), r.heard)
            assertEquals("t=$t start", out["start"]!!.jsonPrimitive.booleanOrNull, r.start)
        }
    }

    @Test fun lists() {
        val e = Json.parseToJsonElement("""{"id":"s","title":"T","artist":"","body":"C","transpose":0,"speed":3,"lists":["a","b","a",""],"created":1,"ts":2}""").jsonObject
        val song = SongData.fromEntry(e)
        assertEquals(listOf("a", "b"), song.lists)
        assertEquals(listOf("a", "b"), SongData.toEntry(song)["lists"]!!.jsonArray.map { it.jsonPrimitive.content })
        assertNull(SongData.toEntry(song.copy(lists = null))["lists"])
        val l = SongData.listFrom(Json.parseToJsonElement("""{"id":"a","name":"Misa","order":["s","t"],"created":1,"ts":3,"x":1}""").jsonObject)!!
        assertEquals("Misa", l.name); assertEquals(listOf("s", "t"), l.order)
        val back = SongData.listEntry(l)
        assertEquals("Misa", back["name"]!!.jsonPrimitive.content)
        assertEquals(listOf("s", "t"), back["order"]!!.jsonArray.map { it.jsonPrimitive.content })
        assertNull(SongData.listFrom(Json.parseToJsonElement("""{"id":"b","name":"","ts":1}""").jsonObject))
    }

    /** The PWA writes what was removed as null (its store merges entries): read as absent. */
    @Test fun nullsAreAbsent() {
        val e = Json.parseToJsonElement("""{"id":"s","title":"T","artist":"","body":"C","transpose":0,"speed":3,"key":null,"instrument":null,"grips":null,"shapes":null,"source":null,"star":null,"lists":null,"created":1,"ts":2}""").jsonObject
        val song = SongData.fromEntry(e)
        assertEquals(false, song.star); assertNull(song.lists); assertNull(song.key); assertNull(song.instrument)
        assertNull(song.grips); assertNull(song.shapes); assertNull(song.source)
        val out = SongData.toEntry(song)
        for (k in listOf("star", "lists", "key", "instrument", "grips", "shapes", "source")) assertNull(k, out[k])
        // The order of «★» is a record of songbook.lists with the id «starred».
        val star = SongData.listFrom(Json.parseToJsonElement("""{"id":"starred","name":"★","order":["s"],"created":1,"ts":2}""").jsonObject)!!
        assertEquals(SongData.STARRED, star.id); assertEquals(listOf("s"), star.order)
    }

    // ---- share nearby (src/lib/share.js) ----

    private fun shareJson(m: Share.Merge): JsonObject {
        fun list(l: Share.LocalList) = kotlinx.serialization.json.buildJsonObject {
            put("id", JsonPrimitive(l.id)); put("name", JsonPrimitive(l.name))
            put("order", JsonArray(l.order.map { JsonPrimitive(it) }))
            l.created?.let { put("created", JsonPrimitive(it)) }; l.ts?.let { put("ts", JsonPrimitive(it)) }
        }
        return kotlinx.serialization.json.buildJsonObject {
            put("addSongs", JsonArray(m.addSongs))
            put("addLists", JsonArray(m.addLists.map(::list)))
            put("updateLists", JsonArray(m.updateLists.map(::list)))
            put("patchSongs", JsonArray(m.patchSongs.map { (id, ls) -> kotlinx.serialization.json.buildJsonObject { put("id", JsonPrimitive(id)); put("lists", JsonArray(ls.map { JsonPrimitive(it) })) } }))
            put("skipped", JsonPrimitive(m.skipped)); put("copies", JsonPrimitive(m.copies))
        }
    }

    /** Numbers compared by value (1000 and 1000.0 are the same), the rest as JSON. */
    private fun norm(e: JsonElement): JsonElement = when (e) {
        is JsonObject -> JsonObject(e.mapValues { norm(it.value) })
        is JsonArray -> JsonArray(e.map(::norm))
        is JsonPrimitive -> if (!e.isString && e !is JsonNull) e.content.toDoubleOrNull()?.let { JsonPrimitive(it) } ?: e else e
        else -> e
    }

    @Test fun shareMerge() {
        for (c in v["shareCases"]!!.jsonArray.map { it.jsonObject }) {
            val name = s(c["name"])!!
            val local = c["local"]!!.jsonObject
            val songs = local["songs"]!!.jsonArray.map { it.jsonObject }.map { o ->
                Share.LocalSong(s(o["id"])!!, s(o["title"])!!, s(o["artist"]) ?: "", s(o["body"])!!, (o["lists"] as? JsonArray)?.map { s(it)!! })
            }
            val lists = local["lists"]!!.jsonArray.map { it.jsonObject }.map { o ->
                Share.LocalList(s(o["id"])!!, s(o["name"])!!, o["order"]!!.jsonArray.map { s(it)!! }, s(o["created"])?.toDouble()?.toLong(), s(o["ts"])?.toDouble()?.toLong())
            }
            val ids = c["ids"]!!.jsonArray.map { s(it)!! }.iterator()
            val payload = Share.read(c["payload"])!!
            val got = Share.merge(songs, lists, payload, { ids.next() }, c["now"]!!.jsonPrimitive.content.toLong())
            assertEquals(name, norm(c["out"]!!), norm(shareJson(got)))
        }
    }

    @Test fun shareRead() {
        for (c in v["shareRead"]!!.jsonArray.map { it.jsonObject }) {
            val want = c["out"]
            val got = Share.read(c["input"])
            if (want == null || want is JsonNull) assertNull(c["input"].toString(), got)
            else assertEquals(c["input"].toString(), norm(want), norm(Share.toJson(got!!)))
        }
    }

    @Test fun sharePrintsAndListKeys() {
        for (c in v["sharePrints"]!!.jsonArray.map { it.jsonObject }) {
            val so = c["song"]!!.jsonObject
            assertEquals(s(c["print"]), Share.print(s(so["title"])!!, s(so["artist"]), s(so["body"])!!))
        }
        for (c in v["listKeys"]!!.jsonArray.map { it.jsonObject }) assertEquals(s(c["name"]), s(c["key"]), Share.listKey(s(c["name"])!!))
    }

    /** LaCuerda: the file name comes from the page's fns/lOpen, not from the title (real script, 2026-12-21). */
    @Test fun laCuerdaSlugs() {
        val direct = "<script>var fns=['crema_de_estrellas','telaranias','picnic_en_el_4o_b'];\nvar NMAX=2;</script>" +
            "<script>function lOpen(n,v) { fn=''+hds[NMAX-n]+'/'+fns[n]; if (v==0) aOpen('/'+fn); else sOpen(fn,v); }</script>"
        assertEquals("telaranias", Sources.lcSongSlugs(direct)!!(1))
        assertEquals("picnic_en_el_4o_b", Sources.lcSongSlugs(direct)!!(2))
        val reversed = "<script>var fns=['corazon_clandestino','amor_clandestino','clandestino'];\nvar NMAX=2;</script>" +
            "<script>function lOpen(n,v) { fn=''+hds[NMAX-n]+'/'+fns[NMAX-n]; if (v==0) aOpen('/'+fn); else sOpen(fn,v); }</script>"
        assertEquals("clandestino", Sources.lcSongSlugs(reversed)!!(0))
        assertEquals("corazon_clandestino", Sources.lcSongSlugs(reversed)!!(2))
        assertNull(Sources.lcSongSlugs("<table id=s_main></table>"))
        val results = "<table id=s_main><tr><td><a href=\"/soda_stereo/\">Soda Stereo</a><ul><li id='r001'>Telarañas</li></ul></td></tr></table>" + direct
        assertEquals("https://acordes.lacuerda.net/soda_stereo/telaranias.shtml", Sources.laCuerda.parseSearch(results).single().url)
        val artistPage = "<link rel='canonical' href='https://acordes.lacuerda.net/manu_chao/'><div class=a_tit><h1>Canciones y acordes de Manu Chao (chords)</h1></div>" +
            "<ul id=b_main><li id='r001' lcd='R-1'><a href=\"clandestino\">Clandestino <em>acordes</em></A></li><li id='r002'><a href=\"bongo_bong\">Bongo Bong</a></li></ul><script>popOrder = [2,1];</script>"
        val hits = Sources.laCuerda.parseSearch(artistPage)
        assertEquals(listOf("Bongo Bong", "Clandestino"), hits.map { it.title })
        assertEquals("Manu Chao", hits[0].artist)
        assertEquals("https://acordes.lacuerda.net/manu_chao/clandestino.shtml", hits[1].url)
    }
}
