package com.dotrino.songbook

import android.Manifest
import android.app.Activity
import android.app.Dialog
import android.content.pm.PackageManager
import android.graphics.Color
import android.view.Gravity
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import com.dotrino.sdk.BleWire
import com.dotrino.sdk.BluetoothDirect
import com.dotrino.sdk.DirectLadder
import com.dotrino.sdk.Nearby
import com.dotrino.sdk.Profile
import com.dotrino.sdk.SealedSession
import com.dotrino.sdk.ui.DotrinoQr
import com.dotrino.sdk.ui.QrScanView
import com.dotrino.sdk.webrtc.WebRtcDirect
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject

/**
 * SHARE NEARBY and RECEIVE (docs/compartir.md), over whatever screen: the PWA's `Share.vue`.
 *
 * RECEIVE shows the profile's card as a QR and announces it nearby ([Nearby], kind `songbook`:
 * Bluetooth and the local network) while open; what arrives sealed is offered, and accepted or
 * rejected. SEND lists who announces nearby and can scan a QR, then finds them CONNECTED
 * (`locate`) and sends sealed by their token: the transport picks the most direct road (WebRTC on
 * the same wifi, Bluetooth), and the proxy only for what is small.
 *
 * The connection to the transport is open only while this sheet is.
 */
class ShareSheet(
    private val activity: Activity,
    private val profile: Profile,
    /** null = RECEIVE; otherwise what is sent and the line that says it. */
    private val send: Send?,
    /** Merges what was accepted; gives the line to show. Runs off the main thread. */
    private val accept: suspend (Share.Payload) -> String,
    private val onClosed: () -> Unit,
) {
    data class Send(val what: String, val payload: () -> JsonObject)

    companion object {
        const val KIND = "songbook"
        const val APP = "songbook"
        val PROXIES = listOf("wss://proxy.dotrino.com", "wss://proxy2.dotrino.com")
        const val REQ_BLUETOOTH = 4721
        const val REQ_CAMERA = 4722
        private val BLUETOOTH = arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_ADVERTISE)
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val dialog: Dialog
    private val body: LinearLayout
    private var session: SealedSession? = null
    private val bluetooth = BluetoothDirect(activity.applicationContext)
    private var stopAnnounce: (() -> Unit)? = null
    private var discovering: Job? = null
    private var closed = false

    /** connecting | ready | sending | sent | error */
    private var status = "connecting"
    private var error = ""
    private var card = ""
    private var offer: Share.Payload? = null
    private var progress: Pair<Int, Int>? = null
    private var accepting = false
    private var sentTo = ""
    private var nearbyOff = false
    /** The cards seen nearby (SEND), in the order they appeared. */
    private val seen = mutableListOf<BleWire.Contact>()
    private var scanDialog: Dialog? = null

    init {
        val (d, b) = activity.sheet(t(if (send == null) "share.receiveTitle" else "share.sendTitle"))
        dialog = d; body = b
        dialog.setOnDismissListener { close() }
    }

    fun show() {
        render()
        dialog.show()
        scope.launch { open() }
    }

    fun close() {
        if (closed) return
        closed = true
        discovering?.cancel()
        runCatching { stopAnnounce?.invoke() }
        runCatching { bluetooth.stop() }
        scanDialog?.dismiss()
        session?.close()
        session = null
        scope.cancel()
        if (dialog.isShowing) dialog.dismiss()
        onClosed()
    }

    private fun bluetoothGranted() = BLUETOOTH.all { activity.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

    /** The answer to the permissions asked here ([MainActivity.onRequestPermissionsResult]). */
    fun onPermission(requestCode: Int, granted: Boolean) {
        if (closed) return
        when (requestCode) {
            REQ_BLUETOOTH -> scope.launch { startNearby() }
            REQ_CAMERA -> if (granted) scan() else { error = t("native.shareCamera"); render() }
        }
    }

    private suspend fun open() {
        try {
            val s = SealedSession(PROXIES, profile, APP)
            s.useDirect(DirectLadder(WebRtcDirect(activity.applicationContext), bluetooth))
            s.onWarn = { w, e -> android.util.Log.w("songbook", "share: $w", e) }
            session = s
            if (send == null) {
                s.onMessage { m -> Share.read(m.payload)?.let { p -> activity.runOnUiThread { progress = null; offer = p; render() } } }
                s.onIncoming { a -> activity.runOnUiThread { progress = if (a.done || a.failed) null else a.got to a.of; render() } }
                card = BleWire.encodeContact(profile.publickey, profile.name ?: "")
            }
            s.start()
            if (!s.awaitOnline(15_000)) throw ShareError("offline", "not online")
            if (closed) return
            status = "ready"
            render()
            // Nearby asks for Bluetooth the first time; without it the local network still works.
            if (bluetoothGranted()) startNearby() else activity.requestPermissions(BLUETOOTH, REQ_BLUETOOTH)
        } catch (e: Exception) {
            android.util.Log.w("songbook", "share: open", e)
            fail(e)
        }
    }

    private suspend fun startNearby() {
        if (closed) return
        if (bluetoothGranted()) {
            bluetooth.start()
            var waited = 0
            while (!bluetooth.available && waited < 3000) { kotlinx.coroutines.delay(100); waited += 100 }
        }
        if (send == null) {
            val n = Nearby(activity.applicationContext, bluetooth.takeIf { it.available })
            stopAnnounce = try { n.announce(KIND, card) } catch (e: Exception) { android.util.Log.w("songbook", "share: announce", e); nearbyOff = true; render(); null }
        } else discover()
    }

    /** SEND: who announces nearby, in rounds while the sheet is open; the list grows as they appear. */
    private fun discover() {
        discovering?.cancel()
        discovering = scope.launch {
            val n = Nearby(activity.applicationContext, bluetooth.takeIf { it.available })
            while (!closed) {
                try {
                    withContext(Dispatchers.IO) {
                        n.discover(KIND, 10_000) { data ->
                            val c = BleWire.decodeContact(data) ?: return@discover
                            activity.runOnUiThread {
                                if (seen.none { com.dotrino.sdk.Delegation.samePubkey(it.publickey, c.publickey) } &&
                                    !com.dotrino.sdk.Delegation.samePubkey(c.publickey, profile.publickey)) { seen.add(c); render() }
                            }
                        }
                    }
                    if (nearbyOff) { nearbyOff = false; render() }
                } catch (e: kotlinx.coroutines.CancellationException) { throw e
                } catch (e: Exception) {
                    android.util.Log.w("songbook", "share: discover", e)
                    if (!nearbyOff) { nearbyOff = true; render() }
                    kotlinx.coroutines.delay(5_000)
                }
            }
        }
    }

    /** [fatal]: the connection could not open (nothing else to do); otherwise it can be tried again. */
    private fun fail(e: Exception, fatal: Boolean = true) {
        status = if (fatal) "error" else "ready"
        val code = (e as? SealedSession.SessionError)?.code ?: (e as? com.dotrino.sdk.Mailbox.MailboxError)?.code ?: (e as? ShareError)?.code
        error = when {
            code == "offline" -> t("native.shareOffline")
            code != null && code.startsWith("share-") -> t("share.errors.$code")
            code != null && I18n.has("errors.$code") -> t("errors.$code")
            e is java.io.IOException -> t("errors.network")
            else -> t("errors.other", "message" to (e.message ?: e.toString()))
        }
        render()
    }

    class ShareError(val code: String, message: String) : Exception(message)

    // ---------- send ----------

    private fun scan() {
        if (activity.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            activity.requestPermissions(arrayOf(Manifest.permission.CAMERA), REQ_CAMERA); return
        }
        val view = QrScanView(activity)
        val d = Dialog(activity, android.R.style.Theme_Black_NoTitleBar_Fullscreen)
        d.setContentView(FrameLayout(activity).apply {
            addView(view, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
            addView(activity.label(t("share.scan"), 18f, Color.WHITE, bold = true).apply { setPadding(activity.px(20), activity.px(20), activity.px(20), activity.px(20)) },
                FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP))
            addView(activity.pill(t("share.close")) { d.dismiss() }.apply { tag = "share-scan-close" },
                FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).apply { bottomMargin = activity.px(40) })
        })
        d.setOnDismissListener { view.stop(); if (scanDialog === d) scanDialog = null }
        scanDialog = d
        d.show()
        view.start({ text -> activity.runOnUiThread { d.dismiss(); sendToCard(text) } }) { why ->
            activity.runOnUiThread { d.dismiss(); error = if (why == "no-permission") t("native.shareCamera") else t("errors.other", "message" to why); render() }
        }
    }

    /** A card read from a QR: the card alone or inside a link (`…#to=…`). */
    fun sendToCard(text: String) {
        val i = text.indexOf("to=")
        val c = if (i < 0) null else BleWire.decodeContact(text.substring(i).trim())
        if (c == null) { fail(ShareError("share-bad-card", "not a «Receive» card"), fatal = false); return }
        sendTo(c)
    }

    private fun sendTo(c: BleWire.Contact) {
        val s = session ?: return
        val sd = send ?: return
        status = "sending"; error = ""; render()
        scope.launch {
            try {
                withContext(Dispatchers.IO) {
                    val token = s.locate(c.publickey, APP, 8000) ?: throw ShareError("share-not-receiving", "the other device is not connected with «Receive» open")
                    s.sendSealedTo(token, sd.payload(), peerPubkey = c.publickey)
                }
                sentTo = c.nickname.ifEmpty { t("share.someone") }
                status = "sent"
                render()
            } catch (e: Exception) {
                android.util.Log.w("songbook", "share: send", e)
                fail(e, fatal = false)
            }
        }
    }

    // ---------- receive ----------

    private fun doAccept() {
        val p = offer ?: return
        accepting = true; render()
        scope.launch {
            try {
                val line = withContext(Dispatchers.IO) { accept(p) }
                activity.toast(line)
                offer = null
            } catch (e: Exception) {
                android.util.Log.w("songbook", "share: accept", e)
                activity.toast(t("errors.other", "message" to (e.message ?: e.toString())))
            }
            accepting = false
            render()
        }
    }

    private fun offerText(sh: Share.Payload): String {
        val nick = sh.nick.ifEmpty { t("share.someone") }
        val songs = if (sh.songs.size == 1) t("share.offerOne", "nick" to nick, "title" to ((sh.songs[0]["title"] as? kotlinx.serialization.json.JsonPrimitive)?.content ?: ""))
            else t("share.offer", "nick" to nick, "count" to sh.songs.size)
        return if (sh.lists.isNotEmpty()) "$songs ${t("share.offerLists", "count" to sh.lists.size)}" else songs
    }

    // ---------- the sheet ----------

    private fun render() {
        if (closed) return
        val a = activity
        body.removeAllViews()
        fun muted(text: String, top: Int = 8) = body.add(a.label(text, 14f, a.col(R.color.n_muted)), top = top)
        if (send != null) body.add(a.label(send.what, 16f, bold = true).apply { tag = "share-what" }, top = 4)
        if (status == "connecting") muted(t("share.connecting"))
        if (error.isNotEmpty()) body.add(a.label(error, 14f, a.col(R.color.n_danger)).apply { tag = "share-error" }, top = 10)
        if (send == null) renderReceive() else renderSend()
        body.add(a.pill(t("share.close")) { close() }.apply { tag = "share-close" }, top = 18, width = ViewGroup.LayoutParams.WRAP_CONTENT)
    }

    private fun renderReceive() {
        val a = activity
        val o = offer
        if (o != null) {
            body.add(a.card().apply {
                tag = "share-offer"
                add(a.label(offerText(o), 16f, bold = true))
                add(a.label(t("share.offerHint"), 13f, a.col(R.color.n_muted)), top = 6)
                add(LinearLayout(a).apply {
                    addView(a.pill(t("share.accept"), filled = true) { if (!accepting) doAccept() }.apply { tag = "share-accept"; alpha = if (accepting) 0.5f else 1f })
                    addView(a.pill(t("share.reject")) { offer = null; render() }.apply { tag = "share-reject" },
                        LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = a.px(8) })
                }, top = 12)
            }, top = 12)
            return
        }
        if (status == "connecting" || status == "error") return
        body.add(a.label(t("native.shareReceiveHint"), 14f, a.col(R.color.n_muted)), top = 6)
        val size = a.px(240)
        body.add(FrameLayout(a).apply {
            addView(ImageView(a).apply {
                tag = "share-qr"; contentDescription = card
                setImageBitmap(DotrinoQr.bitmap(card, size))
                setBackgroundColor(Color.WHITE); setPadding(a.px(12), a.px(12), a.px(12), a.px(12))
            }, FrameLayout.LayoutParams(size + a.px(24), size + a.px(24), Gravity.CENTER))
        }, top = 12)
        if (nearbyOff) body.add(a.label(t("native.shareNearbyOff"), 13f, a.col(R.color.n_muted)), top = 8)
        val p = progress
        body.add(a.label(if (p != null) t("share.receiving", "got" to p.first, "of" to p.second) else t("share.waiting"), 14f, a.col(R.color.n_muted)).apply {
            tag = "share-status"; gravity = Gravity.CENTER
        }, top = 10)
    }

    private fun renderSend() {
        val a = activity
        when (status) {
            "connecting" -> return
            "sending" -> { body.add(a.label(t("share.sending"), 15f).apply { tag = "share-status" }, top = 12); return }
            "sent" -> {
                body.add(a.label(t("share.sent", "nick" to sentTo), 15f, bold = true).apply { tag = "share-status" }, top = 12)
                body.add(a.pill(t("share.scanAgain")) { status = "ready"; sentTo = ""; render() }.apply { tag = "share-again" }, top = 12, width = ViewGroup.LayoutParams.WRAP_CONTENT)
                return
            }
        }
        if (status != "ready") return
        body.add(a.label(t("native.shareSendHint"), 14f, a.col(R.color.n_muted)), top = 8)
        body.add(a.label(t("native.shareNearby"), 15f, bold = true), top = 14)
        val list = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; tag = "share-nearby" }
        for (c in seen) list.add(LinearLayout(a).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(a.px(4), a.px(6), a.px(4), a.px(6))
            addView(a.label(c.nickname.ifEmpty { t("share.someone") }, 16f), LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(a.pill(t("native.shareSendTo"), filled = true) { sendTo(c) }.apply { tag = "share-to" })
        }, top = 4)
        body.add(list, top = 4)
        body.add(a.label(t(if (nearbyOff) "native.shareNearbyOff" else "native.shareSearching"), 13f, a.col(R.color.n_muted)).apply { tag = "share-searching" }, top = 6)
        body.add(a.pill(t("share.scan"), filled = true) { scan() }.apply { tag = "share-scan" }, top = 12, width = ViewGroup.LayoutParams.WRAP_CONTENT)
    }
}
