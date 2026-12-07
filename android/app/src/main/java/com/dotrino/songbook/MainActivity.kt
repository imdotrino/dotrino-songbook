package com.dotrino.songbook

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Typeface
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.util.TypedValue
import android.view.Choreographer
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import com.dotrino.sdk.ui.DotrinoLocale
import com.dotrino.sdk.ui.DotrinoTopbar
import com.dotrino.sdk.ui.DotrinoWebActivity
import com.dotrino.sdk.ui.IdentityRequired
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The app, the same as the PWA: the library (filter, sort, new, import, search the web), a song
 * (chords over the lyrics, transpose, instrument, diagrams, auto scroll), the editor and the web
 * search. Plain native views (CONVENCIONES §16.2).
 */
class MainActivity : Activity() {
    private enum class View_ { LIBRARY, SONG, EDIT, WEB, PAGE }

    /** What the editor holds. [extra] = what an import brings and is not edited (speed, grips…). */
    private class Draft(val id: String?, var title: String, var artist: String, var key: String, var body: String, val source: String?, val extra: SongDraft? = null)

    private class Group(val source: Source, var busy: Boolean = true, var hits: List<Hit> = emptyList(), var error: String? = null)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var booted = false
    private var songs: List<Song> = emptyList()
    private var look = Look()
    private var view = View_.LIBRARY
    private var currentId: String? = null
    private var draft: Draft? = null
    private var filter = ""
    /** "title", "artist" or "star" (starred first). */
    private var sort = "title"
    private var webQuery = ""
    private var groups: List<Group> = emptyList()
    private var opening: String? = null
    private var pendingIntent: Intent? = null

    private var content: FrameLayout? = null
    private var listHost: LinearLayout? = null
    private var groupsHost: LinearLayout? = null
    private var songScroll: ScrollView? = null
    private var scrollerBar: LinearLayout? = null
    private var popup: View? = null

