import CoreBluetooth
import DotrinoNative
import DotrinoNativeBluetooth
import DotrinoNativeUI
import DotrinoNativeWebRTC
import SwiftUI

// «COMPARTIR CERCA» and «RECIBIR» (docs/compartir.md), the native pair of the PWA's Share.vue.
// RECEIVE shows your card as a QR and ANNOUNCES it nearby (Bluetooth and the local network, kind
// `songbook`); SEND lists who is announcing nearby, or scans their QR, and sends them what was
// chosen, SEALED. The connection to the transport is open only while this sheet is.

/// What «Compartir cerca» sends: one song, a list (or «★») or the whole songbook.
struct ShareScope: Equatable {
    enum Kind { case song, list, starred, all, selection }
    let kind: Kind
    let name: String
    let songs: [Song]
    let lists: [SongList]
}

/// What the sheet is open for.
enum ShareMode: Identifiable, Equatable {
    case receive
    case send(songId: String?)
    /// The songs ticked in the library (loose songs, no lists).
    case sendSongs([String])
    var id: String {
        switch self {
        case .receive: return "receive"
        case .send(let s): return "send:" + (s ?? "")
        case .sendSongs(let ids): return "songs:" + ids.joined(separator: ",")
        }
    }
}

/// ONE link to the transport while the sheet is open: a sealed session of the app `songbook`,
/// with the direct road (WebRTC, Bluetooth), and the nearby announcement or search.
@MainActor
final class ShareLink: ObservableObject {
    nonisolated static let proxies = ["wss://proxy.dotrino.com", "wss://proxy2.dotrino.com"]
    nonisolated static let kind = "songbook"

    /// `connecting` | `ready` | `sending` | `sent` | `error`
    @Published var status = "connecting"
    @Published var error: String?
    @Published var card: String?
    /// What arrived and waits for «Accept» / «Reject».
    @Published var offer: JSON?
    @Published var progress: (got: Int, of: Int)?
    @Published var people: [BleWire.Contact] = []
    @Published var nearbyOff = false
    @Published var sentTo = ""
    @Published var accepting = false
    /// Connected and identified: what can be sent from here on (a failed send leaves it on).
    @Published var online = false

    private var session: SealedSession?
    private var profile: Profile?
    private var offs: [() -> Void] = []
    private var stopAnnounce: (() -> Void)?
    private var search: Task<Void, Never>?
    private let bluetooth: BluetoothDirect

    init(bluetooth: BluetoothDirect) { self.bluetooth = bluetooth }

    func open(_ mode: ShareMode, profile: Profile?) async {
        guard let p = profile else { fail(SongbookError(description: "no profile", code: "share-no-identity")); return }
        self.profile = p
        await prepareBluetooth()
        let s = SealedSession(urls: Self.proxies, profile: p, app: Self.kind)
        s.useDirect(DirectLadder(webrtc: WebRTCDirect(), bluetooth: bluetooth))
        session = s
        if mode == .receive {
            offs.append(s.onMessage { [weak self] msg in
                guard let sh = Share.read(msg.payload) else { return }
                Task { @MainActor in self?.progress = nil; self?.offer = sh }
            })
            offs.append(s.onIncoming { [weak self] a in
                Task { @MainActor in self?.progress = (a.done || a.failed) ? nil : (a.got, a.of) }
            })
        }
        s.start()
        guard await s.awaitOnline(timeout: 15) else { fail(SongbookError(description: "offline", code: "share-offline")); return }
        let nearby = Nearby(bluetooth: bluetooth)
        if mode == .receive {
            do {
                let c = try BleWire.encodeContact(publickey: p.publickey, nickname: p.name ?? "")
                card = c
                do { stopAnnounce = try nearby.announce(kind: Self.kind, data: c) }
                catch { print("songbook: nearby announce:", error); nearbyOff = true }
            } catch { fail(error); return }
        } else {
            search = Task { [weak self] in
                while !Task.isCancelled {
                    _ = await nearby.discover(kind: Self.kind, timeout: 6) { data in
                        guard let c = BleWire.decodeContact(data), !Delegation.samePubkey(c.publickey, p.publickey) else { return }
                        Task { @MainActor in
                            guard let self, !self.people.contains(where: { Delegation.samePubkey($0.publickey, c.publickey) }) else { return }
                            self.people.append(c)
                        }
                    }
                }
            }
        }
        online = true
        status = "ready"
    }

