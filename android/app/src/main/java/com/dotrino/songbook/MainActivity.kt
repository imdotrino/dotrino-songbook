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
import android.widget.ListView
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
    /** "title" or "artist" (with no list chosen). */
    private var sort = "title"
    private var webQuery = ""
    private var groups: List<Group> = emptyList()
    private var opening: String? = null
    private var pendingIntent: Intent? = null
    private var lists: List<SongList> = emptyList()
    /** The list that filters the library (null = all); of this run, like a tab (the PWA: sessionStorage). */
    private var listFilter: String? = null
    /** The order of the starred songs (the filter «★»), kept like a list's: the record [STARRED] of `songbook.lists`. */
    private var starList: SongList? = null
    private val starOrder get() = starList?.order ?: emptyList()
    /** The song being dragged by its handle (in a list or «★»). */
    private var draggingId: String? = null
    /** The songs ticked in the library, to do something with all of them at once (only in memory). */
    private val selected = LinkedHashSet<String>()
    private var selectAllChip: TextView? = null
    private var bulkBar: View? = null
    private var bulkCount: TextView? = null

    private var content: FrameLayout? = null
    private var libHead: LinearLayout? = null
    private var countLabel: TextView? = null
    private var libEmpty: TextView? = null
    private var songListView: ListView? = null
    private var songAdapter: SongAdapter? = null
    private var orderHint: TextView? = null
    private var groupsHost: LinearLayout? = null
    private var songScroll: ScrollView? = null
    private var scrollerBar: LinearLayout? = null
    private var popup: View? = null
    // The parts of the open song that change without rebuilding it (transpose, variants, speed, instruments).
    private var songFrame: FrameLayout? = null
    private var songParsed: Parsed? = null
    private var keyLabel: TextView? = null
    private var semisLabel: TextView? = null
    private var savePill: View? = null
    private var instBox: LinearLayout? = null
    private var stripsHost: LinearLayout? = null
    private class ChordLabel(val view: TextView, val chord: String, val at: String)
    private val chordLabels = mutableListOf<ChordLabel>()
    /** What goes away with the tablature hidden. */
    private var tabViews: List<View> = emptyList()
    /** What the song view was built from: if a sync brings the same text, only the parts are updated. */
    private var builtFrom: List<Any?>? = null
    private var byIdFor: List<Song>? = null
    private var byIdMap: Map<String, Song> = emptyMap()
    /** A song by id, from the current list (the adapter's rows can be older after a star or a list). */
    private fun songById(id: String): Song? {
        if (byIdFor !== songs) { byIdMap = songs.associateBy { it.id }; byIdFor = songs }
        return byIdMap[id]
    }

    override fun attachBaseContext(base: Context) = super.attachBaseContext(DotrinoLocale.wrap(base))

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        I18n.load(this)
        pendingIntent = intent
        setContentView(shell())
        boot()
    }

    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); setIntent(intent); if (booted) receive(intent) else pendingIntent = intent }
    override fun onResume() { super.onResume(); if (booted) { SongbookApp.syncSoon(0); syncAuto() } }
    override fun onPause() { stopScroll(); tuner?.pause(); stopAuto(); super.onPause() }
    override fun onDestroy() { SongbookApp.onChange = null; stopScroll(); tuner?.close(); shareSheet?.close(); stopAuto(); scope.cancel(); super.onDestroy() }

    // ---------- share nearby ----------

    private var shareSheet: ShareSheet? = null
    /** The library's «Share nearby» button: its words follow the list filter. */
    private var sharePill: TextView? = null

    private fun shareLabel() = t(if (listFilter != null) "share.shareList" else "share.shareAll")

    /** «Receive» (null) or «Share nearby» of one song ([songId]) or of what the library shows (the list, «★», or all). */
    private fun openShare(send: Boolean, songId: String? = null, songIds: Collection<String>? = null) {
        val p = SongbookApp.profile ?: return
        shareSheet?.close()
        val what: ShareSheet.Send? = if (!send) null else {
            val one = songId?.let { id -> songs.firstOrNull { it.id == id } }
            val list = lists.firstOrNull { it.id == listFilter }
            val (rows, ls, line) = when {
                songIds != null -> songs.filter { it.id in songIds }.let { Triple(it, emptyList<SongList>(), t("share.whatSelection", "count" to it.size)) }
                one != null -> Triple(listOf(one), emptyList(), t("share.whatSong", "title" to one.title))
                listFilter == STARRED -> starredSongs().let { Triple(it, emptyList<SongList>(), t("share.whatStarred", "count" to it.size)) }
                list != null -> songsOf(list).let { r -> Triple(r, listOf(list.copy(order = r.map { it.id })), t("share.whatList", "name" to list.name, "count" to r.size)) }
                else -> Triple(songs, lists, t("share.whatAll", "count" to songs.size))
            }
            ShareSheet.Send(line) { Share.build(p.name ?: "", rows, ls) }
        }
        shareSheet = ShareSheet(this, p, what, ::acceptShare) { shareSheet = null }.also { it.show() }
    }

    /** Merges what was accepted (lib/share.js): it only adds, never deletes or changes what is yours. */
    private suspend fun acceptShare(p: Share.Payload): String {
        val (localSongs, localLists) = withContext(Dispatchers.Main) { songs to lists }
        val now = System.currentTimeMillis()
        val r = Share.merge(
            localSongs.map { Share.LocalSong(it.id, it.title, it.artist, it.body, it.lists) },
            localLists.map { Share.LocalList(it.id, it.name, it.order, it.created, it.ts) },
            p, { java.util.UUID.randomUUID().toString() }, now)
        val added = r.addSongs.map(SongData::fromEntry)
        if (added.isNotEmpty()) SongbookApp.saveMany(added)
        for (l in r.addLists + r.updateLists) {
            val prev = localLists.firstOrNull { it.id == l.id }
            SongbookApp.saveList(SongList(l.id, l.name, l.order, l.created ?: prev?.created ?: now, now, prev?.raw))
        }
        for ((id, ls) in r.patchSongs) localSongs.firstOrNull { it.id == id }?.let { SongbookApp.save(it.copy(lists = ls, ts = now)) }
        withContext(Dispatchers.Main) { refresh() }
        return t("share.merged", "added" to added.size, "skipped" to r.skipped)
    }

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
        val granted = grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED
        if (requestCode == TunerSheet.PERMISSION_REQUEST) tuner?.onPermission(granted)
        if (requestCode == AutoStart.PERMISSION_REQUEST) auto?.onPermission(granted)
        if (requestCode == ShareSheet.REQ_BLUETOOTH || requestCode == ShareSheet.REQ_CAMERA) shareSheet?.onPermission(requestCode, granted)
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
                withContext(Dispatchers.IO) { songs = SongbookApp.list(); setLists(SongbookApp.lists()) }
                look = SongbookApp.look(this@MainActivity); applyAwake()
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
        setLists(SongbookApp.lists())
        if (listFilter != null && listFilter != STARRED && lists.none { it.id == listFilter }) listFilter = null
        when (view) {
            View_.LIBRARY -> renderList()
            View_.SONG -> {
                val s = currentSong()
                when {
                    s == null -> show(View_.LIBRARY)
                    builtKey(s) == builtFrom -> updateSong()
                    else -> rebuildSong()
                }
            }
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
        libHead = null; headFor = null; sharePill = null; songListView = null; songAdapter = null; orderHint = null; libEmpty = null; countLabel = null; groupsHost = null; songScroll = null; scrollerBar = null; songFrame = null; keyLabel = null; semisLabel = null; savePill = null; instBox = null; stripsHost = null; chordLabels.clear(); builtFrom = null
        when (v) {
            View_.LIBRARY -> c.addView(libraryView(), full())
            View_.SONG -> songView()?.let { c.addView(it, full()) } ?: run { view = View_.LIBRARY; c.addView(libraryView(), full()) }
            View_.EDIT -> c.addView(editorView(), full())
            View_.WEB -> c.addView(webView(), full())
            View_.PAGE -> c.addView(pageView(), full())
        }
        syncBack()
        syncAuto()
    }

    // ---------- library ----------

    private fun fold(s: String) = java.text.Normalizer.normalize(s, java.text.Normalizer.Form.NFD).replace(Regex("\\p{M}"), "").lowercase()

    private val coll get() = java.text.Collator.getInstance(java.util.Locale.forLanguageTag(if (I18n.lang == "es") "es" else "en"))

    /**
     * The songs as the library shows them (the PWA's visibleSongs): the chosen list (in its order),
     * the text searched and the chosen sort. Also «previous / next» inside a song.
     */
    private fun visibleSongs(): List<Song> {
        val q = fold(filter.trim())
        fun matching(rows: List<Song>) = if (q.isEmpty()) rows else rows.filter { folded(it).let { f -> f.match.contains(q) || f.body.contains(q) } }
        if (listFilter == STARRED) return matching(starredSongs())
        lists.firstOrNull { it.id == listFilter }?.let { return matching(songsOf(it)) }
        val rows = matching(songs)
        val c = coll
        val keyed = rows.map { s -> s to c.getCollationKey(if (sort == "artist") folded(s).byArtist else folded(s).title) }
        return keyed.sortedWith { a, b -> a.second.compareTo(b.second) }.map { it.first }
    }

    /** The folded texts of a song (without accents, lower case), computed once per version of the song. */
    private class Folded(val ts: Long, val match: String, val body: String, val title: String, val byArtist: String)
    private val foldCache = HashMap<String, Folded>()
    private fun folded(s: Song): Folded = foldCache[s.id]?.takeIf { it.ts == s.ts }
        ?: Folded(s.ts, fold("${s.title} ${s.artist}"), fold(s.body), fold(s.title), fold("${s.artist.ifEmpty { "~" }} ${s.title}")).also { foldCache[s.id] = it }

    /** The songs of a list in its order; those not in the order go last, by title. */
    private fun songsOf(l: SongList): List<Song> = inOrder(songs.filter { l.id in (it.lists ?: emptyList()) }, l.order)

    /** The starred songs, in the order of «★». */
    private fun starredSongs(): List<Song> = inOrder(songs.filter { it.star }, starOrder)

    /** In the order kept; those not in it go last, by title. */
    private fun inOrder(rows: List<Song>, order: List<String>): List<Song> {
        val c = coll
        val pos = order.withIndex().associate { it.value to it.index }
        return rows.map { it to c.getCollationKey(folded(it).title) }
            .sortedWith { a, b -> (pos[a.first.id] ?: Int.MAX_VALUE).compareTo(pos[b.first.id] ?: Int.MAX_VALUE).takeIf { it != 0 } ?: a.second.compareTo(b.second) }.map { it.first }
    }

    /** The lists as read: «★» keeps its order apart and does not show among the lists. */
    private fun setLists(all: List<SongList>) {
        starList = all.firstOrNull { it.id == STARRED }
        lists = sortLists(all.filter { it.id != STARRED })
    }

    /** In a list or «★», with no text searched, the rows carry a handle and are dragged. */
    private fun canOrder(rows: Int) = listFilter != null && filter.isBlank() && rows > 1

    private fun sortLists(l: List<SongList>): List<SongList> { val c = coll; return l.sortedWith { a, b -> c.compare(a.name, b.name) } }

    private fun libraryView(): View = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        tag = "library"
        val top = LinearLayout(this@MainActivity).apply { orientation = LinearLayout.VERTICAL; setPadding(px(14), px(12), px(14), px(4)) }
        top.add(searchField(t("library.filter"), filter, "library-filter", { filter = it; refreshRows() }) {})
        top.add(LinearLayout(this@MainActivity).apply {
            addView(pill(t("library.new"), filled = true) { startEdit(Draft(null, "", "", "", "", null)) }.apply { tag = "song-new" })
            addView(pill(t("library.import")) { pickFiles() }.apply { tag = "song-import" }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(8) })
            addView(pill(t("library.web")) { webQuery = filter.trim(); groups = emptyList(); show(View_.WEB); if (webQuery.isNotEmpty()) search() }.apply { tag = "web-search" },
                LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(8) })
            addView(pill(t("tuner.open")) { openTuner() }.apply { tag = "open-tuner" }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(8) })
            addView(pill(t("share.receive")) { openShare(false) }.apply { tag = "share-receive" }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(8) })
            addView(pill(shareLabel()) { if (songs.isNotEmpty()) openShare(true) }.apply { tag = "share-nearby"; sharePill = this }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(8) })
        }.let { HorizontalScrollView(this@MainActivity).apply { isHorizontalScrollBarEnabled = false; addView(it) } }, top = 10)
        val head = LinearLayout(this@MainActivity).apply { orientation = LinearLayout.VERTICAL; setPadding(px(10), 0, px(10), 0) }
        libHead = head
        top.add(head)
        addView(top)
        val body = FrameLayout(this@MainActivity)
        val adapter = SongAdapter()
        songAdapter = adapter
        body.addView(object : ListView(this@MainActivity) {
            // While a row is dragged by its handle, the rest of the gesture is the ListView's.
            override fun onInterceptTouchEvent(ev: android.view.MotionEvent) = draggingId != null || super.onInterceptTouchEvent(ev)
            @android.annotation.SuppressLint("ClickableViewAccessibility")
            override fun onTouchEvent(ev: android.view.MotionEvent): Boolean {
                if (draggingId == null) return super.onTouchEvent(ev)
                dragTouch(this, ev); return true
            }
        }.apply {
            tag = "song-list"; this.adapter = adapter
            divider = null; dividerHeight = 0; selector = android.graphics.drawable.ColorDrawable(0)
            clipToPadding = false; setPadding(px(10), px(2), px(10), px(24))
            isVerticalScrollBarEnabled = true
            songListView = this
        }, full())
        body.addView(muted("").apply { tag = "library-empty"; gravity = Gravity.CENTER_HORIZONTAL; setPadding(px(16), px(40), px(16), 0); visibility = View.GONE; libEmpty = this },
            FrameLayout.LayoutParams(MATCH, WRAP))
        body.addView(bulkBarView(), FrameLayout.LayoutParams(MATCH, WRAP, Gravity.BOTTOM))
        addView(body, LinearLayout.LayoutParams(MATCH, 0, 1f))
        renderList()
    }

    /** The whole library: its head (count, sort, lists) and the rows. */
    private fun renderList() { renderLibHead(); refreshRows() }

    // The head of the library is built once (and again only when the lists themselves change); a
    // chip that is pressed only changes its marked state and the data of the ListView.
    private val sortChips = mutableMapOf<String, TextView>()
    private val listChips = mutableMapOf<String?, TextView>()
    private var sortRow: View? = null
    private var deleteChip: TextView? = null
    private var headFor: List<Any?>? = null

    /** The head: the count, the sort or «Reorder», and the chips of the lists. Rebuilt only if the lists change. */
    private fun renderLibHead() {
        val host = libHead ?: return
        val key = listOf(songs.isEmpty(), lists.map { it.id to it.name })
        if (key == headFor && host.childCount > 0) { paintLibHead(); return }
        headFor = key
        host.removeAllViews()
        sortChips.clear(); listChips.clear(); countLabel = null; sortRow = null; deleteChip = null; orderHint = null; selectAllChip = null
        if (songs.isEmpty()) return
        host.add(LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL; setPadding(px(4), px(6), px(4), px(4))
            addView(chip("", false) { selectAll() }.apply { tag = "select-all"; selectAllChip = this }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginEnd = px(8) })
            addView(label("", 13f, col(R.color.n_muted)).apply { countLabel = this }, LinearLayout.LayoutParams(0, WRAP, 1f))
            addView(LinearLayout(this@MainActivity).apply {
                sortRow = this
                for ((i, k) in listOf("title", "artist").withIndex()) {
                    val text = if (k == "title") t("library.byTitle") else t("library.byArtist")
                    addView(chip(text, false) { sort = k; paintLibHead(); refreshRows() }.apply { tag = "sort-$k"; sortChips[k] = this },
                        LinearLayout.LayoutParams(WRAP, WRAP).apply { if (i > 0) marginStart = px(6) })
                }
            })
        })
        host.add(FlowLayout(this).apply {
            tag = "list-filter"; contentDescription = t("lists.filter"); setPadding(px(2), px(2), px(2), px(4))
            fun put(v: View) = addView(v, ViewGroup.MarginLayoutParams(WRAP, WRAP).apply { marginEnd = px(6); bottomMargin = px(6) })
            fun pick(id: String?) { listFilter = id; sharePill?.text = shareLabel(); paintLibHead(); refreshRows() }
            put(chip(t("lists.all"), false) { pick(null) }.also { listChips[null] = it })
            put(chip("★ " + t("library.byStar"), false) { pick(STARRED) }.apply { tag = "list-filter-starred"; listChips[STARRED] = this })
            for (l in lists) put(chip(l.name, false) { pick(l.id) }.apply { tag = "list-filter:" + l.name; listChips[l.id] = this })
            put(chip(t("lists.delete"), false) { lists.firstOrNull { it.id == listFilter }?.let { confirmDeleteList(it) } }.apply { tag = "list-delete"; deleteChip = this })
        })
        host.add(label(t("lists.orderHint"), 13f, col(R.color.n_muted)).apply { tag = "list-order-hint"; setPadding(px(4), 0, px(4), px(4)); visibility = View.GONE; orderHint = this })
        paintLibHead()
    }

    /** The marked state of the chips, and which of them are shown. */
    private fun paintLibHead() {
        val current = lists.firstOrNull { it.id == listFilter }
        sortRow?.visibility = if (listFilter == null) View.VISIBLE else View.GONE
        for ((k, v) in sortChips) markChip(v, sort == k)
        for ((k, v) in listChips) markChip(v, listFilter == k)
        deleteChip?.visibility = if (current != null) View.VISIBLE else View.GONE
    }

    private fun markChip(v: TextView, on: Boolean) {
        if (v.isSelected == on) return
        v.isSelected = on
        v.setTextColor(col(if (on) R.color.n_accent else R.color.n_muted))
        v.background = rounded(col(if (on) R.color.n_accent_soft else R.color.n_card), px(16), px(1), col(if (on) R.color.n_accent else R.color.n_line))
    }

    /** The rows: only the data of the adapter changes; the ListView reuses the rows it has. */
    private fun refreshRows() {
        val lv = songListView ?: return
        val empty = libEmpty ?: return
        if (draggingId != null) return
        if (songs.isEmpty()) {
            lv.visibility = View.GONE
            empty.text = t("library.empty"); empty.visibility = View.VISIBLE
            selected.clear(); paintSelection()
            return
        }
        val rows = visibleSongs()
        selected.retainAll(songs.map { it.id }.toSet())
        countLabel?.text = t("library.count", "count" to rows.size)
        val order = canOrder(rows.size)
        orderHint?.visibility = if (order) View.VISIBLE else View.GONE
        lv.visibility = View.VISIBLE
        songAdapter?.let { it.rows = rows.toMutableList(); it.ordered = order; it.notifyDataSetChanged() }
        empty.text = t("library.none"); empty.visibility = if (rows.isEmpty()) View.VISIBLE else View.GONE
        paintSelection()
    }

    private inner class Holder(val root: View, val row: LinearLayout, val tick: android.widget.CheckBox, val handle: TextView, val title: TextView, val artist: TextView, val lists: TextView, val star: TextView) { var id = "" }

    /** The rows of the library, reused as they scroll (ViewHolder). */
    private inner class SongAdapter : android.widget.BaseAdapter() {
        var rows: MutableList<Song> = mutableListOf()
        /** The rows carry the handle (a list or «★», no text searched). */
        var ordered = false
        override fun getCount() = rows.size
        override fun getItem(p: Int) = rows[p]
        override fun getItemId(p: Int) = p.toLong()
        override fun getView(p: Int, convert: View?, parent: ViewGroup): View {
            val h = convert?.tag as? Holder ?: makeHolder()
            bindRow(h, songById(rows[p].id) ?: rows[p], ordered)
            return h.root
        }
    }

    private fun makeHolder(): Holder {
        lateinit var h: Holder
        val title = label("", 15f, bold = true).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END }
        val artist = label("", 13f, col(R.color.n_muted)).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END }
        val listsBtn = listsButton({ h.id }) { renderLibHead(); if (listFilter != null) refreshRows() }
        val star = starButton({ h.id }) { if (listFilter == STARRED) refreshRows() }.apply { tag = "song-star" }
        val handle = label("⠿", 22f, col(R.color.n_muted)).apply {
            tag = "list-handle"; gravity = Gravity.CENTER; minWidth = px(40); minHeight = px(44); visibility = View.GONE
            setOnTouchListener { _, ev -> handleTouch(h.id, ev) }
        }
        val tick = android.widget.CheckBox(this).apply {
            tag = "song-tick"
            setOnClickListener { if (isChecked) selected.add(h.id) else selected.remove(h.id); paintSelection() }
        }
        val row = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            background = rounded(col(R.color.n_card), px(14), px(1), col(R.color.n_line))
            setPadding(px(4), px(10), px(6), px(10))
            isClickable = true
            setOnClickListener { openSong(h.id) }
            addView(tick)
            addView(handle)
            addView(LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                add(title)
                add(artist, top = 2)
            }, LinearLayout.LayoutParams(0, WRAP, 1f))
            addView(listsBtn)
            addView(star)
        }
        val root = FrameLayout(this).apply {
            setPadding(0, px(6), 0, 0)
            addView(row, FrameLayout.LayoutParams(MATCH, WRAP))
        }
        h = Holder(root, row, tick, handle, title, artist, listsBtn, star)
        root.tag = h
        return h
    }

    private fun bindRow(h: Holder, s: Song, ordered: Boolean) {
        h.id = s.id
        h.row.tag = "song-item:" + s.id
        h.handle.visibility = if (ordered) View.VISIBLE else View.GONE
        h.handle.contentDescription = t("lists.dragHandle", "title" to s.title)
        h.row.setPadding(px(4), px(10), px(6), px(10))
        h.tick.isChecked = s.id in selected
        h.tick.contentDescription = t("bulk.select", "title" to s.title)
        liftRow(h, s.id == draggingId)
        h.title.text = s.title
        h.artist.text = s.artist.ifEmpty { t("library.noArtist") }
        bindLists(h.lists, s)
        bindStar(h.star, s)
    }


    /**
     * Dragging a row by its handle: the handle takes the press and the ListView takes the rest of
     * the gesture (it intercepts while [draggingId] is set), so that moving the song in the
     * adapter's data does not cancel the touch. The order is saved on release.
     */
    private fun handleTouch(id: String, ev: android.view.MotionEvent): Boolean {
        if (ev.actionMasked != android.view.MotionEvent.ACTION_DOWN) return true
        val adapter = songAdapter ?: return false
        if (!adapter.ordered) return false
        draggingId = id
        songListView?.let { lv -> for (i in 0 until lv.childCount) (lv.getChildAt(i).tag as? Holder)?.let { h -> if (h.id == id) liftRow(h, true) } }
        return true
    }

    private fun liftRow(h: Holder, lifted: Boolean) {
        h.row.elevation = if (lifted) px(6).toFloat() else 0f
        h.row.background = rounded(col(R.color.n_card), px(14), px(if (lifted) 2 else 1), col(if (lifted) R.color.n_accent else R.color.n_line))
    }

    /** The rest of a drag, seen by the ListView. */
    private fun dragTouch(lv: ListView, ev: android.view.MotionEvent) {
        val adapter = songAdapter ?: return
        val dragged = draggingId ?: return
        when (ev.actionMasked) {
            android.view.MotionEvent.ACTION_MOVE -> {
                val y = ev.y.toInt()
                if (y < px(48)) lv.smoothScrollBy(-px(24), 0) else if (y > lv.height - px(48)) lv.smoothScrollBy(px(24), 0)
                val to = lv.pointToPosition(lv.width / 2, y.coerceIn(0, lv.height - 1))
                val from = adapter.rows.indexOfFirst { it.id == dragged }
                if (to != android.widget.AdapterView.INVALID_POSITION && from >= 0 && to != from) {
                    adapter.rows.add(to, adapter.rows.removeAt(from))
                    adapter.notifyDataSetChanged()
                }
            }
            android.view.MotionEvent.ACTION_UP, android.view.MotionEvent.ACTION_CANCEL -> {
                draggingId = null
                listFilter?.let { reorderList(it, adapter.rows.map { s -> s.id }) }
                adapter.notifyDataSetChanged()
            }
        }
    }

    /** A pill that turns something on and off, painted again in place. */
    private fun toggleChip(tag: String, text: String, isOn: () -> Boolean, toggle: () -> Unit): TextView {
        lateinit var v: TextView
        fun paint() {
            val on = isOn()
            v.text = (if (on) "✓ " else "") + text
            v.isSelected = on
            v.setTextColor(col(if (on) R.color.n_accent else R.color.n_muted))
            v.background = rounded(col(if (on) R.color.n_accent_soft else R.color.n_card), px(16), px(1), col(if (on) R.color.n_accent else R.color.n_line))
        }
        v = chip(text, isOn()) { toggle(); paint() }.apply { this.tag = tag }
        paint()
        return v
    }

    private fun chip(text: String, on: Boolean, run: () -> Unit) = label(text, 13f, col(if (on) R.color.n_accent else R.color.n_muted)).apply {
        background = rounded(col(if (on) R.color.n_accent_soft else R.color.n_card), px(16), px(1), col(if (on) R.color.n_accent else R.color.n_line))
        setPadding(px(12), px(5), px(12), px(5)); isClickable = true; isSelected = on; setOnClickListener { run() }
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
        col.addView(backRow(), LinearLayout.LayoutParams(MATCH, WRAP).apply { setMargins(px(14), px(8), px(14), 0) })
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
        updateSong()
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
        updateSong()
    }

    private fun pickVariant(s: Song, v: Voicing) {
        val o = openVariants ?: return
        val base = shown(s).shapes ?: emptyMap()
        change(s, changes.copy(shapes = base + (slotKey(o.id, o.chord, o.at) to SongData.shapeKey(v.frets))))
        openVariants = null
        updateSong()
    }

    private fun patch(s: Song, f: (Song) -> Song) {
        val next = f(s).copy(ts = System.currentTimeMillis())
        songs = songs.map { if (it.id == s.id) next else it }
        scope.launch {
            try { withContext(Dispatchers.IO) { SongbookApp.save(next) } }
            catch (e: Exception) { toast(errorText(e)) }
        }
    }

    private fun setLook(l: Look) { look = l; SongbookApp.saveLook(this, l); applyAwake() }

    /** The screen does not turn off while a song scrolls, or ever if «keep screen on» is set. */
    private fun applyAwake() {
        if (scrolling || look.keepAwake) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private fun songView(): View? {
        val s = currentSong() ?: return null
        val sv = shown(s)
        val parsed = SongText.parse(s.body)
        songParsed = parsed
        val tabs = SongText.tabLines(parsed.lines)
        builtFrom = builtKey(s)
        val semis = sv.transpose
        val tr = SongText.transposer(parsed.chords, semis)
        val scale = look.fontScale.toFloat()

        val frame = FrameLayout(this)
        val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(px(14), px(10), px(14), px(110)); tag = "song-view" }

        col.add(backRow())
        col.add(label(browsingLine(s), 12.5f, col(R.color.n_muted)).apply { tag = "song-browsing"; setPadding(px(2), px(4), 0, 0) })
        val (prev, next) = neighbours(s)
        col.add(LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(round("‹", t("song.prev")) { prev?.let { go(it) } }.apply { tag = "song-prev-top"; enable(this, prev != null) })
            addView(round("›", t("song.next")) { next?.let { go(it) } }.apply { tag = "song-next-top"; enable(this, next != null) },
                LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(6) })
            addView(View(this@MainActivity), LinearLayout.LayoutParams(0, 1, 1f))
            addView(listsButton({ s.id }) {}.also { bindLists(it, s) })
            addView(starButton({ s.id }) {}.apply { tag = "song-view-star"; bindStar(this, s) })
        })
        col.add(LinearLayout(this).apply {
            gravity = Gravity.TOP
            addView(LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                add(label(s.title, 21f * scale, bold = true))
                if (s.artist.isNotEmpty()) add(label(s.artist, 14f * scale, col(R.color.n_muted)))
            }, LinearLayout.LayoutParams(0, WRAP, 1f))
            addView(small(t("song.edit")) { startEdit(Draft(s.id, s.title, s.artist, s.key ?: "", s.body, s.source)) }.apply { tag = "song-edit" })
            addView(pill(t("song.save"), filled = true) { currentSong()?.let { saveChanges(it) } }.apply { tag = "song-save"; savePill = this; visibility = if (changes.empty) View.GONE else View.VISIBLE },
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
                    addView(label("", 16f, bold = true).apply { tag = "key"; keyLabel = this })
                    addView(label("", 11f).apply { semisLabel = this })
                })
                addView(round("+", t("song.up")) { transpose(s, 1) }.apply { tag = "transpose-up" })
            })
            addView(LinearLayout(this@MainActivity).apply {
                gravity = Gravity.CENTER_VERTICAL; setPadding(px(6), px(4), px(8), px(4))
                background = rounded(col(R.color.n_card), px(20), px(1), col(R.color.n_line))
                tag = "instrument"; contentDescription = t("song.instrument"); isClickable = true
                setOnClickListener { pickInstruments() }
                addView(LinearLayout(this@MainActivity).apply { instBox = this })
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
                addView(chip(t("share.shareSong"), false) { openShare(true, s.id) }.apply { tag = "share-song" }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(6) })
            })
            addView(LinearLayout(this@MainActivity).apply {
                gravity = Gravity.CENTER_VERTICAL; setPadding(0, px(2), 0, px(2))
                addView(toggleChip("toggle-diagrams", t("song.diagrams"), { look.diagrams }) { setLook(look.copy(diagrams = !look.diagrams)); updateSong() })
                addView(toggleChip("toggle-tabs", t("song.tabs"), { look.tabs }) { setLook(look.copy(tabs = !look.tabs)); paintTabs() }.apply {
                    enable(this, tabs.isNotEmpty()); if (tabs.isEmpty()) tooltipText = t("song.tabsNo")
                }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(6) })
            })
            addView(LinearLayout(this@MainActivity).apply {
                gravity = Gravity.CENTER_VERTICAL; setPadding(px(6), px(2), 0, px(2))
                addView(toggleChip("toggle-awake", t("song.keepAwake"), { look.keepAwake }) { setLook(look.copy(keepAwake = !look.keepAwake)) }.apply { tooltipText = t("song.keepAwakeHint") })
            })
        }, top = 10)

        col.add(LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; stripsHost = this })
        renderStrips(s, parsed, tr)

        val sheet = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; tag = "song-sheet" }
        chordLabels.clear()
        val lineViews = parsed.lines.mapIndexed { i, line -> lineView(s, i, line, tr, scale).also { sheet.add(it) } }
        tabViews = tabs.map { lineViews[it] }
        paintTabs()
        s.source?.let { src ->
            sheet.add(label(t("song.source") + ": " + src, 12f, col(R.color.n_muted)).apply {
                isClickable = true; setOnClickListener { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(src))) }
            }, top = 28)
        }
        col.add(sheet, top = 8)
        col.add(LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(small("‹ " + (prev?.title ?: t("song.prev"))) { prev?.let { go(it) } }.apply {
                tag = "song-prev"; maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END; enable(this, prev != null)
            }, LinearLayout.LayoutParams(0, WRAP, 1f))
            addView(small((next?.title ?: t("song.next")) + " ›") { next?.let { go(it) } }.apply {
                tag = "song-next"; maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END; gravity = Gravity.END; enable(this, next != null)
            }, LinearLayout.LayoutParams(0, WRAP, 1f).apply { marginStart = px(8) })
        }, top = 24)

        val scroll = ScrollView(this).apply { addView(col) }
        songScroll = scroll
        scroll.setOnScrollChangeListener { v, _, _, _, _ -> if (atEnd && v.canScrollVertically(1)) { atEnd = false; syncAuto() } }
        frame.addView(scroll, full())
        frame.addView(label("", 13f, col(R.color.n_muted)).apply {
            tag = "auto-status"; visibility = View.GONE
            background = rounded(col(R.color.n_card), px(16), px(1), col(R.color.n_line)); setPadding(px(12), px(4), px(12), px(4))
            autoNote = this
        }, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply { bottomMargin = px(84) })
        frame.addView(scroller(s), FrameLayout.LayoutParams(WRAP, WRAP, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply { bottomMargin = px(16) })
        songFrame = frame
        paintSongParts(s, tr)
        popChord?.let { (chord, at) -> addPopup(frame, s, chord, at) }
        return frame
    }

    /** Shows or hides the tablature in place (the scroll position and the chords stay). */
    private fun paintTabs() { for (v in tabViews) v.visibility = if (look.tabs) View.VISIBLE else View.GONE }

    private fun builtKey(s: Song): List<Any?> = listOf(s.id, s.title, s.artist, s.body, s.key, s.source, s.instrument, s.grips, look.fontScale, neighbours(s).let { (p, n) -> listOf(p?.id, p?.title, n?.id, n?.title) }, browsingLine(s))

    /** The diagrams of the song's chords, one strip per instrument. */
    private fun renderStrips(s: Song, parsed: Parsed, tr: (String) -> String) {
        val col = stripsHost ?: return
        col.removeAllViews()
        val chords = parsed.chords.map(tr)
        val insts = look.instruments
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
            is Line.Lyric -> label(line.text, size).apply { typeface = Typeface.MONOSPACE; setPadding(0, px(2), 0, px(2)) }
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
                        // Fixed width, as on paper: the chord falls right over its syllable.
                        typeface = Typeface.create(Typeface.MONOSPACE, if (seg.ann) Typeface.NORMAL else Typeface.BOLD)
                        setPadding(0, 0, if (shown != null) px(size * 0.35f) else 0, 0)
                        if (chord != null && !seg.ann) {
                            isClickable = true
                            chordLabels.add(ChordLabel(this, chord, "$index.$j"))
                        }
                        if (only) setPadding(0, 0, px(size * 0.4f), 0)
                    })
                    if (!only) addView(label(w, size).apply { typeface = Typeface.MONOSPACE; setLineSpacing(0f, 1f) })
                })
            }
        }
    }

    /** A chord of the lyrics as it is shown now (transposed), and underlined if this occurrence has its own variant. */
    private fun bindChord(s: Song, c: ChordLabel, tr: (String) -> String) {
        val shown = tr(c.chord)
        val v = c.view
        if (v.text.toString() != shown) v.text = shown
        v.tag = "chord:$shown"
        v.setOnClickListener { showChord(shown, c.at) }
        val under = hasOwnShape(s, shown, c.at)
        v.paintFlags = if (under) v.paintFlags or android.graphics.Paint.UNDERLINE_TEXT_FLAG else v.paintFlags and android.graphics.Paint.UNDERLINE_TEXT_FLAG.inv()
    }

    /** What transposing, a variant, the speed or the instruments change: the key, «Save», the pills, the chords. */
    private fun paintSongParts(s: Song, tr: (String) -> String) {
        val parsed = songParsed ?: return
        val semis = shown(s).transpose
        keyLabel?.text = SongText.displayKey(s.key, parsed.chords, semis).ifEmpty { "—" }
        semisLabel?.apply { text = if (semis > 0) "+$semis" else "$semis"; visibility = if (semis != 0) View.VISIBLE else View.GONE }
        savePill?.visibility = if (changes.empty) View.GONE else View.VISIBLE
        instBox?.let { box ->
            box.removeAllViews()
            for (id in look.instruments) box.addView(instPill(id, true), LinearLayout.LayoutParams(WRAP, WRAP).apply { marginEnd = px(4) })
        }
        for (c in chordLabels) bindChord(s, c, tr)
    }

    /**
     * Updates the open song in place: only the chords, the diagrams, the key, the scroller and the
     * window of a chord. The header, the lyrics and the scroll position stay as they are.
     */
    private fun updateSong() {
        val s = currentSong() ?: return
        val parsed = songParsed
        val frame = songFrame
        if (view != View_.SONG || parsed == null || frame == null) { rebuildSong(); return }
        val tr = SongText.transposer(parsed.chords, shown(s).transpose)
        renderStrips(s, parsed, tr)
        paintSongParts(s, tr)
        popup?.let { frame.removeView(it) }
        popup = null
        popChord?.let { (chord, at) -> addPopup(frame, s, chord, at) } ?: syncBack()
        renderScroller()
        syncAuto()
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
        updateSong()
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
        updateSong()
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
    private fun pickInstruments() {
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
                        render(); updateSong()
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

    // ---------- several at once (the ticked songs) ----------

    /** «Tick all»: the rows shown, or none if they were all ticked already. */
    private fun selectAll() {
        val ids = songAdapter?.rows?.map { it.id } ?: return
        if (ids.isNotEmpty() && selected.containsAll(ids)) selected.removeAll(ids.toSet()) else selected.addAll(ids)
        repaintTicks(); paintSelection()
    }

    /** Only the ticks of the rows on screen (the ListView reuses its rows; nothing is rebuilt). */
    private fun repaintTicks() {
        val lv = songListView ?: return
        for (i in 0 until lv.childCount) (lv.getChildAt(i).tag as? Holder)?.let { it.tick.isChecked = it.id in selected }
    }

    /** «Tick all» (☐ none, ▣ some, ☑ all of the rows shown) and the bar of what to do with the ticked ones. */
    private fun paintSelection() {
        val ids = songAdapter?.rows?.map { it.id } ?: emptyList()
        val n = ids.count { it in selected }
        selectAllChip?.let { c ->
            c.text = (if (n == 0) "☐ " else if (n == ids.size) "☑ " else "▣ ") + t("bulk.selectAll")
            c.visibility = if (ids.isEmpty()) View.GONE else View.VISIBLE
            markChip(c, n > 0)
        }
        val on = selected.isNotEmpty() && view == View_.LIBRARY
        bulkBar?.visibility = if (on) View.VISIBLE else View.GONE
        bulkCount?.text = t("bulk.selected", "count" to selected.size)
        songListView?.let { it.setPadding(it.paddingLeft, it.paddingTop, it.paddingRight, px(if (on) 120 else 24)) }
    }

    private fun bulkBarView(): View = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL; tag = "bulk-bar"
        background = rounded(col(R.color.n_card), px(16), px(1), col(R.color.n_line)); elevation = px(8).toFloat()
        setPadding(px(12), px(8), px(12), px(10))
        add(label("", 13f, col(R.color.n_muted)).apply { tag = "bulk-count"; bulkCount = this })
        add(HorizontalScrollView(this@MainActivity).apply {
            isHorizontalScrollBarEnabled = false
            addView(LinearLayout(this@MainActivity).apply {
                fun put(v: View, first: Boolean = false) = addView(v, LinearLayout.LayoutParams(WRAP, WRAP).apply { if (!first) marginStart = px(8) })
                put(pill(t("bulk.share"), filled = true) { openShare(true, songIds = selected.toList()) }.apply { tag = "bulk-share" }, first = true)
                put(pill(t("bulk.addToList")) { bulkAddMenu() }.apply { tag = "bulk-add" })
                put(pill(t("bulk.removeFromList")) { bulkRemoveMenu() }.apply { tag = "bulk-remove" })
                put(pill(t("bulk.delete")) { confirmBulkDelete() }.apply { tag = "bulk-delete"; setTextColor(col(R.color.n_danger)) })
                put(pill(t("bulk.clear")) { selected.clear(); repaintTicks(); paintSelection() }.apply { tag = "bulk-clear" })
            })
        }, top = 6)
    }.let { bar -> FrameLayout(this).apply { setPadding(px(10), 0, px(10), px(10)); addView(bar); bulkBar = this; visibility = View.GONE } }

    /** «Add to a list»: the lists, and a new one. */
    private fun bulkAddMenu() {
        val (dialog, body) = sheet(t("bulk.addToList"))
        for (l in lists) body.add(pill(l.name) { dialog.dismiss(); addSelectedToList(l) }.apply { tag = "bulk-add-to:" + l.name }, top = 8, width = WRAP)
        val name = field(t("lists.newPlaceholder")).apply { tag = "bulk-new-name"; filters = arrayOf(android.text.InputFilter.LengthFilter(60)) }
        val add = pill(t("lists.add"), filled = true) {
            createList((name.text ?: "").toString()) { l -> dialog.dismiss(); addSelectedToList(l) }
        }.apply { tag = "bulk-new-add" }
        body.add(LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(name, LinearLayout.LayoutParams(0, WRAP, 1f))
            addView(add, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(6) })
        }, top = 14)
        dialog.show()
    }

    /** The ticked songs into [l]: the ones already in it stay where they were; the rest go to the end. */
    private fun addSelectedToList(l: SongList) {
        val add = songs.filter { it.id in selected && l.id !in (it.lists ?: emptyList()) }
        if (add.isNotEmpty()) {
            val list = lists.firstOrNull { it.id == l.id } ?: l
            reorderList(l.id, songsOf(list).map { it.id } + add.map { it.id })
            for (s in add) patch(s) { it.copy(lists = (it.lists ?: emptyList()) + l.id) }
        }
        toast(t("bulk.added", "count" to add.size, "name" to l.name))
        renderList()
    }

    /** «Remove from a list»: only the lists some ticked song is in. */
    private fun bulkRemoveMenu() {
        val inSome = songs.filter { it.id in selected }.flatMap { it.lists ?: emptyList() }.toSet()
        val options = lists.filter { it.id in inSome }
        if (options.isEmpty()) { toast(t("bulk.noLists")); return }
        val (dialog, body) = sheet(t("bulk.removeFromList"))
        for (l in options) body.add(pill(l.name) {
            dialog.dismiss()
            val out = songs.filter { it.id in selected && l.id in (it.lists ?: emptyList()) }
            for (s in out) patch(s) { it.copy(lists = (it.lists!! - l.id).ifEmpty { null }) }
            toast(t("bulk.removedFrom", "count" to out.size, "name" to l.name))
            renderList()
        }.apply { tag = "bulk-remove-from:" + l.name }, top = 8, width = WRAP)
        dialog.show()
    }

    private fun confirmBulkDelete() {
        val ids = selected.toList()
        val (dialog, body) = sheet(t("bulk.deleteTitle", "count" to ids.size))
        body.add(label(t("bulk.deleteBody"), 15f, col(R.color.n_muted)))
        body.add(LinearLayout(this).apply {
            gravity = Gravity.END
            addView(pill(t("song.cancel")) { dialog.dismiss() })
            addView(pill(t("bulk.deleteConfirm"), filled = true) {
                dialog.dismiss()
                scope.launch {
                    var n = 0
                    try { withContext(Dispatchers.IO) { for (id in ids) { SongbookApp.remove(id); n++ } } }
                    catch (e: Exception) { toast(errorText(e)) }
                    val gone = ids.take(n).toSet()
                    songs = songs.filter { it.id !in gone }
                    selected.removeAll(gone)
                    if (n > 0) toast(t("bulk.deleted", "count" to n))
                    renderList()
                }
            }.apply { tag = "bulk-delete-confirm"; background = rounded(col(R.color.n_danger), px(24)) },
                LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(10) })
        }, top = 20)
        dialog.show()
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
                if (sv.scrollY == before && !sv.canScrollVertically(1)) { atEnd = true; stopScroll(); return }
            }
            Choreographer.getInstance().postFrameCallback(this)
        }
    }

    private fun startScroll() {
        scrolling = true; lastFrame = 0L; carry = 0f
        syncAuto()
        applyAwake()
        Choreographer.getInstance().postFrameCallback(frameCb)
        renderScroller()
    }

    /** The pause button: with Auto on, it listens again. */
    private fun pauseScroll() {
        stopScroll()
        syncAuto()
    }

    private fun stopScroll() {
        if (!scrolling) return
        scrolling = false
        Choreographer.getInstance().removeFrameCallback(frameCb)
        applyAwake()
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
        bar.addView(label(t("song.auto"), 13f, col(if (look.autoStart) R.color.n_on_accent else R.color.n_muted), bold = true).apply {
            tag = "auto-start"; contentDescription = t("song.autoStart"); gravity = Gravity.CENTER
            isSelected = look.autoStart
            background = rounded(col(if (look.autoStart) R.color.n_accent else R.color.n_card), px(20), if (look.autoStart) 0 else px(1), col(R.color.n_line))
            minHeight = px(40); setPadding(px(12), 0, px(12), 0)
            isClickable = true; setOnClickListener { toggleAuto() }
        }, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginEnd = px(8) })
        bar.addView(round("−", t("song.slower")) { changeSpeed(-1) }.apply { tag = "speed-down" })
        bar.addView(label(if (scrolling) "❚❚" else "▶", 18f, col(R.color.n_on_accent), bold = true).apply {
            tag = "autoscroll"; contentDescription = if (scrolling) t("song.pause") else t("song.play")
            gravity = Gravity.CENTER
            background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(col(R.color.n_accent)) }
            isClickable = true; setOnClickListener { if (scrolling) pauseScroll() else startScroll() }
        }, LinearLayout.LayoutParams(px(50), px(50)).apply { marginStart = px(8) })
        bar.addView(label(t("song.speed", "n" to shown(s).speed), 13f, col(R.color.n_muted)).apply { tag = "speed"; gravity = Gravity.CENTER; minWidth = px(88) })
        bar.addView(round("+", t("song.faster")) { changeSpeed(1) }.apply { tag = "speed-up" })
    }

    private fun changeSpeed(d: Int) {
        val s = currentSong() ?: return
        change(s, changes.copy(speed = (shown(s).speed + d).coerceIn(1, 10)))
        savePill?.visibility = if (changes.empty) View.GONE else View.VISIBLE
        renderScroller()
    }

    // ---------- editor ----------

    private fun startEdit(d: Draft) { draft = d; show(View_.EDIT) }

    private fun reviewDraft(d: SongDraft) {
        startEdit(Draft(null, d.title, d.artist, d.key ?: "", d.body, d.source, extra = d))
    }

    private fun editorView(): View {
        val d = draft ?: return View(this)
        val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(px(14), px(12), px(14), px(24)); tag = "editor" }
        col.add(backRow())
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
        col.add(backRow())
        val q = searchField(t("web.placeholder"), webQuery, "web-query", { webQuery = it }) { groups = emptyList(); renderGroups() }.apply {
            val e = findViewWithTag<EditText>("web-query")
            e.imeOptions = android.view.inputmethod.EditorInfo.IME_ACTION_SEARCH
            e.setOnEditorActionListener { _, _, _ -> search(); true }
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

    // ---------- lists, star, previous / next ----------

    private fun enable(v: View, on: Boolean) { v.isEnabled = on; v.isClickable = on; v.alpha = if (on) 1f else 0.4f }

    /** Previous and next in the library's order (the chosen list, the search); without the search if the song is not in it. */
    private fun neighbours(s: Song): Pair<Song?, Song?> = browsingRows(s).let { (rows, i) ->
        (if (i > 0) rows[i - 1] else null) to (if (i >= 0 && i < rows.size - 1) rows[i + 1] else null)
    }

    /** The rows «previous / next» go through (the library's list, in its order) and where [s] is in them. */
    private fun browsingRows(s: Song): Pair<List<Song>, Int> {
        var rows = visibleSongs()
        if (rows.none { it.id == s.id }) { val q = filter; filter = ""; rows = visibleSongs(); filter = q }
        return rows to rows.indexOfFirst { it.id == s.id }
    }

    /** «Misa · 2 de 5», «★ Con estrella · 1 de 3» or «Todas tus canciones · 3 de 12»: the list you go through. */
    private fun browsingLine(s: Song): String {
        val name = if (listFilter == STARRED) "★ " + t("library.byStar") else lists.firstOrNull { it.id == listFilter }?.name ?: t("song.allSongs")
        val (rows, i) = browsingRows(s)
        return if (i >= 0) t("song.inList", "name" to name, "pos" to i + 1, "total" to rows.size) else name
    }

    private fun go(s: Song) {
        stopScroll()
        openSong(s.id)
        songScroll?.post { songScroll?.scrollTo(0, 0) }
    }

    private fun bindStar(v: TextView, s: Song) {
        v.text = if (s.star) "★" else "☆"
        v.setTextColor(if (s.star) 0xFFE0A800.toInt() else col(R.color.n_muted))
        v.isSelected = s.star
    }

    /** The star of a song; it repaints itself, and [after] does what else depends on it. */
    private fun starButton(idOf: () -> String, after: () -> Unit) = label("☆", 22f, col(R.color.n_muted)).apply {
        contentDescription = t("library.star"); gravity = Gravity.CENTER
        minWidth = px(44); minHeight = px(44); isClickable = true
        setOnClickListener {
            val cur = songs.firstOrNull { it.id == idOf() } ?: return@setOnClickListener
            // What is starred goes to the end of the order of «★».
            if (!cur.star && cur.id !in starOrder) reorderList(STARRED, starredSongs().map { it.id } + cur.id)
            patch(cur) { it.copy(star = !it.star) }
            songs.firstOrNull { it.id == cur.id }?.let { bindStar(this, it) }
            after()
        }
    }

    private fun inLists(s: Song) = (s.lists ?: emptyList()).filter { id -> lists.any { it.id == id } }

    private fun bindLists(v: TextView, s: Song) {
        val n = inLists(s).size
        v.text = if (n > 0) "☰ $n" else "☰"
        v.setTextColor(col(if (n > 0) R.color.n_accent else R.color.n_muted))
        v.setTypeface(Typeface.create(v.typeface, if (n > 0) Typeface.BOLD else Typeface.NORMAL))
    }

    /** The lists button of a song: how many it is in, and a dropdown to tick lists and create one. */
    private fun listsButton(idOf: () -> String, after: () -> Unit): TextView = label("☰", 18f, col(R.color.n_muted)).apply {
        tag = "song-lists"; contentDescription = t("lists.pick"); gravity = Gravity.CENTER
        minWidth = px(44); minHeight = px(44); isClickable = true
        setOnClickListener { v -> val id = idOf(); listMenu(v, id) { songs.firstOrNull { it.id == id }?.let { bindLists(this, it) }; after() } }
    }

    private fun listMenu(anchor: View, songId: String, after: () -> Unit) {
        val box = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL; tag = "song-lists-menu"
            background = rounded(col(R.color.n_card), px(12), px(1), col(R.color.n_line)); setPadding(px(8), px(8), px(8), px(8))
            minimumWidth = px(230)
        }
        val pop = android.widget.PopupWindow(box, WRAP, WRAP, true).apply {
            elevation = px(8).toFloat(); isOutsideTouchable = true
            inputMethodMode = android.widget.PopupWindow.INPUT_METHOD_NEEDED
        }
        // Se coloca a mano: debajo del botón si cabe y si no encima, siempre dentro de lo que se
        // ve de la ventana. Al abrirse el teclado (la ventana se achica, adjustResize) o al crecer
        // el desplegable se vuelve a colocar: en las filas de abajo el teclado lo tapaba.
        var placed = -1 to -1
        fun place(update: Boolean) {
            box.measure(View.MeasureSpec.UNSPECIFIED, View.MeasureSpec.UNSPECIFIED)
            val w = maxOf(box.width, box.measuredWidth); val h = box.measuredHeight
            val frame = android.graphics.Rect(); anchor.getWindowVisibleDisplayFrame(frame)
            val a = IntArray(2); anchor.getLocationOnScreen(a)
            val x = (a[0] + anchor.width - w).coerceIn(frame.left, maxOf(frame.left, frame.right - w))
            val below = a[1] + anchor.height
            val y = if (below + h <= frame.bottom) below else minOf(a[1] - h, frame.bottom - h).coerceAtLeast(frame.top)
            if (update && placed == (x to y)) return
            placed = x to y
            if (update) pop.update(x, y, -1, -1) else pop.showAtLocation(anchor, Gravity.NO_GRAVITY, x, y)
        }
        val relayout = android.view.ViewTreeObserver.OnGlobalLayoutListener { if (pop.isShowing) place(true) }
        pop.setOnDismissListener {
            anchor.viewTreeObserver.removeOnGlobalLayoutListener(relayout)
            box.viewTreeObserver.removeOnGlobalLayoutListener(relayout)
            after()
        }
        fun render() {
            box.removeAllViews()
            val song = songs.firstOrNull { it.id == songId } ?: return
            val mine = inLists(song)
            if (lists.isEmpty()) box.add(label(t("lists.none"), 13f, col(R.color.n_muted)).apply { setPadding(px(6), px(2), px(6), px(6)) })
            for (l in lists) box.add(android.widget.CheckBox(this@MainActivity).apply {
                text = l.name; isChecked = l.id in mine; tag = "list-opt-" + l.name
                setTextColor(col(R.color.n_text)); setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
                setOnClickListener { toggleSongList(songId, l.id); render() }
            })
            val name = field(t("lists.newPlaceholder")).apply {
                tag = "list-new-name"; filters = arrayOf(android.text.InputFilter.LengthFilter(60))
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
            }
            val addBtn = pill(t("lists.add")) { createList((name.text ?: "").toString()) { l -> if (l.id !in inLists(songs.first { it.id == songId })) toggleSongList(songId, l.id); render() } }.apply { tag = "list-new-add" }
            enable(addBtn, false)
            name.onText { enable(addBtn, it.isNotBlank()) }
            name.setOnEditorActionListener { _, _, _ -> if (name.text.isNotBlank()) addBtn.performClick(); true }
            box.add(LinearLayout(this).apply {
                gravity = Gravity.CENTER_VERTICAL
                addView(name, LinearLayout.LayoutParams(0, WRAP, 1f))
                addView(addBtn, LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(6) })
            }, top = 6)
        }
        render()
        place(false)
        anchor.viewTreeObserver.addOnGlobalLayoutListener(relayout)
        box.viewTreeObserver.addOnGlobalLayoutListener(relayout)
    }

    /** A new list (or the one with that name, ignoring case). */
    private fun createList(raw: String, then: (SongList) -> Unit) {
        val n = raw.trim()
        if (n.isEmpty()) return
        val coll = coll.apply { strength = java.text.Collator.PRIMARY }
        lists.firstOrNull { coll.compare(it.name, n) == 0 }?.let { then(it); return }
        val now = System.currentTimeMillis()
        val l = SongList(java.util.UUID.randomUUID().toString(), n, emptyList(), now, now)
        lists = sortLists(lists + l)
        scope.launch {
            try { withContext(Dispatchers.IO) { SongbookApp.saveList(l) } } catch (e: Exception) { toast(errorText(e)) }
        }
        then(l)
    }

    /** Put a song in a list or take it out; what is added goes to the end of the list's order. */
    private fun toggleSongList(songId: String, listId: String) {
        val s = songs.firstOrNull { it.id == songId } ?: return
        val cur = s.lists ?: emptyList()
        val adding = listId !in cur
        val list = lists.firstOrNull { it.id == listId }
        if (adding && list != null && songId !in list.order) reorderList(listId, songsOf(list).map { it.id } + songId)
        val next = if (adding) cur + listId else cur - listId
        patch(s) { it.copy(lists = next.ifEmpty { null }) }
    }

    private fun reorderList(listId: String, ids: List<String>) {
        if (listId == STARRED) {
            val now = System.currentTimeMillis()
            val saved = starList?.copy(order = ids, ts = now) ?: SongList(STARRED, "★", ids, now, now)
            starList = saved
            scope.launch { try { withContext(Dispatchers.IO) { SongbookApp.saveList(saved) } } catch (e: Exception) { toast(errorText(e)) } }
            return
        }
        val l = lists.firstOrNull { it.id == listId } ?: return
        val saved = l.copy(order = ids, ts = System.currentTimeMillis())
        lists = sortLists(lists.map { if (it.id == listId) saved else it })
        scope.launch { try { withContext(Dispatchers.IO) { SongbookApp.saveList(saved) } } catch (e: Exception) { toast(errorText(e)) } }
    }

    private fun confirmDeleteList(l: SongList) {
        val (dialog, body) = sheet(t("lists.deleteTitle", "name" to l.name))
        body.add(label(t("lists.deleteBody"), 15f, col(R.color.n_muted)))
        body.add(LinearLayout(this).apply {
            gravity = Gravity.END
            addView(pill(t("song.cancel")) { dialog.dismiss() })
            addView(pill(t("lists.deleteConfirm"), filled = true) {
                dialog.dismiss()
                scope.launch {
                    try {
                        withContext(Dispatchers.IO) { SongbookApp.removeList(l.id) }
                        lists = lists.filter { it.id != l.id }
                        if (listFilter == l.id) listFilter = null
                        for (s in songs.filter { l.id in (it.lists ?: emptyList()) }) patch(s) { it.copy(lists = (it.lists!! - l.id).ifEmpty { null }) }
                        renderList(); toast(t("lists.deleted"))
                    } catch (e: Exception) { toast(errorText(e)) }
                }
            }.apply { tag = "list-delete-confirm"; background = rounded(col(R.color.n_danger), px(24)) },
                LinearLayout.LayoutParams(WRAP, WRAP).apply { marginStart = px(10) })
        }, top = 20)
        dialog.show()
    }

    /** «Reorder»: the songs of the list with a handle; dragging a row by it moves it, and the order is saved on release. */
    /** A search field with a × that empties it (and runs [onClear]). */
    private fun searchField(hint: String, value: String, testTag: String, onChange: (String) -> Unit, onClear: () -> Unit): FrameLayout {
        val e = field(hint).apply {
            tag = testTag; contentDescription = hint
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            setText(value); setPadding(paddingLeft, paddingTop, px(44), paddingBottom)
        }
        val x = label("×", 22f, col(R.color.n_muted)).apply {
            tag = "$testTag-clear"; contentDescription = t("search.clear"); gravity = Gravity.CENTER
            minWidth = px(44); minHeight = px(44); isClickable = true
            visibility = if (value.isEmpty()) View.GONE else View.VISIBLE
            setOnClickListener { e.setText(""); onClear(); e.requestFocus() }
        }
        e.onText { onChange(it); x.visibility = if (it.isEmpty()) View.GONE else View.VISIBLE }
        return FrameLayout(this).apply {
            addView(e, FrameLayout.LayoutParams(MATCH, WRAP))
            addView(x, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.END or Gravity.CENTER_VERTICAL))
        }
    }

    // ---------- auto start ----------

    private var auto: AutoStart? = null
    private var autoChords: List<String> = emptyList()
    private var autoNote: TextView? = null
    /** It scrolled to the end: nothing left to scroll, so it does not listen until the reader scrolls up or opens another song. */
    private var atEnd = false
    private var autoSong: String? = null

    private fun toggleAuto() {
        setLook(look.copy(autoStart = !look.autoStart))
        renderScroller(); syncAuto()
    }

    /** Listens while: a song is open, Auto is on, it is paused and not at the end. */
    private fun syncAuto() {
        val s = currentSong()?.takeIf { view == View_.SONG }
        if (s?.id != autoSong) { autoSong = s?.id; atEnd = false }
        val active = s != null && look.autoStart && !scrolling && !atEnd && !isFinishing
        if (!active) { stopAuto(); return }
        val parsed = SongText.parse(s!!.body)
        val chords = parsed.chords.map(SongText.transposer(parsed.chords, shown(s).transpose))
        val a = auto
        if (a == null) {
            autoChords = chords
            auto = AutoStart(this, chords, { st, heard -> paintAuto(st, heard) }) {
                auto = null; paintAuto("off", null)
                if (!scrolling && view == View_.SONG) startScroll()
            }.also { it.start() }
        } else {
            if (chords != autoChords) { autoChords = chords; a.setChords(chords) }
            paintAuto(a.status, null)
        }
    }

    private fun stopAuto() {
        auto?.stop(); auto = null
        paintAuto("off", null)
    }

    private fun paintAuto(status: String, heard: String?) {
        val v = autoNote ?: return
        val text = when (status) {
            "listening" -> if (heard != null) t("song.autoHeard", "chord" to heard) else t("song.autoListening")
            "denied" -> t("tuner.denied")
            "failed" -> t("tuner.noMic")
            else -> null
        }
        v.text = text ?: ""
        v.visibility = if (text == null) View.GONE else View.VISIBLE
    }

    // ---------- small pieces ----------

    /** The screen's own back row: «‹ Back to your songs» (iOS's BackRow); it does what the back button does. */
    private fun backRow(): View = LinearLayout(this).apply {
        tag = "back"; contentDescription = t("native.back"); gravity = Gravity.CENTER_VERTICAL
        isClickable = true; minimumHeight = px(44)
        setOnClickListener { goBack() }
        addView(label("‹", 28f, col(R.color.n_accent)).apply { setPadding(0, 0, px(6), px(4)) })
        addView(label(t("native.back"), 14f, col(R.color.n_accent), bold = true))
    }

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
        private const val STARRED = SongData.STARRED
        private const val MATCH = ViewGroup.LayoutParams.MATCH_PARENT
        private const val WRAP = ViewGroup.LayoutParams.WRAP_CONTENT
    }
}