    override fun attachBaseContext(base: Context) = super.attachBaseContext(DotrinoLocale.wrap(base))

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        I18n.load(this)
        pendingIntent = intent
        setContentView(shell())
        boot()
    }

    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); setIntent(intent); if (booted) receive(intent) else pendingIntent = intent }
    override fun onResume() { super.onResume(); if (booted) SongbookApp.syncSoon(0) }
    override fun onPause() { stopScroll(); tuner?.pause(); super.onPause() }
    override fun onDestroy() { SongbookApp.onChange = null; stopScroll(); tuner?.close(); scope.cancel(); super.onDestroy() }

    // ---------- tuner ----------

    private var tuner: TunerSheet? = null

    /** The tuner, over whatever screen; it starts on the first instrument shown. Back closes it (it is a dialog). */
    private fun openTuner() {
        tuner?.close()
        tuner = TunerSheet(this, look.instruments.first()) { tuner = null }.also { it.show() }
    }

    @Deprecated("Activity without AndroidX")
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        @Suppress("DEPRECATION") super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == TunerSheet.PERMISSION_REQUEST) tuner?.onPermission(grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED)
    }

    // ---------- «back» ----------

    @Deprecated("Activity without AndroidX: below Android 13 the back button still comes here")
    override fun onBackPressed() { if (!goBack()) @Suppress("DEPRECATION") super.onBackPressed() }

    private val backCb: Any? = if (android.os.Build.VERSION.SDK_INT >= 33) android.window.OnBackInvokedCallback { goBack() } else null
    private var backOn = false

    private fun syncBack() {
        if (android.os.Build.VERSION.SDK_INT < 33) return
        val want = view != View_.LIBRARY || popup != null
        if (want == backOn) return
        val cb = backCb as android.window.OnBackInvokedCallback
        if (want) onBackInvokedDispatcher.registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, cb)
        else onBackInvokedDispatcher.unregisterOnBackInvokedCallback(cb)
        backOn = want
    }

    /** From any screen back to the library; from the editor of a song that existed, to the song. */
    private fun goBack(): Boolean {
        if (popup != null) { closePopup(); return true }
        when (view) {
            View_.LIBRARY -> return false
            View_.EDIT -> { val id = draft?.id; draft = null; if (id != null) openSong(id) else show(View_.LIBRARY) }
            View_.PAGE -> { pageUrl = null; show(View_.WEB) }
            else -> show(View_.LIBRARY)
        }
        return true
    }

    // ---------- start ----------

    private fun boot() {
        if (!IdentityRequired.check(this)) { showProblem(t("native.noIdentityApp")); return }
        showMessage(t("boot.loading"))
        scope.launch {
            try {
                SongbookApp.boot(this@MainActivity)
                withContext(Dispatchers.IO) { songs = SongbookApp.list() }
                look = SongbookApp.look(this@MainActivity)
                booted = true
                SongbookApp.onChange = { runOnUiThread { refresh() } }
                setContentView(shell())
                show(view)
                pendingIntent?.let { pendingIntent = null; receive(it) }
            } catch (e: SongbookApp.BootError) {
                when (e.code) {
                    "no-identity-app" -> { IdentityRequired.show(this@MainActivity); showProblem(t("native.noIdentityApp")) }
                    "no-profile", "no-profile-keys" -> showProblem(t("native.noProfile"), profileActions = true)
                    else -> showProblem(t("errors.other", "message" to (e.message ?: e.code)))
                }
            } catch (e: Exception) { showProblem(t("errors.other", "message" to (e.message ?: e.toString()))) }
        }
    }

    private fun refresh() {
        if (!booted || isFinishing) return
        songs = SongbookApp.list()
        when (view) {
            View_.LIBRARY -> renderList()
            View_.SONG -> if (currentSong() == null) show(View_.LIBRARY) else show(View_.SONG)
            else -> {}
        }
    }

    private fun showMessage(msg: String) {
        val c = content ?: return
        c.removeAllViews()
        c.addView(label(msg, 16f, col(R.color.n_muted)).apply { gravity = Gravity.CENTER }, full())
    }

    private fun showProblem(msg: String, profileActions: Boolean = false) {
        val c = content ?: return
        c.removeAllViews()
        c.addView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER; setPadding(px(32), px(32), px(32), px(32))
            add(label(msg, 16f, col(R.color.n_muted)).apply { gravity = Gravity.CENTER; tag = "boot-error" })
            if (profileActions) {
                add(pill(t("native.createProfile"), filled = true) { DotrinoWebActivity.open(this@MainActivity, DotrinoTopbar.CREATE_URL) }.apply { tag = "create-profile" }, top = 20, width = WRAP)
                add(pill(t("native.adoptProfile")) { DotrinoWebActivity.open(this@MainActivity, DotrinoTopbar.ADOPT_URL) }.apply { tag = "adopt-profile" }, top = 12, width = WRAP)
            }
            add(pill(t("boot.retry"), filled = !profileActions) { boot() }.apply { tag = "boot-retry" }, top = 20, width = WRAP)
        }, full())
    }

    private fun full() = FrameLayout.LayoutParams(MATCH, MATCH)

    private fun shell(): View = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        setBackgroundColor(col(R.color.n_bg))
        fitsSystemWindows = true
        addView(DotrinoTopbar(this@MainActivity, repo = "imdotrino/dotrino-songbook",
            brand = DotrinoTopbar.Brand(t("app"), R.drawable.songbook_brand),
            profile = SongbookApp.profile?.topbar(),
        ) { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(DotrinoTopbar.HOME))) }.view)
        content = FrameLayout(this@MainActivity)
        addView(content, LinearLayout.LayoutParams(MATCH, 0, 1f))
    }

    private fun show(v: View_) {
        if (v != View_.SONG) stopScroll()
        if (v != View_.PAGE) page?.let { it.stopLoading(); it.destroy(); page = null }
        view = v
        popup = null
        val c = content ?: return
        c.removeAllViews()
        listHost = null; groupsHost = null; songScroll = null; scrollerBar = null
        when (v) {
            View_.LIBRARY -> c.addView(libraryView(), full())
            View_.SONG -> songView()?.let { c.addView(it, full()) } ?: run { view = View_.LIBRARY; c.addView(libraryView(), full()) }
            View_.EDIT -> c.addView(editorView(), full())
            View_.WEB -> c.addView(webView(), full())
            View_.PAGE -> c.addView(pageView(), full())
        }
        syncBack()
    }

    // ---------- library ----------

    private fun fold(s: String) = java.text.Normalizer.normalize(s, java.text.Normalizer.Form.NFD).replace(Regex("\\p{M}"), "").lowercase()

    private fun visibleSongs(): List<Song> {
        val q = fold(filter.trim())
        val rows = if (q.isEmpty()) songs else songs.filter { fold("${it.title} ${it.artist}").contains(q) || fold(it.body).contains(q) }
        val key: (Song) -> String = if (sort == "artist") { s -> fold("${s.artist.ifEmpty { "~" }} ${s.title}") } else { s -> fold(s.title) }
        val coll = java.text.Collator.getInstance(java.util.Locale.forLanguageTag(if (I18n.lang == "es") "es" else "en"))
        val stars = sort == "star"
        return rows.sortedWith { a, b -> (if (stars) b.star.compareTo(a.star) else 0).takeIf { it != 0 } ?: coll.compare(key(a), key(b)) }
    }

    private fun libraryView(): View = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        tag = "library"
        val top = LinearLayout(this@MainActivity).apply { orientation = LinearLayout.VERTICAL; setPadding(px(14), px(12), px(14), px(4)) }
        top.add(field(t("library.filter")).apply {
            tag = "library-filter"; contentDescription = t("library.filter")
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            setText(filter)
            onText { filter = it; renderList() }
        })
        top.add(LinearLayout(this@MainActivity).apply {
            addView(pill(t("library.new"), filled = true) { startEdit(Draft(null, "", "", "", "", null)) }.apply { tag = "song-new" })
            addView(pill(t("library.import")) { pickFiles() }.apply { tag = "song-import" }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(8) })
            addView(pill(t("library.web")) { webQuery = filter.trim(); groups = emptyList(); show(View_.WEB); if (webQuery.isNotEmpty()) search() }.apply { tag = "web-search" },
                LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(8) })
            addView(pill(t("tuner.open")) { openTuner() }.apply { tag = "open-tuner" }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(8) })
        }.let { HorizontalScrollView(this@MainActivity).apply { isHorizontalScrollBarEnabled = false; addView(it) } }, top = 10)
        addView(top)
        val items = LinearLayout(this@MainActivity).apply { orientation = LinearLayout.VERTICAL; setPadding(px(10), px(4), px(10), px(24)) }
        listHost = items
        addView(ScrollView(this@MainActivity).apply { addView(items) }, LinearLayout.LayoutParams(MATCH, 0, 1f))
        renderList()
    }

    private fun renderList() {
        val host = listHost ?: return
        host.removeAllViews()
        if (songs.isEmpty()) { host.add(muted(t("library.empty")).apply { tag = "library-empty"; gravity = Gravity.CENTER; setPadding(px(16), px(40), px(16), 0) }); return }
        val list = visibleSongs()
        host.add(LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL; setPadding(px(4), px(6), px(4), px(4))
            addView(label(t("library.count", "count" to list.size), 13f, col(R.color.n_muted)), LinearLayout.LayoutParams(0, WRAP, 1f))
            addView(chip(t("library.byTitle"), sort == "title") { sort = "title"; renderList() })
            addView(chip(t("library.byArtist"), sort == "artist") { sort = "artist"; renderList() }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(6) })
            addView(chip("★ " + t("library.byStar"), sort == "star") { sort = "star"; renderList() }.apply { tag = "sort-star" }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(6) })
        })
        if (list.isEmpty()) { host.add(muted(t("library.none")).apply { gravity = Gravity.CENTER; setPadding(px(16), px(40), px(16), 0) }); return }
        for (s in list) host.add(LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            tag = "song-item:" + s.id
            background = rounded(col(R.color.n_card), px(14), px(1), col(R.color.n_line))
            setPadding(px(14), px(10), px(6), px(10))
            isClickable = true
            setOnClickListener { openSong(s.id) }
            addView(LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                add(label(s.title, 15f, bold = true).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END })
                add(label(s.artist.ifEmpty { t("library.noArtist") }, 13f, col(R.color.n_muted)).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END }, top = 2)
            }, LinearLayout.LayoutParams(0, WRAP, 1f))
            addView(label(if (s.star) "★" else "☆", 22f, if (s.star) 0xFFE0A800.toInt() else col(R.color.n_muted)).apply {
                tag = "song-star"; contentDescription = t("library.star"); gravity = Gravity.CENTER
                minWidth = px(44); minHeight = px(44); isClickable = true
                setOnClickListener { patch(s) { it.copy(star = !it.star) }; renderList() }
            })
        }, top = 6)
    }

    private fun chip(text: String, on: Boolean, run: () -> Unit) = label(text, 13f, col(if (on) R.color.n_accent else R.color.n_muted)).apply {
        background = rounded(col(if (on) R.color.n_accent_soft else R.color.n_card), px(16), px(1), col(if (on) R.color.n_accent else R.color.n_line))
        setPadding(px(12), px(5), px(12), px(5)); isClickable = true; setOnClickListener { run() }
    }

    private fun muted(text: String) = label(text, 15f, col(R.color.n_muted))

    // ---------- import ----------

    private fun pickFiles() {
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE); type = "*/*"; putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        @Suppress("DEPRECATION") startActivityForResult(i, PICK)
    }

    @Deprecated("Activity without AndroidX")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION") super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != PICK || resultCode != RESULT_OK || data == null) return
        val uris = data.clipData?.let { c -> (0 until c.itemCount).map { c.getItemAt(it).uri } } ?: listOfNotNull(data.data)
        if (uris.isNotEmpty()) importUris(uris)
    }

    private fun nameOf(uri: Uri): String =
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
            ?: uri.lastPathSegment ?: "file"

    private fun importUris(uris: List<Uri>) {
        scope.launch {
            try {
                val (drafts, skipped) = withContext(Dispatchers.IO) {
                    val d = mutableListOf<SongDraft>(); val sk = mutableListOf<String>()
                    for (u in uris) Importers.readFile(nameOf(u), { contentResolver.openInputStream(u) ?: throw IllegalStateException("cannot open $u") }, d, sk)
                    d.filter { Chords.jsTrim(it.body).isNotEmpty() } to sk
                }
                if (drafts.isEmpty()) { toast(t("importer.nothing")); return@launch }
                val made = drafts.map { SongData.make(it) }
                withContext(Dispatchers.IO) { SongbookApp.saveMany(made); songs = SongbookApp.list() }
                toast(t("importer.done", "count" to made.size) + if (skipped.isNotEmpty()) " " + t("importer.skipped", "count" to skipped.size) else "")
                if (view == View_.LIBRARY) renderList()
            } catch (e: Exception) {
                android.util.Log.w("songbook", "import", e)
                toast(t("importer.failed", "message" to (e.message ?: e.toString())))
            }
        }
    }

    // ---------- what arrives shared from another app ----------

    private fun receive(intent: Intent) {
        if (intent.action != Intent.ACTION_SEND) return
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim() ?: ""
        val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT) ?: ""
        intent.action = null
        if (text.isEmpty()) return
        if (Regex("^https?://[^$WS]+$").matches(text)) { openUrl(text, subject); return }
        reviewDraft(Importers.parseText(text, subject))
    }

    /** A page shared from the browser: the phone downloads it and reads the song. */
    private fun openUrl(url: String, fallbackTitle: String = "", fallbackArtist: String = "") {
        opening = url
        toast(t("web.opening"))
        scope.launch {
            try {
                val (html, finalUrl) = withContext(Dispatchers.IO) { Sources.fetch(url) }
                val song = withContext(Dispatchers.Default) { Sources.parseAnyPage(html, finalUrl) }
                if (song == null) { android.util.Log.w("songbook", "no song in $finalUrl (${html.length} chars)"); toast(t("web.cantRead")); return@launch }
                reviewDraft(SongDraft(title = song.title.ifEmpty { fallbackTitle }, artist = song.artist.ifEmpty { fallbackArtist }, key = song.key, body = song.body, source = finalUrl))
            } catch (e: Sources.HttpError) {
                android.util.Log.w("songbook", "open $url", e)
                refused(url, fallbackTitle, fallbackArtist)
            } catch (e: Exception) { android.util.Log.w("songbook", "open $url", e); toast(errorText(e)) }
            finally { opening = null; if (view == View_.WEB) renderGroups() }
        }
    }

    /** The page of a site that refused the download (Cifra Club does), open inside the app. */
    private var pageUrl: String? = null
    private var page: android.webkit.WebView? = null
    /** What the search hit said, for when the page does not. */
    private var pageHint = "" to ""

    /** The site refused the download: its page opens here, and the user brings the song they are looking at. */
    private fun refused(url: String, title: String = "", artist: String = "") { pageUrl = url; pageHint = title to artist; show(View_.PAGE) }

    /**
     * A web page of another site, as a browser shows it. Only content that is web and lives on
     * another site goes in a WebView (§16). «Bring this song» reads the page the user is looking at,
     * like the PWA extension's button: nothing is downloaded behind their back.
     */
    @android.annotation.SuppressLint("SetJavaScriptEnabled")
    private fun pageView(): View {
        val url = pageUrl ?: return View(this)
        val name = Sources.forUrl(url)?.name ?: (try { java.net.URI(url).host } catch (e: Exception) { null } ?: url)
        val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; tag = "page" }
        col.addView(label(t("native.pageHint", "source" to name), 13f).apply {
            background = rounded(col(R.color.n_accent_soft), px(12)); setPadding(px(12), px(8), px(12), px(8))
        }, LinearLayout.LayoutParams(MATCH, WRAP).apply { setMargins(px(14), px(10), px(14), px(8)) })
        val web = android.webkit.WebView(this).apply {
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            webViewClient = android.webkit.WebViewClient()
            loadUrl(url)
        }
        page = web
        col.addView(web, LinearLayout.LayoutParams(MATCH, 0, 1f))
        col.addView(LinearLayout(this).apply {
            gravity = Gravity.END
            setPadding(px(14), px(10), px(14), px(14))
            addView(pill(t("native.bringPage"), filled = true) { bringPage(web, name) }.apply { tag = "bring-page" })
        }, LinearLayout.LayoutParams(MATCH, WRAP))
        return col
    }

    private fun bringPage(web: android.webkit.WebView, name: String) {
        web.evaluateJavascript("document.documentElement.outerHTML") { json ->
            val html = try { org.json.JSONArray("[$json]").getString(0) } catch (e: Exception) { "" }
            val at = web.url ?: pageUrl ?: ""
            scope.launch {
                val song = withContext(Dispatchers.Default) { if (html.isEmpty()) null else Sources.parseAnyPage(html, at) }
                if (song == null) { android.util.Log.w("songbook", "no song in page $at (${html.length} chars)"); toast(t("web.cantRead")); return@launch }
                pageUrl = null
                reviewDraft(SongDraft(title = song.title.ifEmpty { pageHint.first }, artist = song.artist.ifEmpty { pageHint.second }, key = song.key, body = song.body, source = at))
            }
        }
    }

    private fun errorText(e: Exception): String = when (e) {
        is Sources.HttpError -> t("errors.http")
        is java.io.IOException -> t("errors.network")
        else -> t("errors.other", "message" to (e.message ?: e.toString()))
    }

    // ---------- a song ----------

    private fun currentSong() = songs.firstOrNull { it.id == currentId }

    private fun openSong(id: String) {
        if (id != currentId) { changes = Changes(); openVariants = null; popChord = null }
        currentId = id; show(View_.SONG)
    }

    // —— Cambios sin guardar ——
    // Tono, velocidad y variantes se cambian aquí y se ven al momento, pero se guardan en la canción
    // solo con «Guardar» (junto a «Eliminar»), igual que la PWA. Volver a dejar algo como estaba lo
    // quita de los cambios. Instrumentos, tamaño de letra y diagramas son de este aparato ([look]) y
    // valen al momento para todas las canciones.
    private data class Changes(
        val transpose: Int? = null, val speed: Int? = null, val shapes: Map<String, String>? = null,
    ) { val empty get() = transpose == null && speed == null && shapes == null }

    /** A chord whose variants are open: in the strip of `id` (`at` null) or one occurrence in the lyrics. */
    private data class Slot(val id: String, val chord: String, val at: String?)

    private var changes = Changes()
    private var openVariants: Slot? = null
    /** The chord of the lyrics whose window is open, and where it is (`line.segment`). */
    private var popChord: Pair<String, String>? = null

    /** The song as it is shown: saved values with the unsaved changes on top. */
    private fun shown(s: Song) = s.copy(
        transpose = changes.transpose ?: s.transpose,
        speed = changes.speed ?: s.speed,
        shapes = changes.shapes ?: s.shapes,
    )

    /** The own grips are only for the instrument they were saved with. */
    private fun gripsFor(s: Song, id: String) = if (s.instrument == id) s.grips ?: emptyList() else emptyList()

    private fun change(s: Song, c: Changes) {
        changes = Changes(
            transpose = c.transpose?.takeIf { it != s.transpose },
            speed = c.speed?.takeIf { it != s.speed },
            shapes = c.shapes?.takeIf { it != (s.shapes ?: emptyMap<String, String>()) },
        )
    }

    private fun saveChanges(s: Song) {
        val c = changes
        if (c.empty) return
        patch(s) { it.copy(
            transpose = c.transpose ?: it.transpose, speed = c.speed ?: it.speed, shapes = c.shapes ?: it.shapes,
        ) }
        changes = Changes()
        rebuildSong()
    }

    private fun slotKey(id: String, chord: String, at: String?) = "$id|$chord" + (at?.let { "@$it" } ?: "")

    /** The variant shown: the occurrence's own, else the song's, else the first. */
    private fun variantOf(s: Song, id: String, chord: String, at: String?): Int {
        val shapes = shown(s).shapes ?: return 0
        val saved = at?.let { shapes[slotKey(id, chord, it)] } ?: shapes[slotKey(id, chord, null)] ?: return 0
        val i = ChordDiagramView.options(chord, id, gripsFor(s, id)).indexOfFirst { SongData.shapeKey(it.frets) == saved }
        return if (i < 0) 0 else i
    }

    private fun hasOwnShape(s: Song, chord: String, at: String) =
        look.instruments.any { shown(s).shapes?.containsKey(slotKey(it, chord, at)) == true }

    private fun toggleVariants(id: String, chord: String, at: String?) {
        val slot = Slot(id, chord, at)
        openVariants = if (openVariants == slot) null else slot
        rebuildSong()
    }

    private fun pickVariant(s: Song, v: Voicing) {
        val o = openVariants ?: return
        val base = shown(s).shapes ?: emptyMap()
        change(s, changes.copy(shapes = base + (slotKey(o.id, o.chord, o.at) to SongData.shapeKey(v.frets))))
        openVariants = null
        rebuildSong()
    }

    private fun patch(s: Song, f: (Song) -> Song) {
        val next = f(s).copy(ts = System.currentTimeMillis())
        songs = songs.map { if (it.id == s.id) next else it }
        scope.launch {
            try { withContext(Dispatchers.IO) { SongbookApp.save(next) } }
            catch (e: Exception) { toast(errorText(e)) }
        }
    }

    private fun setLook(l: Look) { look = l; SongbookApp.saveLook(this, l) }

    private fun songView(): View? {
        val s = currentSong() ?: return null
        val sv = shown(s)
        val parsed = SongText.parse(s.body)
        val semis = sv.transpose
        val tr = SongText.transposer(parsed.chords, semis)
        val chords = parsed.chords.map(tr)
        val key = SongText.displayKey(s.key, parsed.chords, semis)
        val insts = look.instruments
        val scale = look.fontScale.toFloat()

        val frame = FrameLayout(this)
        val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(px(14), px(10), px(14), px(110)); tag = "song-view" }

        col.add(LinearLayout(this).apply {
            gravity = Gravity.TOP
            addView(LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                add(label(s.title, 21f * scale, bold = true))
                if (s.artist.isNotEmpty()) add(label(s.artist, 14f * scale, col(R.color.n_muted)))
            }, LinearLayout.LayoutParams(0, WRAP, 1f))
            addView(small(t("song.edit")) { startEdit(Draft(s.id, s.title, s.artist, s.key ?: "", s.body, s.source)) }.apply { tag = "song-edit" })
            if (!changes.empty) addView(pill(t("song.save"), filled = true) { saveChanges(s) }.apply { tag = "song-save" },
                LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(6) })
            addView(small(t("song.remove"), danger = true) { confirmRemove(s) }.apply { tag = "song-remove" }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(6) })
        })

        // Controls: transpose, instruments, size, diagrams.
        col.add(FlowLayout(this).apply {
            background = rounded(col(R.color.n_card), px(16)); setPadding(px(10), px(8), px(10), px(8))
            addView(LinearLayout(this@MainActivity).apply {
                gravity = Gravity.CENTER_VERTICAL; setPadding(0, px(2), px(12), px(2))
                addView(round("−", t("song.down")) { transpose(s, -1) }.apply { tag = "transpose-down" })
                addView(LinearLayout(this@MainActivity).apply {
                    orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER; setPadding(px(10), 0, px(10), 0)
                    tag = "transpose-reset"; contentDescription = t("song.reset"); isClickable = true; setOnClickListener { transpose(s, 0) }
                    addView(label(t("song.key"), 11f, col(R.color.n_muted)))
                    addView(label(key.ifEmpty { "—" }, 16f, bold = true).apply { tag = "key" })
                    if (semis != 0) addView(label(if (semis > 0) "+$semis" else "$semis", 11f))
                })
                addView(round("+", t("song.up")) { transpose(s, 1) }.apply { tag = "transpose-up" })
            })
            addView(LinearLayout(this@MainActivity).apply {
                gravity = Gravity.CENTER_VERTICAL; setPadding(px(6), px(4), px(8), px(4))
                background = rounded(col(R.color.n_card), px(20), px(1), col(R.color.n_line))
                tag = "instrument"; contentDescription = t("song.instrument"); isClickable = true
                setOnClickListener { pickInstruments(s) }
                for (id in insts) addView(instPill(id, true), LinearLayout.LayoutParams(WRAP, WRAP).apply { marginEnd = px(4) })
                addView(label("▾", 14f, col(R.color.n_muted)))
            })
            addView(LinearLayout(this@MainActivity).apply {
                gravity = Gravity.CENTER_VERTICAL; setPadding(0, px(2), px(12), px(2))
                addView(round("A−", t("song.smaller")) { font(-0.1) })
                addView(round("A+", t("song.bigger")) { font(0.1) }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(6) })
            })
            addView(LinearLayout(this@MainActivity).apply {
                gravity = Gravity.CENTER_VERTICAL; setPadding(0, px(2), px(12), px(2))
                addView(chip(t("tuner.open"), false) { openTuner() }.apply { tag = "open-tuner" })
            })
            addView(LinearLayout(this@MainActivity).apply {
                gravity = Gravity.CENTER_VERTICAL; setPadding(0, px(2), 0, px(2))
                addView(chip((if (look.diagrams) "✓ " else "") + t("song.diagrams"), look.diagrams) { setLook(look.copy(diagrams = !look.diagrams)); rebuildSong() }.apply { tag = "toggle-diagrams" })
            })
        }, top = 10)

        if (look.diagrams && chords.isNotEmpty()) {
            for (id in insts) {
                if (insts.size > 1) col.add(label(t("instruments.$id"), 12f, col(R.color.n_muted)), top = 10)
                col.add(HorizontalScrollView(this).apply {
                    isHorizontalScrollBarEnabled = false; tag = "chord-strip-$id"
                    addView(LinearLayout(this@MainActivity).apply {
                        for (c in chords) addView(ChordDiagramView(this@MainActivity, c, id, gripsFor(s, id),
                            variant = variantOf(s, id, c, null), selected = openVariants == Slot(id, c, null),
                            onSelect = { toggleVariants(id, c, null) }), LinearLayout.LayoutParams(WRAP, WRAP).apply { marginEnd = px(6) })
                    })
                }, top = if (insts.size > 1) 2 else 10)
                val o = openVariants
                if (o != null && o.id == id && o.at == null) col.add(variantsRow(s, o), top = 6)
            }
        }

        val sheet = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; tag = "song-sheet" }
        parsed.lines.forEachIndexed { i, line -> sheet.add(lineView(s, i, line, tr, scale)) }
        s.source?.let { src ->
            sheet.add(label(t("song.source") + ": " + src, 12f, col(R.color.n_muted)).apply {
                isClickable = true; setOnClickListener { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(src))) }
            }, top = 28)
        }
        col.add(sheet, top = 8)

        val scroll = ScrollView(this).apply { addView(col) }
        songScroll = scroll
        frame.addView(scroll, full())
        frame.addView(scroller(s), FrameLayout.LayoutParams(WRAP, WRAP, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply { bottomMargin = px(16) })
        popChord?.let { (chord, at) -> addPopup(frame, s, chord, at) }
        return frame
    }

    /** An instrument as a pill (selected = accent). */
    private fun instPill(id: String, on: Boolean, prefix: String = "") = label(prefix + t("instruments.$id"), 13f, col(if (on) R.color.n_on_accent else R.color.n_text)).apply {
        maxLines = 1
        background = rounded(col(if (on) R.color.n_accent else R.color.n_card), px(14), if (on) 0 else px(1), col(R.color.n_line))
        setPadding(px(10), px(3), px(10), px(3))
    }

    /** The variants of an open chord, in one row that scrolls (no wrapping). */
    private fun variantsRow(s: Song, o: Slot): View = HorizontalScrollView(this).apply {
        isHorizontalScrollBarEnabled = false; tag = "chord-variants"
        background = rounded(col(R.color.n_card2), px(12), px(1), col(R.color.n_line))
        val current = variantOf(s, o.id, o.chord, o.at)
        addView(LinearLayout(this@MainActivity).apply {
            setPadding(px(6), px(6), px(6), px(6))
            ChordDiagramView.options(o.chord, o.id, gripsFor(s, o.id)).forEachIndexed { i, v ->
                addView(ChordDiagramView(this@MainActivity, o.chord, o.id, gripsFor(s, o.id), variant = i, selected = i == current,
                    onSelect = { pickVariant(s, v) }).apply { contentDescription = t("song.useVariant") },
                    LinearLayout.LayoutParams(WRAP, WRAP).apply { marginEnd = px(6) })
            }
        })
    }

    private fun lineView(s: Song, index: Int, line: Line, tr: (String) -> String, scale: Float): View {
        val size = 16f * scale
        return when (line) {
            is Line.Section -> label(line.label, 15f * scale, col(R.color.n_accent), bold = true).apply { setPadding(0, px(14 * scale), 0, px(4)) }
            is Line.Blank -> View(this).apply { minimumHeight = px(12 * scale) }
            is Line.Tab -> HorizontalScrollView(this).apply {
                background = rounded(col(R.color.n_card2), px(10))
                addView(label(line.text, 13.5f * scale).apply { typeface = Typeface.MONOSPACE; setPadding(px(12), px(8), px(12), px(8)) })
            }
            is Line.Lyric -> label(line.text, size).apply { setPadding(0, px(2), 0, px(2)) }
            is Line.Pair -> segmentsView(s, index, line.segments, false, tr, size)
            is Line.Chords -> segmentsView(s, index, line.segments, true, tr, size)
        }
    }

    /**
     * Each chord stays over its syllable. A long piece of lyric is cut into words, so that the line
     * wraps between words on a narrow phone instead of running off the screen.
     */
    private fun segmentsView(s: Song, index: Int, segs: List<Segment>, only: Boolean, tr: (String) -> String, size: Float): View = FlowLayout(this).apply {
        setPadding(0, px(3), 0, px(3))
        segs.forEachIndexed { j, seg ->
            val words = if (only) listOf("") else splitWords(seg.text.ifEmpty { " " })
            words.forEachIndexed { i, w ->
                addView(LinearLayout(this@MainActivity).apply {
                    orientation = LinearLayout.VERTICAL
                    val chord = if (i == 0) seg.chord else null
                    val shown = chord?.let { if (seg.ann) it else tr(it) }
                    addView(label(shown ?: "", size, col(if (seg.ann) R.color.n_muted else R.color.n_accent), bold = !seg.ann).apply {
                        setPadding(0, 0, if (shown != null) px(size * 0.35f) else 0, 0)
                        if (shown != null && !seg.ann) {
                            val at = "$index.$j"
                            isClickable = true; tag = "chord:$shown"; setOnClickListener { showChord(shown, at) }
                            if (hasOwnShape(s, shown, at)) paintFlags = paintFlags or android.graphics.Paint.UNDERLINE_TEXT_FLAG
                        }
                        if (only) setPadding(0, 0, px(size * 0.4f), 0)
                    })
                    if (!only) addView(label(w, size).apply { setLineSpacing(0f, 1f) })
                })
            }
        }
    }

    private fun splitWords(text: String): List<String> {
        val out = Regex("[$WS]*[^$WS]+[$WS]*").findAll(text).map { it.value }.toMutableList()
        if (out.isEmpty()) return listOf(text)
        // What comes before the first word (indent) goes with it.
        val lead = text.length - text.trimStart().length
        if (lead > 0 && !out[0].startsWith(" ")) out[0] = text.substring(0, lead) + out[0]
        return out
    }

    private fun showChord(name: String, at: String) {
        popChord = if (popChord?.second == at) null else name to at
        if (openVariants?.at != null) openVariants = null
        rebuildSong()
    }

    /** The window of a chord of the lyrics: its diagram on each instrument, and their variants (for THIS occurrence). */
    private fun addPopup(frame: FrameLayout, s: Song, chord: String, at: String) {
        val insts = look.instruments
        val back = FrameLayout(this).apply {
            setBackgroundColor(0x40000000); isClickable = true; tag = "chord-popup"
            setOnClickListener { closePopup() }
            addView(LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL; isClickable = true
                background = rounded(col(R.color.n_card), px(16)); setPadding(px(12), px(12), px(12), px(12))
                add(HorizontalScrollView(this@MainActivity).apply {
                    isHorizontalScrollBarEnabled = false
                    addView(LinearLayout(this@MainActivity).apply {
                        for (id in insts) addView(LinearLayout(this@MainActivity).apply {
                            orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL; setPadding(px(6), 0, px(6), 0)
                            addView(ChordDiagramView(this@MainActivity, chord, id, gripsFor(s, id), scale = 1.8f,
                                variant = variantOf(s, id, chord, at), selected = openVariants == Slot(id, chord, at),
                                onSelect = { toggleVariants(id, chord, at) }))
                            if (insts.size > 1) addView(label(t("instruments.$id"), 12f, col(R.color.n_muted)))
                        })
                    })
                }, width = WRAP)
                val o = openVariants
                if (o != null && o.at == at) add(variantsRow(s, o), top = 8)
            }, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.CENTER).apply { leftMargin = px(8); rightMargin = px(8) })
        }
        frame.addView(back, full())
        popup = back
        syncBack()
    }

    private fun closePopup() {
        popChord = null
        if (openVariants?.at != null) openVariants = null
        popup?.let { (it.parent as? ViewGroup)?.removeView(it) }
        popup = null
        syncBack()
    }

    private fun transpose(s: Song, d: Int) {
        var n = shown(s).transpose + d
        if (n > 6) n -= 12
        if (n < -5) n += 12
        if (d == 0) n = 0
        change(s, changes.copy(transpose = n))
        rebuildSong()
    }

    /** Repaint the song keeping where the reader was. */
    private fun rebuildSong() {
        val y = songScroll?.scrollY ?: 0
        val playing = scrolling
        show(View_.SONG)
        songScroll?.post { songScroll?.scrollTo(0, y) }
        if (playing) startScroll()
    }

    /** The instruments shown, in every song: a sheet of pills to put and take away; the last one stays (disabled). */
    private fun pickInstruments(s: Song) {
        val (dialog, body) = sheet(t("song.instrument"))
        fun render() {
            body.removeAllViews()
            val insts = look.instruments
            for (id in Voicings.IDS) {
                val on = id in insts
                val last = on && insts.size == 1
                body.add(instPill(id, on, if (on) "✓ " else "+ ").apply {
                    tag = "instrument-$id"; isEnabled = !last; alpha = if (last) 0.6f else 1f
                    isClickable = !last
                    setOnClickListener {
                        val next = Voicings.IDS.filter { x -> if (x == id) !on else x in insts }
                        setLook(look.copy(instruments = next))
                        render(); rebuildSong()
                    }
                }, top = 8, width = WRAP)
            }
        }
        render()
        dialog.show()
    }

    private fun font(d: Double) {
        val v = Math.round((look.fontScale + d).coerceIn(0.7, 2.0) * 10) / 10.0
        setLook(look.copy(fontScale = v))
        rebuildSong()
    }

    private fun confirmRemove(s: Song) {
        val (dialog, body) = sheet(t("song.removeTitle", "title" to s.title))
        body.add(label(t("song.removeBody"), 15f, col(R.color.n_muted)))
        body.add(LinearLayout(this).apply {
            gravity = Gravity.END
            addView(pill(t("song.cancel")) { dialog.dismiss() })
            addView(pill(t("song.removeConfirm"), filled = true) {
                dialog.dismiss()
                scope.launch {
                    try {
                        withContext(Dispatchers.IO) { SongbookApp.remove(s.id) }
                        songs = songs.filter { it.id != s.id }; currentId = null
                        show(View_.LIBRARY); toast(t("song.removed"))
                    } catch (e: Exception) { toast(errorText(e)) }
                }
            }.apply { tag = "remove-confirm"; background = rounded(col(R.color.n_danger), px(24)) },
                LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(10) })
        }, top = 20)
        dialog.show()
    }

    // ---------- auto scroll ----------

    private var scrolling = false
    private var lastFrame = 0L
    private var carry = 0f

    private val frameCb = object : Choreographer.FrameCallback {
        override fun doFrame(now: Long) {
            if (!scrolling) return
            val sv = songScroll ?: run { stopScroll(); return }
            val speed = currentSong()?.let { shown(it).speed } ?: 3
            val dt = if (lastFrame == 0L) 0f else (now - lastFrame) / 1e9f
            lastFrame = now
            carry += (6 + speed * 7) * resources.displayMetrics.density * dt
            val whole = carry.toInt()
            if (whole >= 1) {
                carry -= whole
                val before = sv.scrollY
                sv.scrollBy(0, whole)
                if (sv.scrollY == before && !sv.canScrollVertically(1)) { stopScroll(); return }
            }
            Choreographer.getInstance().postFrameCallback(this)
        }
    }

    private fun startScroll() {
        scrolling = true; lastFrame = 0L; carry = 0f
        // The screen does not turn off while you play.
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        Choreographer.getInstance().postFrameCallback(frameCb)
        renderScroller()
    }

    private fun stopScroll() {
        if (!scrolling) return
        scrolling = false
        Choreographer.getInstance().removeFrameCallback(frameCb)
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        renderScroller()
    }

    private fun scroller(s: Song): View = LinearLayout(this).apply {
        gravity = Gravity.CENTER_VERTICAL
        background = rounded(col(R.color.n_card), px(32), px(1), col(R.color.n_line))
        elevation = px(4).toFloat()
        setPadding(px(8), px(6), px(8), px(6))
        scrollerBar = this
        renderScroller()
    }

    private fun renderScroller() {
        val bar = scrollerBar ?: return
        val s = currentSong() ?: return
        bar.removeAllViews()
        bar.addView(round("−", t("song.slower")) { changeSpeed(-1) }.apply { tag = "speed-down" })
        bar.addView(label(if (scrolling) "❚❚" else "▶", 18f, col(R.color.n_on_accent), bold = true).apply {
            tag = "autoscroll"; contentDescription = if (scrolling) t("song.pause") else t("song.play")
            gravity = Gravity.CENTER
            background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(col(R.color.n_accent)) }
            isClickable = true; setOnClickListener { if (scrolling) stopScroll() else startScroll() }
        }, LinearLayout.LayoutParams(px(50), px(50)).apply { marginStart = px(8) })
        bar.addView(label(t("song.speed", "n" to shown(s).speed), 13f, col(R.color.n_muted)).apply { tag = "speed"; gravity = Gravity.CENTER; minWidth = px(88) })
        bar.addView(round("+", t("song.faster")) { changeSpeed(1) }.apply { tag = "speed-up" })
    }

    private fun changeSpeed(d: Int) {
        val s = currentSong() ?: return
        change(s, changes.copy(speed = (shown(s).speed + d).coerceIn(1, 10)))
        rebuildSong()
    }

    // ---------- editor ----------

    private fun startEdit(d: Draft) { draft = d; show(View_.EDIT) }

    private fun reviewDraft(d: SongDraft) {
        startEdit(Draft(null, d.title, d.artist, d.key ?: "", d.body, d.source, extra = d))
    }

    private fun editorView(): View {
        val d = draft ?: return View(this)
        val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(px(14), px(12), px(14), px(24)); tag = "editor" }
        if (d.id == null && d.source != null) {
            val name = Sources.forUrl(d.source)?.name ?: (try { java.net.URI(d.source).host } catch (e: Exception) { null } ?: "")
            if (name.isNotEmpty()) col.add(label(t("editor.fromSource", "source" to name), 13f).apply {
                background = rounded(col(R.color.n_accent_soft), px(12)); setPadding(px(12), px(8), px(12), px(8))
            })
        }
        col.add(caption(t("editor.title")), top = 10)
        col.add(field(t("editor.title")).apply { tag = "editor-title"; setText(d.title); onText { d.title = it } })
        col.add(caption(t("editor.artist")), top = 10)
        col.add(field(t("editor.artist")).apply { tag = "editor-artist"; setText(d.artist); onText { d.artist = it } })
        col.add(caption(t("editor.key")), top = 10)
        col.add(field(t("editor.key")).apply { tag = "editor-key"; setText(d.key); filters = arrayOf(android.text.InputFilter.LengthFilter(8)); onText { d.key = it } })
        col.add(caption(t("editor.body")), top = 10)
        col.add(EditText(this).apply {
            tag = "editor-body"; hint = t("editor.placeholder"); setText(d.body)
            typeface = Typeface.MONOSPACE; setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            setTextColor(col(R.color.n_text)); setHintTextColor(col(R.color.n_muted))
            gravity = Gravity.TOP or Gravity.START
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            isSingleLine = false; setHorizontallyScrolling(true); minLines = 14
            background = rounded(col(R.color.n_card), px(16), px(1), col(R.color.n_line2))
            setPadding(px(12), px(10), px(12), px(10))
            onText { d.body = it }
        })
        col.add(LinearLayout(this).apply {
            gravity = Gravity.END
            addView(pill(t("editor.cancel")) { goBack() })
            addView(pill(t("editor.save"), filled = true) { saveDraft() }.apply { tag = "editor-save" }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(10) })
        }, top = 14)
        return ScrollView(this).apply { addView(col) }
    }

    private fun caption(text: String) = label(text, 13f, col(R.color.n_muted)).apply { setPadding(px(4), 0, 0, px(4)) }

    private fun saveDraft() {
        val d = draft ?: return
        if (d.title.isBlank()) { toast(t("editor.needTitle")); return }
        if (d.body.isBlank()) { toast(t("editor.needBody")); return }
        val prev = d.id?.let { id -> songs.firstOrNull { it.id == id } }
        val x = d.extra
        val song = SongData.make(SongDraft(
            title = d.title.trim(), artist = d.artist.trim(), body = d.body, key = d.key.trim().ifEmpty { null },
            transpose = x?.transpose, speed = x?.speed, instrument = x?.instrument, grips = x?.grips, source = d.source,
        ), prev).let { if (prev != null && d.key.isBlank()) it.copy(key = null) else it }
        scope.launch {
            try {
                withContext(Dispatchers.IO) { SongbookApp.save(song) }
                songs = songs.filter { it.id != song.id } + song
                draft = null
                toast(t("editor.saved"))
                openSong(song.id)
            } catch (e: Exception) { toast(errorText(e)) }
        }
    }

    // ---------- web search ----------

    private fun webView(): View {
        val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(px(14), px(12), px(14), px(24)); tag = "web" }
        val q = field(t("web.placeholder")).apply {
            tag = "web-query"; setText(webQuery)
            imeOptions = android.view.inputmethod.EditorInfo.IME_ACTION_SEARCH
            onText { webQuery = it }
            setOnEditorActionListener { _, _, _ -> search(); true }
        }
        col.add(LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(q, LinearLayout.LayoutParams(0, WRAP, 1f))
            addView(pill(t("web.search"), filled = true) { search() }.apply { tag = "web-go" }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(8) })
        })
        col.add(label(t("native.searchHint"), 13f, col(R.color.n_muted)), top = 8)
        val host = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        groupsHost = host
        col.add(host, top = 6)
        renderGroups()
        return ScrollView(this).apply { addView(col) }
    }

    private fun search() {
        val q = webQuery.trim()
        if (q.isEmpty()) return
        currentFocus?.let { getSystemService(android.view.inputmethod.InputMethodManager::class.java).hideSoftInputFromWindow(it.windowToken, 0) }
        val gs = Sources.ALL.map { Group(it) }
        groups = gs
        renderGroups()
        for (g in gs) scope.launch {
            try {
                val hits = withContext(Dispatchers.IO) { val (text, _) = Sources.fetch(g.source.searchUrl(q)); g.source.parseSearch(text).take(15) }
                g.hits = hits
            } catch (e: Exception) {
                android.util.Log.w("songbook", "search ${g.source.id}", e)
                g.error = t("web.failed", "code" to ((e as? Sources.HttpError)?.status?.toString() ?: if (e is java.io.IOException) "network" else "?"))
            } finally {
                g.busy = false
                if (groups === gs && view == View_.WEB) renderGroups()
            }
        }
    }

    private fun renderGroups() {
        val host = groupsHost ?: return
        host.removeAllViews()
        for (g in groups) {
            host.add(label(g.source.name, 15f, col(R.color.n_accent), bold = true).apply { tag = "group:" + g.source.id }, top = 16)
            when {
                g.busy -> host.add(label(t("web.searching"), 13f, col(R.color.n_muted)), top = 4)
                g.error != null -> host.add(label(g.error!!, 13f, col(R.color.n_muted)), top = 4)
                g.hits.isEmpty() -> host.add(label(t("web.none"), 13f, col(R.color.n_muted)), top = 4)
            }
            for (h in g.hits) host.add(LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL; tag = "web-hit"
                background = rounded(col(R.color.n_card), px(12), px(1), col(R.color.n_line))
                setPadding(px(12), px(8), px(12), px(8))
                isClickable = opening == null
                alpha = if (opening == null || opening == h.url) 1f else 0.5f
                setOnClickListener { if (opening == null) { openUrl(h.url, h.title, h.artist); renderGroups() } }
                add(label(h.title, 15f, bold = true))
                add(label(listOf(h.artist, h.detail).filter { it.isNotEmpty() }.joinToString(" · "), 13f, col(R.color.n_muted)))
                if (opening == h.url) add(label(t("web.opening"), 12f))
            }, top = 6)
        }
    }

    // ---------- small pieces ----------

    private fun small(text: String, danger: Boolean = false, run: () -> Unit) = label(text, 14f, col(if (danger) R.color.n_danger else R.color.n_text), bold = true).apply {
        background = rounded(col(R.color.n_card), px(20), px(1), col(R.color.n_line2))
        setPadding(px(14), px(7), px(14), px(7)); isClickable = true; setOnClickListener { run() }
    }

    private fun round(text: String, desc: String, run: () -> Unit) = label(text, 16f, col(R.color.n_accent), bold = true).apply {
        contentDescription = desc; gravity = Gravity.CENTER
        background = rounded(col(R.color.n_card), px(20), px(1), col(R.color.n_line))
        minWidth = px(40); minHeight = px(40); setPadding(px(8), 0, px(8), 0)
        isClickable = true; setOnClickListener { run() }
    }

    private fun EditText.onText(f: (String) -> Unit) = addTextChangedListener(object : TextWatcher {
        override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
        override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
        override fun afterTextChanged(s: Editable?) { f(s?.toString() ?: "") }
    })

    private fun px(v: Float) = (v * resources.displayMetrics.density).toInt()

    companion object {
        private const val PICK = 41
        private const val MATCH = ViewGroup.LayoutParams.MATCH_PARENT
        private const val WRAP = ViewGroup.LayoutParams.WRAP_CONTENT
    }
}
