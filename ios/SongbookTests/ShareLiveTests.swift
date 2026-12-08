import CryptoKit
import DotrinoNative
import DotrinoNativeWebRTC
import XCTest
@testable import Songbook

/// «COMPARTIR CERCA» OVER THE REAL TRANSPORT (proxy.dotrino.com), with throwaway keys. Network:
/// they run only with `TEST_RUNNER_SONGBOOK_LIVE=1`.
///
/// - `testNativeToNative`: one session finds the other (`locate`) and sends it a share, sealed.
/// - `testSendToWeb`: sends to the card of a PWA with «Recibir» open (`TEST_RUNNER_SHARE_CARD`).
/// - `testReceiveFromWeb`: prints `SHARE_CARD=<card>` and waits for a PWA to send to it.
final class ShareLiveTests: XCTestCase {
    struct SoftKeys: DeviceKeys {
        let s = P256.Signing.PrivateKey()
        let e = P256.KeyAgreement.PrivateKey()
        var publickey: String { Crypto.jwk(raw: s.publicKey.rawRepresentation) }
        var encPub: String { Crypto.jwk(raw: e.publicKey.rawRepresentation) }
        func signBytes(_ bytes: Data) throws -> String { Crypto.b64(try s.signature(for: bytes).rawRepresentation) }
        func agree(_ peer: P256.KeyAgreement.PublicKey) throws -> Data {
            try e.sharedSecretFromKeyAgreement(with: peer).withUnsafeBytes { Data($0) }
        }
    }

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func live() throws {
        guard env["SONGBOOK_LIVE"] == "1" else { throw XCTSkip("network: run with TEST_RUNNER_SONGBOOK_LIVE=1") }
    }

    private var ladders: [DirectLadder] = []

    private func session(_ p: Profile) async throws -> SealedSession {
        let s = SealedSession(urls: ShareLink.proxies, profile: p, app: ShareLink.kind)
        let rtc = WebRTCDirect()
        rtc.onWarn = { print("rtc warn:", $0) }
        s.onWarn = { m, e in print("session warn:", m, e.map { "\($0)" } ?? "") }
        let ladder = DirectLadder(webrtc: rtc, bluetooth: nil)
        ladders.append(ladder)
        s.useDirect(ladder)
        s.start()
        let ok = await s.awaitOnline(timeout: 20)
        XCTAssertTrue(ok, "offline")
        return s
    }

    private func sample(_ n: Int, bodyBytes: Int = 40) -> [JSON] {
        (0..<n).map { i in
            ["id": .string("s\(i)"), "title": .string("Canción \(i)"), "artist": "Grupo",
             "body": .string(String(repeating: "C G Am F la la ", count: max(1, bodyBytes / 16))), "speed": 3, "transpose": 0]
        }
    }

    private func waitShare(_ s: SealedSession, timeout: TimeInterval) async -> JSON? {
        let got = AsyncStream<JSON>.makeStream()
        let off = s.onMessage { m in if let sh = Share.read(m.payload) { got.continuation.yield(sh) } }
        defer { off() }
        return await withTaskGroup(of: JSON?.self) { g in
            g.addTask { var it = got.stream.makeAsyncIterator(); return await it.next() }
            g.addTask { try? await Task.sleep(nanoseconds: UInt64(timeout * 1e9)); return nil }
            let r = await g.next() ?? nil
            g.cancelAll(); got.continuation.finish()
            return r
        }
    }

    func testNativeToNative() async throws {
        try live()
        let a = Profile.of(SoftKeys()), b = Profile.of(SoftKeys())
        let sa = try await session(a), sb = try await session(b)
        defer { sa.close(); sb.close() }
        let arriving = Task { await waitShare(sb, timeout: 30) }
        // Nobody with that key connected: nil, and nothing waits in any queue.
        let nobody = try await sa.locate(Profile.of(SoftKeys()).publickey, timeout: 4)
        XCTAssertNil(nobody)
        guard let token = try await sa.locate(b.publickey, timeout: 10) else { return XCTFail("locate did not find the receiver") }
        let msg = Share.build(nick: "Ana", songs: sample(3), lists: [SongList(id: "L", name: "Misa", order: ["s2", "s0"], created: 1, ts: 1)])
        try await sa.sendSealed(toToken: token, msg, peerPubkey: b.publickey)
        let got = await arriving.value
        XCTAssertEqual(got, Share.read(msg))
        let r = Share.merge(localSongs: [], localLists: [], incoming: got ?? .null, newId: { "x" }, now: 5)
        XCTAssertEqual(r.addSongs.count, 3)
        XCTAssertEqual(r.addLists.first?["order"], ["s2", "s0"])
    }

    /// The whole songbook is bigger than one part of the proxy (768 KB): it has to go direct.
    func testBigGoesDirect() async throws {
        try live()
        let a = Profile.of(SoftKeys()), b = Profile.of(SoftKeys())
        let sa = try await session(a), sb = try await session(b)
        defer { sa.close(); sb.close() }
        let arriving = Task { await waitShare(sb, timeout: 90) }
        guard let token = try await sa.locate(b.publickey, timeout: 10) else { return XCTFail("locate did not find the receiver") }
        // A small one first (by the proxy), and the direct channel opens underneath.
        try await sa.sendSealed(toToken: token, Share.build(nick: "Ana", songs: sample(1), lists: []), peerPubkey: b.publickey)
        _ = await arriving.value
        let deadline = Date().addingTimeInterval(30)
        while !ladders[0].isOpen(token) && Date() < deadline { try await Task.sleep(nanoseconds: 200_000_000) }
        print("direct open:", ladders[0].isOpen(token), ladders[0].route(token) ?? "-")
        let arriving2 = Task { await waitShare(sb, timeout: 90) }
        let msg = Share.build(nick: "Ana", songs: sample(400, bodyBytes: 3000), lists: [])
        XCTAssertGreaterThan(msg.text.utf8.count, 900_000)
        try await sa.sendSealed(toToken: token, msg, peerPubkey: b.publickey)
        let got = await arriving2.value
        XCTAssertEqual(got?["songs"]?.array?.count, 400)
    }

    func testSendToWeb() async throws {
        try live()
        guard let text = env["SHARE_CARD"], let who = ShareLink.readCard(text) else { throw XCTSkip("run with TEST_RUNNER_SHARE_CARD") }
        let a = Profile.of(SoftKeys())
        let sa = try await session(a)
        defer { sa.close() }
        guard let token = try await sa.locate(who.publickey, timeout: 10) else { return XCTFail("the PWA is not receiving") }
        let msg = Share.build(nick: "iPhone", songs: sample(2), lists: [SongList(id: "LW", name: "Desde iOS", order: ["s1", "s0"], created: 1, ts: 1)])
        try await sa.sendSealed(toToken: token, msg, peerPubkey: who.publickey)
        try await Task.sleep(nanoseconds: 3_000_000_000)
    }

    func testReceiveFromWeb() async throws {
        try live()
        guard env["SHARE_WAIT"] == "1" else { throw XCTSkip("run with TEST_RUNNER_SHARE_WAIT=1 and send from the PWA") }
        let b = Profile.of(SoftKeys())
        let sb = try await session(b)
        defer { sb.close() }
        let card = try BleWire.encodeContact(publickey: b.publickey, nickname: "iPhone")
        print("SHARE_CARD=\(card)")
        let got = await waitShare(sb, timeout: 120)
        XCTAssertNotNil(got, "nothing arrived from the PWA")
        print("SHARE_GOT=\(got?.text ?? "")")
    }
}
