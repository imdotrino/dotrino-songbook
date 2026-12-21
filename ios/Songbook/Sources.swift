import Foundation

// Searching other sites and turning their page into chord text: the SAME sources and rules as
// the PWA's src/lib/sources.js. On the phone there is no extension: the app downloads the page
// itself, straight from the site, and nothing goes through a Dotrino server. There is no
// DOMParser either, so the HTML is read with plain string rules.

struct Hit: Identifiable, Equatable {
    var id: String { url }
    let source: String
    let title: String
    let artist: String
    let url: String
    var detail: String = ""
}

struct Fetched: Equatable {
    var title: String
    var artist: String
    var body: String
    var key: String?
    var url: String
}

struct Source {
    let id: String
    let name: String
    /// The site and its subdomains (Ultimate Guitar sends to es., de., …).
    let domains: [String]
    let searchUrl: (String) -> String
    /// Throws when a site's page no longer has what the links are built from.
    let parseSearch: (String) throws -> [Hit]
    let parseSong: (String, String) -> Fetched?
}

/// The few HTML rules the sources need.
enum Html {
    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
        "aacute": "á", "eacute": "é", "iacute": "í", "oacute": "ó", "uacute": "ú", "ntilde": "ñ", "uuml": "ü",
        "Aacute": "Á", "Eacute": "É", "Iacute": "Í", "Oacute": "Ó", "Uacute": "Ú", "Ntilde": "Ñ", "Uuml": "Ü",
        "agrave": "à", "egrave": "è", "ograve": "ò", "acirc": "â", "ecirc": "ê", "ocirc": "ô", "atilde": "ã", "otilde": "õ",
        "ccedil": "ç", "Ccedil": "Ç", "Atilde": "Ã", "Otilde": "Õ", "iexcl": "¡", "iquest": "¿", "laquo": "«", "raquo": "»",
        "hellip": "…", "ndash": "–", "mdash": "—", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "ordm": "º", "ordf": "ª",
        "middot": "·", "copy": "©", "reg": "®", "deg": "°", "sharp": "♯", "flat": "♭",
    ]
    private static let entity = Re("&(#[0-9]+|#[xX][0-9a-fA-F]+|[A-Za-z][A-Za-z0-9]*);")

    static func decode(_ s: String) -> String {
        entity.replace(s) { g in
            let e = g[1] ?? ""
            if e.hasPrefix("#x") || e.hasPrefix("#X") {
                if let v = UInt32(e.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { return String(Character(u)) }
            } else if e.hasPrefix("#") {
                if let v = UInt32(e.dropFirst()), let u = Unicode.Scalar(v) { return String(Character(u)) }
            } else if let n = named[e] { return n }
            return g[0] ?? ""
        }
    }

    private static let br = Re("<br\\s*/?>", [.caseInsensitive])
    private static let tag = Re("<[^>]*>")
    private static let blocks = Re("</(p|div|li|tr|h[1-6]|pre|section|article|table)>", [.caseInsensitive])
    private static let scripts = Re("<(script|style|noscript|template)\\b[^>]*>.*?</\\1>", [.caseInsensitive, .dotMatchesLineSeparators])

    /// Text of a fragment, like `textContent` (tags out, entities decoded).
    static func text(_ html: String) -> String { decode(tag.replace(html, "")) }

    /// The visible text of a page, roughly `innerText`: blocks end lines.
    static func innerText(_ html: String) -> String {
        var s = scripts.replace(html, "")
        s = br.replace(s, "\n")
        s = blocks.replace(s, "\n")
        return text(s)
    }

    /// The inner HTML of every element `<name …>…</name>` whose opening tag matches `attr`
    /// (a regex over the attributes), in order. Nested elements of the same name are not
    /// expected here (pre, h1, a, li).
    static func elements(_ html: String, _ name: String, attr: String? = nil) -> [String] {
        let re = Re("<\(name)\\b([^>]*)>(.*?)</\(name)\\s*>", [.caseInsensitive, .dotMatchesLineSeparators])
        let ns = html as NSString
        let attrRe = attr.map { Re($0, [.caseInsensitive]) }
        return re.matches(html).compactMap { m in
            let attrs = ns.substring(with: m.range(at: 1))
            if let attrRe, !attrRe.test(attrs) { return nil }
            return ns.substring(with: m.range(at: 2))
        }
    }

    /// The HTML that follows the opening tag whose attributes match `attr` (to search inside a region).
    static func after(_ html: String, attr: String) -> String? {
        guard let m = Re("<[a-z0-9]+\\b[^>]*\(attr)[^>]*>", [.caseInsensitive]).firstMatch(html) else { return nil }
        return html.jsSlice(m.range.location + m.range.length)
    }

    /// An attribute's value in the first tag whose attributes match `attr`.
    static func attribute(_ html: String, tagAttr: String, _ name: String) -> String? {
        let ns = html as NSString
        for m in Re("<[a-z0-9]+\\b([^>]*)>", [.caseInsensitive]).matches(html) {
            let attrs = ns.substring(with: m.range(at: 1))
            guard Re(tagAttr, [.caseInsensitive]).test(attrs) else { continue }
            if let v = Re("\\b\(name)\\s*=\\s*\"([^\"]*)\"", [.caseInsensitive]).exec(attrs)?[1] { return decode(v) }
            if let v = Re("\\b\(name)\\s*=\\s*'([^']*)'", [.caseInsensitive]).exec(attrs)?[1] { return decode(v) }
            return nil
        }
        return nil
    }

    static func cls(_ c: String) -> String { "class\\s*=\\s*[\"']?[^\"'>]*\\b\(c)\\b" }
    /// `id=x` with or without quotes: LaCuerda writes `id=s_main`.
    static func id(_ i: String) -> String { "\\bid\\s*=\\s*[\"']?\(i)(?=[\"'\\s>/])" }
}

