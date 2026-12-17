import XCTest
@testable import Core

/// Sprawdza prawdziwy services.json: przekierowania, domeny i przełączniki.
final class RulesTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let config = try! JSONDecoder().decode(Config.self, from: Data(contentsOf: RulesTests.root.appendingPathComponent("services.json")))
    var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "stop-scroll-tests")!
        defaults.removePersistentDomain(forName: "stop-scroll-tests")
    }

    func service(_ id: String) -> Service { config.services.first { $0.id == id }! }

    func go(_ id: String, _ url: String) -> String? {
        service(id).redirect(URL(string: url)!, defaults)?.absoluteString
    }

    func testInstagramRedirects() {
        let ig = "https://www.instagram.com"
        XCTAssertEqual(go("instagram", "\(ig)/reels/"), "\(ig)/")
        XCTAssertEqual(go("instagram", "\(ig)/reels/Ab_1/"), "\(ig)/p/Ab_1/")
        XCTAssertEqual(go("instagram", "\(ig)/reels/Ab_1/?igsh=x"), "\(ig)/p/Ab_1/")
        XCTAssertNil(go("instagram", "\(ig)/reel/Ab_1/"))
        XCTAssertEqual(go("instagram", "\(ig)/explore/"), "\(ig)/explore/search/")
        XCTAssertNil(go("instagram", "\(ig)/explore/search/"))
        XCTAssertEqual(go("instagram", "\(ig)/"), "\(ig)/?variant=following")
        XCTAssertNil(go("instagram", "\(ig)/?variant=following"))
        XCTAssertNil(go("instagram", "\(ig)/direct/inbox/"))
        XCTAssertNil(go("instagram", "\(ig)/stories/someone/123/"))
    }

    func testYouTubeRedirects() {
        let yt = "https://m.youtube.com"
        XCTAssertEqual(go("youtube", "\(yt)/shorts/x-9"), "\(yt)/watch?v=x-9")
        XCTAssertEqual(go("youtube", "\(yt)/shorts/x-9?feature=share"), "\(yt)/watch?v=x-9")
        XCTAssertEqual(go("youtube", "\(yt)/shorts/"), "\(yt)/")
        XCTAssertEqual(go("youtube", "\(yt)/"), "\(yt)/feed/subscriptions")
        XCTAssertNil(go("youtube", "\(yt)/watch?v=abc"))
        XCTAssertNil(go("youtube", "\(yt)/results?search_query=kot"))
        XCTAssertNil(go("youtube", "\(yt)/feed/subscriptions"))
        XCTAssertNil(go("instagram", "\(yt)/shorts/x-9"), "reguły działają tylko na domenach swojego serwisu")
    }

    func testDomains() {
        let ig = service("instagram")
        func ok(_ s: String) -> Bool { config.isAllowed(URL(string: s)!, in: ig) }
        XCTAssertTrue(ok("https://www.instagram.com/p/x/"))
        XCTAssertTrue(ok("https://instagram.com/"))
        XCTAssertTrue(ok("https://l.instagram.com/?u=x"))
        XCTAssertTrue(ok("https://accounts.google.com/signin"), "domeny logowania są dozwolone")
        XCTAssertTrue(ok("about:blank"))
        XCTAssertFalse(ok("https://instagram.com.zly.pl/"))
        XCTAssertFalse(ok("https://evilinstagram.com/"))
        XCTAssertFalse(ok("https://example.com/"))
        XCTAssertFalse(ok("https://m.youtube.com/"), "inny serwis to też wyjście")
        XCTAssertFalse(ok("instagram://user"))
        XCTAssertTrue(config.isAllowed(URL(string: "https://youtu.be/abc")!, in: service("youtube")))
    }

    func testTogglesDefaultOn() {
        XCTAssertTrue(Prefs.isOn(Prefs.askLinks, defaults))
        for s in config.services {
            XCTAssertEqual(s.activeFeatures(defaults).count, s.features.count)
        }
    }

    func testToggleOffDisablesRedirectAndCSS() {
        let ig = service("instagram")
        let reels = ig.features.first { $0.id == "reels" }!
        defaults.set(false, forKey: Prefs.key(ig, reels))
        XCTAssertNil(go("instagram", "https://www.instagram.com/reels/"))
        XCTAssertFalse(ig.cssPaths(defaults).contains(reels.css!))
        XCTAssertEqual(go("instagram", "https://www.instagram.com/explore/"), "https://www.instagram.com/explore/search/")

        defaults.set(false, forKey: Prefs.askLinks)
        XCTAssertFalse(Prefs.isOn(Prefs.askLinks, defaults))
    }

    func testEveryFeatureHasRulesAndCSSFile() throws {
        for s in config.services {
            for f in s.features {
                let css = try XCTUnwrap(f.css, "\(s.id).\(f.id) bez CSS")
                XCTAssertTrue(Config.isSafePath(css))
                XCTAssertTrue(FileManager.default.fileExists(atPath: Self.root.appendingPathComponent(css).path), css)
                XCTAssertFalse(f.redirects?.isEmpty ?? true, "\(s.id).\(f.id) bez przekierowań")
                for r in f.redirects ?? [] { XCTAssertNoThrow(try NSRegularExpression(pattern: r.from)) }
            }
        }
        XCTAssertFalse(Config.isSafePath("css/../services.json"))
        XCTAssertFalse(Config.isSafePath("/etc/passwd"))
    }
}
