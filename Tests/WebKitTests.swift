#if os(macOS)
import WebKit
import XCTest
@testable import Core

// Testy w prawdziwym WebKit (silnik Safari i iPhone'a), a nie tylko w Chrome.
// Skrypt jest składany dokładnie tak jak w aplikacji: services.json + pliki css/ + App/page.js.

enum Repo {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    static let config = try! JSONDecoder().decode(Config.self, from: Data(contentsOf: root.appendingPathComponent("services.json")))
    static let engine = try! String(contentsOf: root.appendingPathComponent("App/page.js"), encoding: .utf8)

    /// Skrypt serwisu przy domyślnych ustawieniach (wszystkie funkcje włączone).
    static func script(_ id: String) -> String {
        let defaults = UserDefaults(suiteName: "stop-scroll-webkit")!
        defaults.removePersistentDomain(forName: "stop-scroll-webkit")
        let s = config.services.first { $0.id == id }!
        let css = s.cssPaths(defaults)
            .map { try! String(contentsOf: root.appendingPathComponent($0), encoding: .utf8) }
            .joined(separator: "\n")
        return PageData(css: css, rules: s.hideRules(defaults), stubServiceWorker: s.stubServiceWorker ?? false)
            .script(engine: engine)
    }
}

@MainActor
enum Web {
    static let iPhoneUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"
    static let macUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"

    /// Zbiera błędy, które page.js zgłasza przez console.error (np. zła reguła z repo).
    static let collector = """
    window.__errors = [];
    const __ce = console.error;
    console.error = (...a) => { window.__errors.push(a.map(String).join(' ')); __ce.apply(console, a); };
    """

    static func make(script: String, userAgent: String? = nil) -> WKWebView {
        let conf = WKWebViewConfiguration()
        conf.websiteDataStore = .nonPersistent()
        for source in [collector, script] {
            conf.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: conf)
        web.customUserAgent = userAgent
        return web
    }

    /// Czeka, aż wyrażenie JS (zawsze zwracające tekst) spełni warunek.
    static func wait(_ web: WKWebView, _ js: String, timeout: TimeInterval = 20,
                     until ok: (String) -> Bool) async -> String {
        let end = Date().addingTimeInterval(timeout)
        var last = ""
        while Date() < end {
            last = ((try? await web.evaluateJavaScript(js)) as? String) ?? ""
            if ok(last) { return last }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return last
    }

    /// Widoczność elementów o podanych id + ścieżka ustawiona przez page.js + błędy.
    static func state(_ web: WKWebView, ids: [String]) async -> [String: Any] {
        let list = ids.map { "'\($0)'" }.joined(separator: ",")
        let js = """
        JSON.stringify({
          path: document.documentElement.getAttribute('data-stopscroll-path') || '',
          visible: Object.fromEntries([\(list)].map(id => {
            const e = document.getElementById(id);
            return [id, !!e && getComputedStyle(e).display !== 'none'];
          })),
          errors: window.__errors || []
        })
        """
        let text = await wait(web, js) { $0.contains("\"path\":\"/") }
        try? await Task.sleep(nanoseconds: 800_000_000) // page.js działa najwyżej co 250 ms
        let final = ((try? await web.evaluateJavaScript(js)) as? String) ?? text
        return (try? JSONSerialization.jsonObject(with: Data(final.utf8))) as? [String: Any] ?? [:]
    }
}

final class WebKitTests: XCTestCase {
    private func iso(_ secondsAgo: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(-secondsAgo))
    }

    private func check(_ state: [String: Any], hidden: [String], visible: [String], _ name: String,
                       file: StaticString = #filePath, line: UInt = #line) {
        let v = state["visible"] as? [String: Bool] ?? [:]
        XCTAssertFalse((state["path"] as? String ?? "").isEmpty, "\(name): page.js się nie uruchomił", file: file, line: line)
        XCTAssertEqual(state["errors"] as? [String] ?? [], [], "\(name): błędy page.js", file: file, line: line)
        for id in hidden { XCTAssertEqual(v[id], false, "\(name): #\(id) powinien być ukryty", file: file, line: line) }
        for id in visible { XCTAssertEqual(v[id], true, "\(name): #\(id) powinien być widoczny", file: file, line: line) }
    }

    @MainActor
    func testPageTestFixtureInWebKit() async {
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        web.loadFileURL(Repo.root.appendingPathComponent("Tests/page-test.html"), allowingReadAccessTo: Repo.root)
        let result = await Web.wait(web, "(document.getElementById('result') || {}).textContent || 'RUNNING'") { $0 != "RUNNING" && !$0.isEmpty }
        XCTAssertEqual(result, "PASS")
    }