enum Sources {
    static func json(_ text: String) -> Any? { try? JSONSerialization.jsonObject(with: Data(text.utf8)) }
    static func dict(_ a: Any?, _ path: String...) -> Any? {
        var cur = a
        for k in path { cur = (cur as? [String: Any])?[k] }
        return cur
    }
    static func str(_ a: Any?) -> String {
        switch a {
        case let s as String: return s
        case let n as NSNumber: return n.stringValue
        default: return ""
        }
    }

    /// Text of a <pre>: the chords come in <b>, <a>, <span>; the breaks in <br> or \n.
    static func preText(_ inner: String) -> String {
        let s = Re("<br\\s*/?>", [.caseInsensitive]).replace(inner, "\n")
        let t = SongText.normalize(Html.text(s))
        return Re("\\n{3,}").replace(t, "\n\n").jsTrim
    }

    static func ugStore(_ html: String) -> Any? {
        guard let raw = Html.attribute(html, tagAttr: Html.cls("js-store"), "data-content") else { return nil }
        return json(raw)
    }

    static let ultimateGuitar = Source(
        id: "ug", name: "Ultimate Guitar", domains: ["ultimate-guitar.com"],
        searchUrl: { "https://www.ultimate-guitar.com/search.php?search_type=title&value=\(enc($0))" },
        parseSearch: { html in
            let results = dict(ugStore(html), "store", "page", "data", "results") as? [[String: Any]] ?? []
            return results.compactMap { r in
                let type = str(r["type"])
                guard type.range(of: "chords", options: .caseInsensitive) != nil, let url = r["tab_url"] as? String, url.contains("/tab/") else { return nil }
                var detail: [String] = [type]
                let v = str(r["version"]); if !v.isEmpty && v != "0" { detail.append("v" + v) }
                if let rating = r["rating"] as? NSNumber, rating.doubleValue != 0 { detail.append(String(format: "%.1f ★", rating.doubleValue)) }
                let votes = str(r["votes"]); if !votes.isEmpty && votes != "0" { detail.append(votes) }
                return Hit(source: "ug", title: str(r["song_name"]), artist: str(r["artist_name"]), url: url,
                           detail: detail.filter { !$0.isEmpty }.joined(separator: " · "))
            }
        },
        parseSong: { html, url in
            let data = dict(ugStore(html), "store", "page", "data")
            guard let content = dict(data, "tab_view", "wiki_tab", "content") as? String else { return nil }
            let key = str(dict(data, "tab", "tonality_name"))
            return Fetched(title: str(dict(data, "tab", "song_name")), artist: str(dict(data, "tab", "artist_name")),
                           body: SongText.normalize(Importers.stripUgTags(content)).jsTrim, key: key.isEmpty ? nil : key, url: url)
        })

