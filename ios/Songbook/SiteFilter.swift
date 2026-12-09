import WebKit

/// What a song site shows inside the app (`SitePage`): ONLY the song. An iOS app shows nothing that
/// sells (CONVENCIONES §16.5), and these sites put their plans, sales and ads around the chords. So it is
/// a white list, not a list of things to hide:
/// - network: only the song's site loads (its domain and subdomains); everything else is blocked;
/// - screen: the site's page is never shown. The app shows a copy of its title (`h1`) and of the song
///   (the largest `pre`, the same on Ultimate Guitar, Cifra Club and LaCuerda), and nothing else.
/// «Bring this song» reads the site's own HTML (`originalHTML`), so what is imported does not change.
enum SiteFilter {
    /// The site a page belongs to: `tabs.ultimate-guitar.com` → `ultimate-guitar.com`,
    /// `www.cifraclub.com.br` → `cifraclub.com.br`.
    static func site(of host: String) -> String {
        let labels = host.lowercased().split(separator: ".")
        let keep = host.hasSuffix(".com.br") || host.hasSuffix(".com.ar") || host.hasSuffix(".com.mx") ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }

    static func rules(site: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: site).replacingOccurrences(of: "\\", with: "\\\\")
        return """
        [
          {"trigger": {"url-filter": ".*"}, "action": {"type": "block"}},
          {"trigger": {"url-filter": "^https://([^/]*\\\\.)?\(escaped)/"}, "action": {"type": "ignore-previous-rules"}}
        ]
        """
    }

    static let script = """
    (function () {
      var css = 'body { display: none !important; }' +
        '#sb-song { display: block !important; padding: 16px; font: 16px -apple-system, sans-serif; color: #1b1b1b; background: #fff; min-height: 100vh; }' +
        '#sb-song h1 { font-size: 22px; margin: 0 0 12px; }' +
        '#sb-song pre { font: 14px ui-monospace, Menlo, monospace; white-space: pre-wrap; margin: 0; }' +
        '#sb-song pre * { font: inherit !important; }' +
        '#sb-song p { color: #666; }';
      var style = document.createElement('style');
      style.textContent = css;
      document.documentElement.appendChild(style);
      var box = document.createElement('div');
      box.id = 'sb-song';
      box.innerHTML = '<p>…</p>';
      document.documentElement.appendChild(box);

      function song() {
        var best = null;
        document.body && document.body.querySelectorAll('pre').forEach(function (p) {
          if (!best || p.innerText.length > best.innerText.length) best = p;
        });
        return best && best.innerText.trim().length > 20 ? best : null;
      }
      var shown = '';
      function draw() {
        var p = song();
        if (!p) return;
        var h = document.body.querySelector('h1');
        var text = (h ? h.innerText : '') + '\\n' + p.innerText;
        if (text === shown) return;
        shown = text;
        box.innerHTML = '';
        if (h) { var t = document.createElement('h1'); t.textContent = h.innerText.trim(); box.appendChild(t); }
        var pre = document.createElement('pre');
        pre.textContent = p.innerText;
        box.appendChild(pre);
      }
      var pending = false;
      new MutationObserver(function () {
        if (pending) return; pending = true;
        setTimeout(function () { pending = false; draw(); }, 150);
      }).observe(document.documentElement, { childList: true, subtree: true, characterData: true });
      document.addEventListener('DOMContentLoaded', draw);
      window.addEventListener('load', draw);
    })();
    """

    /// The site's HTML without the app's copy: what «Bring this song» parses.
    static let originalHTML = "(function(){var d=document.documentElement.cloneNode(true);var b=d.querySelector('#sb-song');if(b)b.remove();return d.outerHTML})()"

    /// Puts both layers into the web view, then calls `ready`. Without the rule list the page is not
    /// loaded: showing the site as it is is what this exists to avoid.
    static func install(into web: WKWebView, host: String, ready: @escaping (Bool) -> Void) {
        let ucc = web.configuration.userContentController
        ucc.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let site = site(of: host)
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "songbook-site-\(site)", encodedContentRuleList: rules(site: site)) { list, error in
            DispatchQueue.main.async {
                guard let list else {
                    print("songbook: site filter for \(site) did not compile:", error as Any)
                    ready(false)
                    return
                }
                ucc.add(list)
                ready(true)
            }
        }
    }
}
