import WebKit
import XCTest
@testable import Songbook

/// The song sites inside the app show ONLY the song (SiteFilter, CONVENCIONES §16.5). Live: it loads
/// the real pages, so it needs the network. App Store rejected 0.1.13 (2.5.19) for payment content.
@MainActor
final class SiteFilterLiveTests: XCTestCase {
    static let pages = [
        "https://tabs.ultimate-guitar.com/tab/oasis/wonderwall-chords-27596",
        "https://www.cifraclub.com.br/oasis/wonderwall/",
        "https://acordes.lacuerda.net/bon_jovi/hotel_california.shtml",
    ]
    /// Words of an offer in en, es, pt: none may be on screen.
    static let offer = try! NSRegularExpression(pattern: #"\bpro\+|\bpremium\b|upgrade|try now|free trial|special offer|\bsale\b|% ?off|seja pro|assin|suscr|subscri|oferta|desconto|descuento|prueba gratis|sin anuncios|sem an[uú]ncios"#, options: [.caseInsensitive])

    private var window: UIWindow?

    private func js(_ web: WKWebView, _ code: String) async -> Any? {
        await withCheckedContinuation { c in web.evaluateJavaScript(code) { r, _ in c.resume(returning: r) } }
    }

    func testOnlyTheSongIsShown() async throws {
        for page in Self.pages {
            let url = URL(string: page)!
            let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
            let w = UIWindow(frame: web.frame); w.addSubview(web); w.makeKeyAndVisible(); window = w
            let ok = await withCheckedContinuation { c in SiteFilter.install(into: web, host: url.host!) { c.resume(returning: $0) } }
            XCTAssertTrue(ok, "filter compiles for \(page)")
            web.load(URLRequest(url: url))

            var shown = ""
            for _ in 0..<60 {
                try await Task.sleep(nanoseconds: 500_000_000)
                shown = await js(web, "(document.getElementById('sb-song')||{}).innerText||''") as? String ?? ""
                if shown.count > 300 { break }
            }
            XCTAssertGreaterThan(shown.count, 300, "the song is shown for \(page)")
            let range = NSRange(shown.startIndex..., in: shown)
            XCTAssertNil(Self.offer.firstMatch(in: shown, range: range).map { (shown as NSString).substring(with: $0.range) }, "no offer on screen for \(page)")

            let bodyShown = await js(web, "getComputedStyle(document.body).display") as? String
            XCTAssertEqual(bodyShown, "none", "the site's page is not shown for \(page)")

            let site = SiteFilter.site(of: url.host!)
            let hosts = await js(web, "[...new Set(performance.getEntriesByType('resource').map(function(r){return new URL(r.name).host}))].join(' ')") as? String ?? ""
            for h in hosts.split(separator: " ") {
                XCTAssertTrue(h == site || h.hasSuffix("." + site), "only \(site) loads, not \(h) (\(page))")
            }

            let html = await js(web, SiteFilter.originalHTML) as? String ?? ""
            let song = Sources.parseAnyPage(html, web.url?.absoluteString ?? page)
            XCTAssertFalse(song?.body.isEmpty ?? true, "«Bring this song» still reads the song from \(page)")
            print("site filter: \(page) shown=\(shown.count) chars, hosts=\(hosts)")
        }
    }

    func testSiteOfHost() {
        XCTAssertEqual(SiteFilter.site(of: "tabs.ultimate-guitar.com"), "ultimate-guitar.com")
        XCTAssertEqual(SiteFilter.site(of: "www.cifraclub.com.br"), "cifraclub.com.br")
        XCTAssertEqual(SiteFilter.site(of: "acordes.lacuerda.net"), "lacuerda.net")
    }
}