    /// Cifra Club searches with a separate service that answers JSONP: «suggest_callback({...})».
    static func unwrapJsonp(_ text: String) -> Any? {
        let ns = text as NSString
        let a = ns.range(of: "(").location, b = ns.range(of: ")", options: .backwards).location
        let body = a != NSNotFound && b != NSNotFound && b > a ? ns.substring(with: NSRange(location: a + 1, length: b - a - 1)) : text
        return json(body)
    }

    static let cifraClub = Source(
        id: "cifraclub", name: "Cifra Club", domains: ["cifraclub.com", "cifraclub.com.br", "solr.sscdn.co"],
        searchUrl: { "https://solr.sscdn.co/cc/h2/?q=\(enc($0))&limit=20" },
        parseSearch: { text in
            let docs = dict(unwrapJsonp(text), "response", "docs") as? [[String: Any]] ?? []
            return docs.compactMap { x in
                guard str(x["t"]) == "2", !str(x["d"]).isEmpty, !str(x["u"]).isEmpty else { return nil }
                let title = str(x["m"]).isEmpty ? str(x["txt"]) : str(x["m"])
                let artist = str(x["a"]).isEmpty ? str(x["art"]) : str(x["a"])
                return Hit(source: "cifraclub", title: title, artist: artist, url: "https://www.cifraclub.com/\(str(x["d"]))/\(str(x["u"]))/")
            }
        },
        parseSong: { html, url in
            let region = Html.after(html, attr: Html.cls("cifra_cnt")) ?? Html.after(html, attr: Html.cls("cifra")) ?? html
            guard let pre = Html.elements(region, "pre").first ?? Html.elements(html, "pre").first else { return nil }
            // The new page (2026) gives song and artist in its JSON-LD; the old one, in h1.t1 and h2.t3.
            let rec = ccRecording(html)
            let title = rec?.title ?? Html.elements(html, "h1", attr: Html.cls("t1")).first.map { Html.text($0).jsTrim } ?? ""
            let artist = rec?.artist ?? Html.elements(html, "h2", attr: Html.cls("t3")).first.map { Html.text($0).jsTrim } ?? ""
            let key = Html.elements(html, "button", attr: "data-anchor\\s*=\\s*[\"']--chord-tone[\"']").first.map { Html.text($0).jsTrim }
                ?? Html.after(html, attr: Html.id("cifra_tom")).flatMap { Html.elements($0, "a").first }.map { Html.text($0).jsTrim }
            return Fetched(title: title, artist: artist, body: preText(pre), key: key?.isEmpty == false ? key : nil, url: url)
        })

    /// Song and artist from Cifra Club's MusicRecording JSON-LD («Artist - Song» in name).
    static func ccRecording(_ html: String) -> (title: String, artist: String)? {
        let re = Re("<script[^>]*type\\s*=\\s*[\"']application/ld\\+json[\"'][^>]*>(.*?)</script>", [.caseInsensitive, .dotMatchesLineSeparators])
        let ns = html as NSString
        for m in re.matches(html) {
            guard let raw = re.groups(m, ns)[1], let data = json(raw) as? [String: Any] else { continue }
            let types = (data["@type"] as? [Any])?.map { str($0) } ?? [str(data["@type"])]
            if !types.contains("MusicRecording") { continue }
            let artist = str(dict(data, "byArtist", "name")).jsTrim
            var title = str(data["name"]).jsTrim
            if !artist.isEmpty && title.hasPrefix(artist + " - ") { title = String(title.dropFirst(artist.count + 3)).jsTrim }
            if !title.isEmpty { return (title, artist) }
        }
        return nil
    }

    /// How LaCuerda writes each song of a results page in its URL (`lcSongSlugs` in the PWA). The link
    /// is not in the HTML: a script of the page builds it from `fns` (the file names) and `lOpen`, which
    /// reads `fns[n]` or `fns[NMAX-n]` depending on the page. It cannot come from the title: «Telarañas»
    /// is `telaranias`. Nil if the page does not bring those data.
    static func lcSongSlugs(_ html: String) -> ((Int) -> String?)? {
        guard let list = Re("var fns=\\[([^\\]]*)\\]").exec(html)?[1],
              let max = Re("var NMAX=(\\d+)").exec(html)?[1].flatMap({ Int($0) }),
              let open = Re("function lOpen\\(n,v\\)\\s*\\{[^}]*fns\\[(NMAX-)?n\\]").exec(html) else { return nil }
        let ns = list as NSString
        let fns = Re("'([^']*)'").matches(list).map { ns.substring(with: $0.range(at: 1)) }
        let at = { (i: Int) -> String? in fns.indices.contains(i) ? fns[i] : nil }
        return open[1] != nil ? { n in at(max - n) } : { n in at(n) }
    }