    @MainActor
    func testInstagramFeedAsInApp() async {
        let web = Web.make(script: Repo.script("instagram"), userAgent: Web.iPhoneUA)
        web.loadHTMLString("""
        <!doctype html><meta name="viewport" content="width=device-width">
        <nav><a id="reelsTab" href="/reels/">Reels</a><a id="search" href="/explore/">Szukaj</a></nav>
        <main><div id="list">
          <article id="recent"><time datetime="\(iso(3600))"></time>nowy post</article>
          <article id="ad"><header><span>Spon</span><span>sorowane</span></header><time datetime="\(iso(600))"></time></article>
          <div id="sugg"><span>Propozycje dla Ciebie</span><button>Obserwuj</button></div>
          <article id="old"><time datetime="\(iso(4 * 86400))"></time>stary</article>
          <article id="afterOld"><time datetime="\(iso(7200))"></time></article>
        </div><div id="loader">kółko</div></main>
        """, baseURL: URL(string: "https://www.instagram.com/?variant=following"))
        let state = await Web.state(web, ids: ["reelsTab", "search", "recent", "ad", "sugg", "old", "afterOld", "loader"])
        check(state, hidden: ["reelsTab", "ad", "sugg", "old", "afterOld", "loader"], visible: ["recent", "search"], "feed Instagrama")
    }

    @MainActor
    func testInstagramReelFromMessagesAsInApp() async {
        let web = Web.make(script: Repo.script("instagram"), userAgent: Web.iPhoneUA)
        web.loadHTMLString("""
        <!doctype html><div id="thread"><div><video id="chatvid"></video></div></div>
        <div id="viewer"><div id="scroll">
          <div id="w1"><div><video></video><a href="/kolega/reels/">kolega</a></div></div>
          <div id="more"><div><video></video><a href="/reels/audio/1/">audio</a></div><div>kółko</div></div>
        </div></div>
        """, baseURL: URL(string: "https://www.instagram.com/direct/t/123/"))
        let state = await Web.state(web, ids: ["thread", "chatvid", "w1", "more"])
        check(state, hidden: ["more"], visible: ["thread", "chatvid", "w1"], "Reel z wiadomości")
    }

    @MainActor
    func testYouTubeAsInApp() async {
        let body = """
        <!doctype html>
        <ytm-pivot-bar-item-renderer id="shortsTab"><div class="pivot-shorts"></div></ytm-pivot-bar-item-renderer>
        <ytm-pivot-bar-item-renderer id="subsTab"><div class="pivot-subs"></div></ytm-pivot-bar-item-renderer>
        <ytm-reel-shelf-renderer id="shelf"></ytm-reel-shelf-renderer>
        <ad-slot-renderer id="adslot"></ad-slot-renderer>
        <ytm-video-with-context-renderer id="video"><a href="/watch?v=a">film</a></ytm-video-with-context-renderer>
        """
        let subs = Web.make(script: Repo.script("youtube"), userAgent: Web.iPhoneUA)
        subs.loadHTMLString(body, baseURL: URL(string: "https://m.youtube.com/feed/subscriptions"))
        check(await Web.state(subs, ids: ["shortsTab", "subsTab", "shelf", "adslot", "video"]),
              hidden: ["shortsTab", "shelf", "adslot"], visible: ["subsTab", "video"], "subskrypcje YouTube")

        let watch = Web.make(script: Repo.script("youtube"), userAgent: Web.iPhoneUA)
        watch.loadHTMLString(body, baseURL: URL(string: "https://m.youtube.com/watch?v=abc"))
        check(await Web.state(watch, ids: ["video"]), hidden: ["video"], visible: [], "pod filmem YouTube")
    }

    @MainActor
    func testSnapchatAsInApp() async {
        let web = Web.make(script: Repo.script("snapchat"), userAgent: Web.macUA)
        web.loadHTMLString("""
        <!doctype html><main id="root">
          <div class="Qz2mt" id="stories"></div>
          <div class="bkCIM"><div class="uSkZ8" id="camera"></div><div class="uSkZ8" id="spotlight"></div></div>
          <div id="chats">czaty</div>
        </main>
        """, baseURL: URL(string: "https://www.snapchat.com/web"))
        check(await Web.state(web, ids: ["stories", "camera", "spotlight", "chats"]),
              hidden: ["stories", "spotlight"], visible: ["camera", "chats"], "Snapchat")
        let sw = await Web.wait(web, "typeof (navigator.serviceWorker || {}).addEventListener") { !$0.isEmpty }
        XCTAssertEqual(sw, "function", "Snapchat Web pada bez navigator.serviceWorker")
    }
}