    /// The first time, iOS asks for the Bluetooth permission: wait for the answer (up to 30 s).
    private func prepareBluetooth() async {
        if CBManager.authorization == .denied || CBManager.authorization == .restricted { return }
        bluetooth.start()
        for _ in 0..<300 {
            if bluetooth.available || CBManager.authorization == .denied { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    func close() {
        search?.cancel(); search = nil
        stopAnnounce?(); stopAnnounce = nil
        offs.forEach { $0() }; offs = []
        session?.close(); session = nil; online = false
        bluetooth.stop()
    }

    /// Sends `scope` to whoever has «Receive» open with this card. Found CONNECTED first (if they
    /// are not, nothing is left in any queue: it is said), and sent to their address, the only
    /// one that can go direct.
    func send(_ scope: ShareScope, to who: BleWire.Contact) async {
        guard let s = session, let p = profile else { return }
        status = "sending"; error = nil
        do {
            let msg = Share.build(nick: p.name ?? "", songs: scope.songs.map(Repo.entry), lists: scope.lists)
            guard let token = try await s.locate(who.publickey, timeout: 8) else {
                throw SongbookError(description: "not receiving", code: "share-not-receiving")
            }
            try await s.sendSealed(toToken: token, msg, peerPubkey: who.publickey)
            sentTo = who.nickname
            status = "sent"
        } catch { print("songbook: share send:", error); fail(error) }
    }

    /// The card read from a QR (alone, or inside a link `…#to=…`).
    nonisolated static func readCard(_ text: String) -> BleWire.Contact? {
        guard let r = text.range(of: "to=") else { return nil }
        return BleWire.decodeContact(String(text[r.lowerBound...]))
    }

    func fail(_ e: Error) {
        status = "error"
        switch errorCode(e) {
        case "share-offline"?: error = t("native.shareOffline")
        case let c? where c.hasPrefix("share-") && I18n.has("share.errors.\(c)"): error = t("share.errors.\(c)")
        default: error = errorText(e)
        }
    }
}

struct ShareSheet: View {
    @EnvironmentObject var m: AppModel
    let mode: ShareMode
    @StateObject private var link: ShareLink
    @Environment(\.dismiss) private var dismiss
    @State private var scanning = false

    init(mode: ShareMode, bluetooth: BluetoothDirect) {
        self.mode = mode
        _link = StateObject(wrappedValue: ShareLink(bluetooth: bluetooth))
    }

    private var scope: ShareScope? {
        if case .send(let songId) = mode { return m.shareScope(songId) }
        if case .sendSongs(let ids) = mode { return m.shareScope(songIds: ids) }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if mode == .receive { receive } else { send }
                    if link.status == "error", let e = link.error {
                        Text(e).font(.subheadline).foregroundColor(.red).accessibilityIdentifier("share-error")
                    }
                }.padding(20)
            }
            .background(Palette.bg.ignoresSafeArea())
            .navigationTitle(t(mode == .receive ? "share.receiveTitle" : "share.sendTitle")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(t("share.close")) { dismiss() }.accessibilityIdentifier("share-close") } }
        }
        .task { await link.open(mode, profile: m.profile) }
        .onDisappear { link.close() }
        .fullScreenCover(isPresented: $scanning) {
            ZStack(alignment: .bottom) {
                DotrinoQRScanner(onResult: { text in scanning = false; scanned(text) },
                                 onError: { _ in scanning = false; link.status = "error"; link.error = t("native.shareCamera") }).ignoresSafeArea()
                Button(t("share.close")) { scanning = false }.buttonStyle(Pill()).padding(.bottom, 40)
            }
        }
    }

    private func status(_ key: String, id: String? = nil) -> some View {
        Text(key).font(.subheadline).foregroundColor(Palette.muted).frame(maxWidth: .infinity)
            .accessibilityIdentifier(id ?? "share-status")
    }

    @ViewBuilder private var receive: some View {
        Text(t("native.shareReceiveHint")).font(.subheadline).foregroundColor(Palette.muted)
        if let c = link.card {
            DotrinoQRView(c, size: 220).frame(maxWidth: .infinity).accessibilityIdentifier("share-card").accessibilityValue(c)
        }
        if link.nearbyOff { Text(t("native.shareNearbyOff")).font(.footnote).foregroundColor(Palette.muted) }
        if link.status == "connecting" { status(t("share.connecting")) }
        else if link.status == "ready", link.offer == nil {
            status(link.progress.map { t("share.receiving", ["got": $0.got, "of": $0.of]) } ?? t("share.waiting"), id: "share-waiting")
        }
        if let offer = link.offer {
            VStack(alignment: .leading, spacing: 8) {
                Text(offerText(offer)).foregroundColor(Palette.text).accessibilityIdentifier("share-offer-text")
                Text(t("share.offerHint")).font(.footnote).foregroundColor(Palette.muted)
                HStack {
                    Spacer()
                    Button(t("share.reject")) { link.offer = nil }.buttonStyle(Pill()).disabled(link.accepting).accessibilityIdentifier("share-reject")
                    Button(t("share.accept")) { accept(offer) }.buttonStyle(Pill(filled: true)).disabled(link.accepting).accessibilityIdentifier("share-accept")
                }
            }
            .padding(12).background(RoundedRectangle(cornerRadius: 14).fill(Palette.accentSoft))
            .accessibilityElement(children: .contain).accessibilityIdentifier("share-offer")
        }
    }

    @ViewBuilder private var send: some View {
        if let s = scope { Text(what(s)).foregroundColor(Palette.text).accessibilityIdentifier("share-what") }
        Text(t("native.shareSendHint")).font(.subheadline).foregroundColor(Palette.muted)
        switch link.status {
        case "connecting": status(t("share.connecting"))
        case "sending": status(t("share.sending"), id: "share-sending")
        case "sent": Text(t("share.sent", ["nick": link.sentTo.isEmpty ? t("share.someone") : link.sentTo]))
            .font(.subheadline.bold()).foregroundColor(Palette.accent).frame(maxWidth: .infinity).accessibilityIdentifier("share-sent")
        default: EmptyView()
        }
        Text(t("native.shareNearby")).font(.footnote.bold()).foregroundColor(Palette.muted).padding(.top, 4)
        if link.people.isEmpty {
            if link.status != "connecting" { status(t("native.shareSearching"), id: "share-searching") }
        } else {
            ForEach(link.people, id: \.publickey) { p in
                HStack {
                    Text(p.nickname.isEmpty ? t("share.someone") : p.nickname).foregroundColor(Palette.text)
                    Spacer()
                    Button(t("native.shareSendTo")) { go(p) }.buttonStyle(Pill(filled: true, small: true))
                        .disabled(!canSend).accessibilityIdentifier("share-to")
                }
                .padding(10).background(RoundedRectangle(cornerRadius: 12).fill(Palette.card))
            }
        }
        Button(t(link.status == "sent" ? "share.scanAgain" : "share.scan")) { scanning = true }
            .buttonStyle(Pill()).frame(maxWidth: .infinity).disabled(!canSend).accessibilityIdentifier("share-scan")
    }

    private var canSend: Bool {
        link.online && link.status != "sending" && !(scope?.songs.isEmpty ?? true)
    }

    private func scanned(_ text: String) {
        guard let who = ShareLink.readCard(text) else { link.fail(SongbookError(description: "bad card", code: "share-bad-card")); return }
        go(who)
    }

    private func go(_ who: BleWire.Contact) {
        guard let s = scope else { return }
        Task { await link.send(s, to: who) }
    }

    private func accept(_ offer: JSON) {
        link.accepting = true
        defer { link.accepting = false }
        do {
            let r = try m.acceptShare(offer)
            m.say(t("share.merged", ["added": r.added, "skipped": r.skipped]))
            link.offer = nil
        } catch { m.say(errorText(error)) }
    }

    private func offerText(_ sh: JSON) -> String {
        let songs = sh["songs"]?.array ?? []
        let nickRaw = sh["nick"]?.string ?? ""
        let nick = nickRaw.isEmpty ? t("share.someone") : nickRaw
        let main = songs.count == 1
            ? t("share.offerOne", ["nick": nick, "title": songs[0]["title"]?.string ?? ""])
            : t("share.offer", ["nick": nick, "count": songs.count])
        let lists = sh["lists"]?.array?.count ?? 0
        return lists > 0 ? main + " " + t("share.offerLists", ["count": lists]) : main
    }

    private func what(_ s: ShareScope) -> String {
        switch s.kind {
        case .song: return t("share.whatSong", ["title": s.name])
        case .list: return t("share.whatList", ["name": s.name, "count": s.songs.count])
        case .starred: return t("share.whatStarred", ["count": s.songs.count])
        case .all: return t("share.whatAll", ["count": s.songs.count])
        case .selection: return t("share.whatSelection", ["count": s.songs.count])
        }
    }
}