    private static let liRow = Re("<li\\b([^>]*)>(.*?)</li\\s*>", [.caseInsensitive, .dotMatchesLineSeparators])
    private static func rowNumber(_ attrs: String) -> Int? {
        Re("\\bid\\s*=\\s*[\"']?r(\\d+)", [.caseInsensitive]).exec(attrs)?[1].flatMap { Int($0) }
    }

    static let laCuerda = Source(
        id: "lacuerda", name: "LaCuerda", domains: ["lacuerda.net"],
        searchUrl: { "https://acordes.lacuerda.net/busca.php?exp=\(enc($0))" },
        parseSearch: { html in
            var out: [Hit] = []
            if let main = Html.after(html, attr: Html.id("s_main")), !Html.elements(main, "tr").isEmpty {
                guard let slugOf = lcSongSlugs(html) else {
                    throw FetchError(description: "LaCuerda: results without fns/lOpen", code: "lacuerda-format")
                }
                for row in Html.elements(main, "tr") {
                    let ns = row as NSString
                    guard let m = Re("<a\\b[^>]*href\\s*=\\s*[\"'](/[^\"']*)[\"'][^>]*>(.*?)</a>", [.caseInsensitive, .dotMatchesLineSeparators]).firstMatch(row) else { continue }
                    let href = ns.substring(with: m.range(at: 1))
                    let artist = Html.text(ns.substring(with: m.range(at: 2))).jsTrim
                    for li in liRow.matches(row) {
                        guard let n = rowNumber(ns.substring(with: li.range(at: 1))) else { continue }
                        let title = Html.text(ns.substring(with: li.range(at: 2))).jsTrim
                        guard !title.isEmpty, let slug = slugOf(n) else { continue }
                        out.append(Hit(source: "lacuerda", title: title, artist: artist, url: "https://acordes.lacuerda.net\(href)\(slug).shtml"))
                    }
                }
                return out
            }
            // Searching an artist redirects to their page: there the links are in the HTML, relative
            // to the page (its <link rel="canonical">).
            let base = Html.attribute(html, tagAttr: "\\brel\\s*=\\s*[\"']?canonical", "href") ?? ""
            guard Re("^https://acordes\\.lacuerda\\.net/[^/]+/$").test(base) else { return out }
            let h1 = Html.after(html, attr: Html.cls("a_tit")).flatMap { Html.elements($0, "h1").first }.map { Html.text($0) } ?? ""
            let artist = Re("acordes de (.+?)\\s*\\(", [.caseInsensitive]).exec(h1)?[1]?.jsTrim ?? ""
            let list = Html.after(html, attr: Html.id("b_main")) ?? ""
            let ns = list as NSString
            var byId: [Int: Hit] = [:]
            for li in liRow.matches(list) {
                guard let n = rowNumber(ns.substring(with: li.range(at: 1))) else { continue }
                let inner = ns.substring(with: li.range(at: 2))
                guard let href = Html.attribute(inner, tagAttr: "\\bhref\\s*=", "href"), Re("^[a-z0-9_]+$").test(href) else { continue }
                let title = Html.text(Re("<em\\b[^>]*>.*?</em>", [.caseInsensitive, .dotMatchesLineSeparators]).replace(inner, "")).jsTrim
                if !title.isEmpty { byId[n] = Hit(source: "lacuerda", title: title, artist: artist, url: "\(base)\(href).shtml") }
            }
            // The most played first (`popOrder`, the list behind the page's «Popularidad» button).
            let pop = (Re("popOrder\\s*=\\s*\\[([\\d,\\s]*)\\]").exec(html)?[1] ?? "").split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            for n in pop { if let h = byId.removeValue(forKey: n) { out.append(h) } }
            out.append(contentsOf: byId.keys.sorted().compactMap { byId[$0] })
            return out
        },
        parseSong: { html, url in
            let region = Html.after(html, attr: Html.id("t_body")) ?? html
            guard let pre = Html.elements(region, "pre").first ?? Html.elements(html, "pre").first else { return nil }
            let h1 = Html.elements(html, "h1").first.map { Html.text($0) } ?? Html.elements(html, "title").first.map { Html.text($0) } ?? ""
            let name = Importers.splitName(h1)
            let head = Html.after(html, attr: Html.id("tH1"))
            let title = (head.flatMap { Html.elements($0, "h1").first } ?? Html.elements(html, "h1").first).map { Html.text($0).jsTrim } ?? ""
            let artistA = (head.flatMap { Html.elements($0, "h2").first } ?? Html.elements(html, "h2").first).flatMap { Html.elements($0, "a").first }
            let artist = artistA.map { Html.text($0).jsTrim } ?? ""
            return Fetched(title: title.isEmpty ? name.title : title, artist: artist.isEmpty ? name.artist : artist, body: preText(pre), url: url)
        })