/// Snapchat jak aplikacja: strona ze "Zgłoś stronę" (17.12.2026) razem z regułami CSS samego Snapchata
/// (w tym jego układ poniżej 850 px), mierzona na ekranie iPhone'a 390 × 844.
final class SnapchatLayoutTests: XCTestCase {
    static let page = """
    <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
    <style>
      html, body { margin: 0; height: 100%; }
      #root { position: relative; height: 100%; }
      .Fpg8t { position: absolute; inset: 0; display: grid; grid-template-columns: 340px minmax(0, 1fr); overflow: hidden; }
      .VqwkQ { overflow: visible; position: fixed; z-index: 104; width: 100%; height: 0; }
      .BL7do { width: 100%; height: 100%; display: flex; flex-direction: column; z-index: 1; }
      .Vbjsg { display: grid; grid-template-columns: minmax(0, 1fr); min-height: 0; padding-inline-start: 10px; padding-block-end: 10px; z-index: 1; }
      ._XMCw { box-sizing: border-box; display: grid; max-height: 100vh; grid-template-areas: "main" "secondary"; }
      .ChLAv { grid-area: main; }
      .S4e9r { border-block-start: 12px solid #fff; position: relative; z-index: 98; }
      .Mn1n9 { grid-area: secondary; }
      .ecBYF { box-sizing: border-box; width: 100%; height: 100%; position: absolute; }
      .O4POs { display: flex; height: 74px; width: 340px; }
      .BbZFb { display: flex; flex-direction: column; flex: 1; height: 54px; width: 0; }
      .w15C2 { flex-shrink: 0; display: flex; }
      .yC1EG { display: flex; height: 36px; }
      @media screen and (max-width: 850px) {
        .Fpg8t { grid-template-columns: 82px minmax(0, 1fr); }
        .O4POs { position: relative; width: 100%; }
        .BbZFb, .w15C2, .yC1EG { display: none; }
        .Vbjsg { padding-inline-start: 0; }
      }
    </style>
    <main id="root"><div class="Fpg8t">
      <div class="VqwkQ"></div>
      <div class="BL7do" id="list">
        <div class="yC1EG" id="search">szukaj</div>
        <div class="O4POs" id="item"><div class="lzKDW">A</div><div class="BbZFb" id="name">Kolega</div><div class="w15C2" id="time">1 min</div></div>
      </div>
      <div class="Vbjsg WJjwl" id="content"><div class="_XMCw" style="grid-template-rows: minmax(0, 1fr) minmax(0, 1fr)">
        <div class="ChLAv" id="chat">czat</div>
        <div class="S4e9r Mn1n9" id="snap"><div class="ecBYF">snap</div></div>
      </div></div>
    </div></main>
    """

    @MainActor
    private func layout(_ path: String) async -> [String: [String: Any]] {
        let web = Web.make(script: Repo.script("snapchat"), userAgent: Web.macUA)
        web.loadHTMLString(Self.page, baseURL: URL(string: "https://www.snapchat.com" + path))
        let js = """
        JSON.stringify(Object.fromEntries(['list', 'content', 'name', 'time', 'search', 'chat', 'snap'].map(id => {
          const e = document.getElementById(id), b = e.getBoundingClientRect();
          return [id, { w: Math.round(b.width), h: Math.round(b.height), shown: getComputedStyle(e).display !== 'none' && b.width > 0 }];
        }).concat([['page', { path: document.documentElement.getAttribute('data-stopscroll-path') || '' }]])))
        """
        _ = await Web.wait(web, js) { $0.contains("\"path\":\"/") }
        try? await Task.sleep(nanoseconds: 800_000_000)
        let text = ((try? await web.evaluateJavaScript(js)) as? String) ?? "{}"
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: [String: Any]] ?? [:]
    }

    @MainActor
    func testChatListFullScreenWithNames() async {
        let l = await layout("/web")
        XCTAssertEqual(l["list"]?["w"] as? Int, 390, "lista czatów na całą szerokość: \(l)")
        XCTAssertEqual(l["content"]?["shown"] as? Bool, false, "bez prawej części na liście")
        for id in ["name", "time", "search"] {
            XCTAssertEqual(l[id]?["shown"] as? Bool, true, "\(id) widoczne na liście: \(l)")
        }
    }

    @MainActor
    func testChatAndSnapFullScreen() async {
        let l = await layout("/web/abc-123")
        XCTAssertEqual(l["list"]?["shown"] as? Bool, false, "w czacie bez listy")
        XCTAssertEqual(l["content"]?["w"] as? Int, 390, "czat na całą szerokość: \(l)")
        XCTAssertEqual(l["chat"]?["shown"] as? Bool, true)
        XCTAssertEqual(l["snap"]?["w"] as? Int, 390, "snap na cały ekran: \(l)")
        XCTAssertEqual(l["snap"]?["h"] as? Int, 844, "snap na cały ekran: \(l)")
    }
}

/// Żywe strony (sieć). Nie blokują buildu: uruchamia je co tydzień workflow canary (STOPSCROLL_LIVE=1).
/// Sprawdzają, czy serwisy nie zmieniły stron tak, że reguły przestały działać.
final class LiveSiteTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STOPSCROLL_LIVE"] == "1", "tylko w workflow canary")
    }

    @MainActor
    private func open(_ id: String, _ url: String, ua: String, settle: UInt64 = 8) async -> WKWebView {
        let web = Web.make(script: Repo.script(id), userAgent: ua)
        web.load(URLRequest(url: URL(string: url)!))
        _ = await Web.wait(web, "document.readyState", timeout: 30) { $0 == "complete" }
        try? await Task.sleep(nanoseconds: settle * 1_000_000_000)
        return web
    }

    @MainActor
    private func text(_ web: WKWebView, _ js: String) async -> String {
        ((try? await web.evaluateJavaScript(js)) as? String) ?? ""
    }

    @MainActor
    func testYouTubeShortsHiddenOnLiveSite() async {
        let web = await open("youtube", "https://m.youtube.com/results?search_query=funny+cats", ua: Web.iPhoneUA)
        let selectors = "ytm-pivot-bar-item-renderer:has(.pivot-shorts), ytm-reel-shelf-renderer, grid-shelf-view-model:has(a[href^=\"/shorts/\"]), ytm-video-with-context-renderer:has(a[href^=\"/shorts/\"])"
        let result = await text(web, """
        (() => { const all = [...document.querySelectorAll('\(selectors.replacingOccurrences(of: "'", with: "\\'"))')];
          return JSON.stringify({ path: document.documentElement.getAttribute('data-stopscroll-path') || '',
            found: all.length, visible: all.filter(e => getComputedStyle(e).display !== 'none').length,
            errors: window.__errors || [], url: location.href }); })()
        """)
        print("YouTube (żywa strona):", result)
        let r = (try? JSONSerialization.jsonObject(with: Data(result.utf8))) as? [String: Any] ?? [:]
        XCTAssertFalse((r["path"] as? String ?? "").isEmpty, "page.js nie uruchomił się na YouTube")
        XCTAssertEqual(r["visible"] as? Int, 0, "Shorts widoczne na YouTube: \(result)")
        XCTAssertEqual(r["errors"] as? [String] ?? [], [], "błędy page.js na YouTube")
        if (r["found"] as? Int ?? 0) == 0 { print("UWAGA: selektory Shorts nic nie znalazły — YouTube mógł zmienić stronę") }
    }

    @MainActor
    func testSnapchatWebAcceptsAppBrowser() async {
        let web = await open("snapchat", "https://www.snapchat.com/web", ua: Web.macUA, settle: 10)
        let body = await text(web, "document.body ? document.body.innerText.slice(0, 3000) : ''")
        let url = web.url?.absoluteString ?? ""
        print("Snapchat (żywa strona):", url)
        XCTAssertTrue(web.url?.host?.hasSuffix("snapchat.com") ?? false, "Snapchat przekierował poza snapchat.com: \(url)")
        for bad in ["Browser not supported", "Something went wrong", "Oops"] {
            XCTAssertFalse(body.contains(bad), "Snapchat Web pokazuje: \(bad)")
        }
    }

    @MainActor
    func testInstagramLoadsWithScript() async {
        let web = await open("instagram", "https://www.instagram.com/accounts/login/", ua: Web.iPhoneUA)
        let path = await text(web, "document.documentElement.getAttribute('data-stopscroll-path') || ''")
        let errors = await text(web, "JSON.stringify(window.__errors || [])")
        print("Instagram (żywa strona):", web.url?.absoluteString ?? "", path, errors)
        XCTAssertFalse(path.isEmpty, "page.js nie uruchomił się na Instagramie")
        XCTAssertEqual(errors, "[]", "błędy page.js na Instagramie")
    }
}
#endif