    static let all = [cifraClub, ultimateGuitar, laCuerda]

    static func enc(_ q: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.!~*'()")
        return q.addingPercentEncoding(withAllowedCharacters: allowed) ?? q
    }

    static func source(forUrl url: String) -> Source? {
        guard let host = URL(string: url)?.host else { return nil }
        return all.first { src in src.domains.contains { host == $0 || host.hasSuffix("." + $0) } }
    }

    /// Any page: the block with the most chord lines. First the <pre>s; else the page's text.
    static func parseAnyPage(_ html: String, _ url: String) -> Fetched? {
        if let known = source(forUrl: url), let r = known.parseSong(html, url), !r.body.isEmpty { return r }
        let og = Html.attribute(html, tagAttr: "property\\s*=\\s*[\"']og:title[\"']", "content")
        let titleText = og ?? Html.elements(html, "h1").first.map { Html.text($0) } ?? Html.elements(html, "title").first.map { Html.text($0) } ?? ""
        let name = Importers.splitName(Re("\\s*[|·].*$").replace(titleText, ""))
        var best = "", bestScore = 0
        for pre in Html.elements(html, "pre") {
            let text = preText(pre)
            let score = text.jsSplit("\n").filter(SongText.isChordLine).count
            if score > bestScore { best = text; bestScore = score }
        }
        if bestScore < 2 {
            let body = Html.elements(html, "body").first ?? html
            let lines = SongText.normalize(Html.innerText(body)).jsSplit("\n")
            if let first = lines.firstIndex(where: SongText.isChordLine), let last = lines.lastIndex(where: SongText.isChordLine), last > first {
                let block = lines[first..<min(lines.count, last + 2)].joined(separator: "\n")
                let score = block.jsSplit("\n").filter(SongText.isChordLine).count
                if score > bestScore { best = block.jsTrim; bestScore = score }
            }
        }
        if bestScore < 2 { return nil }
        return Fetched(title: name.title, artist: name.artist, body: best, url: url)
    }

    struct FetchError: Error, CustomStringConvertible { let description: String; let code: String; var status: Int? = nil }

    /// Downloads a page as a browser would, without cookies, up to 3 MB.
    static func fetch(_ url: String) async throws -> (text: String, url: String) {
        guard let u = URL(string: url), u.scheme == "https" || u.scheme == "http" else { throw FetchError(description: "bad url \(url)", code: "network") }
        var req = URLRequest(url: u, timeoutInterval: 20)
        req.httpShouldHandleCookies = false
        // The desktop page: Ultimate Guitar only puts its data in it, and it is the one the PWA reads.
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        req.setValue("es,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        req.setValue("text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: req) }
        catch { throw FetchError(description: "\(error.localizedDescription)", code: "network") }
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            throw FetchError(description: "HTTP \(h.statusCode) from \(u.host ?? url)", code: "http", status: h.statusCode)
        }
        if data.count > 3_000_000 { throw FetchError(description: "page too large", code: "http") }
        return (String(decoding: data, as: UTF8.self), resp.url?.absoluteString ?? url)
    }

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieAcceptPolicy = .never
        c.urlCache = nil
        return URLSession(configuration: c)
    }()
}
