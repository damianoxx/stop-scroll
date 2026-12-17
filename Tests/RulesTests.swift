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

    func testSnapchat() {
        let sc = service("snapchat")
        XCTAssertEqual(sc.mode, .desktopBrowser, "Snapchat Web wpuszcza tylko komputery; układ na szerokość telefonu")
        XCTAssertEqual(sc.stubServiceWorker, true, "bez atrapy serviceWorker Snapchat Web pada po zalogowaniu")
        XCTAssertNil(service("instagram").stubServiceWorker, "Instagram i YouTube bez zmian")
        let www = "https://www.snapchat.com"
        XCTAssertEqual(go("snapchat", "\(www)/spotlight"), "\(www)/web")
        XCTAssertEqual(go("snapchat", "\(www)/spotlight/abc?x=1"), "\(www)/web")
        XCTAssertEqual(go("snapchat", "\(www)/discover"), "\(www)/web")
        XCTAssertNil(go("snapchat", "\(www)/web"))
        XCTAssertNil(go("snapchat", "\(www)/web/7f3a-conversation"))
        XCTAssertNil(go("snapchat", "\(www)/spotlightish"))
        // Niezalogowany trafia na stronę główną bez logowania; powrót na /web w 10 s = Snapchat pokazuje logowanie.
        XCTAssertEqual(go("snapchat", "\(www)/?original_referrer=none"), "\(www)/web")
        XCTAssertEqual(go("snapchat", "\(www)/?x=1&original_referrer=none"), "\(www)/web")
        XCTAssertNil(go("snapchat", "\(www)/"), "zwykła strona główna bez zmian")
        for f in sc.features { defaults.set(false, forKey: Prefs.key(sc, f)) }
        XCTAssertEqual(go("snapchat", "\(www)/?original_referrer=none"), "\(www)/web", "działa bez przełączników")
        for ok in ["https://accounts.snapchat.com/v2/welcome", "https://web.snapchat.com/", "https://session.snapchat.com/x"] {
            XCTAssertTrue(config.isAllowed(URL(string: ok)!, in: sc), ok)
        }
        XCTAssertFalse(config.isAllowed(URL(string: "https://snapchat.com.zly.pl/")!, in: sc))
        XCTAssertFalse(config.isAllowed(URL(string: "https://www.instagram.com/")!, in: sc))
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
                let cssText = try String(contentsOf: Self.root.appendingPathComponent(css), encoding: .utf8)
                XCTAssertFalse((f.redirects ?? []).isEmpty && (f.hide ?? []).isEmpty && !cssText.contains("display: none"),
                               "\(s.id).\(f.id) nic nie robi")
                for r in f.redirects ?? [] { XCTAssertNoThrow(try NSRegularExpression(pattern: r.from)) }
                for h in f.hide ?? [] {
                    XCTAssertNoThrow(try NSRegularExpression(pattern: h.paths))
                    XCTAssertTrue(h.olderThanDays != nil || h.keepFirst == true || h.itemsWithText != nil || h.blocksWithText != nil || h.noAutoNext == true || h.keepFirstSlide == true || h.openAppWithText != nil,
                                  "\(s.id).\(f.id): reguła hide nic nie ukrywa")
                }
            }
        }
        XCTAssertFalse(Config.isSafePath("css/../services.json"))
        XCTAssertFalse(Config.isSafePath("/etc/passwd"))
    }

    /// Czy reguły ukrywania danej funkcji działają na ścieżce (tak jak w page.js: regex na "ścieżka?zapytanie").
    func hides(_ feature: String, _ path: String, where pick: (HideRule) -> Bool = { _ in true }) -> Bool {
        let f = service("instagram").features.first { $0.id == feature }!
        return (f.hide ?? []).filter(pick).contains { rule in
            let re = try! NSRegularExpression(pattern: rule.paths)
            return re.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) != nil
        }
    }

    func testHideRulePaths() {
        XCTAssertTrue(hides("oldPosts", "/?variant=following", where: { $0.cut == true }), "ucinanie w feedzie obserwowanych")
        XCTAssertFalse(hides("oldPosts", "/", where: { $0.cut == true }), "zwykły feed nie jest po kolei w czasie")
        XCTAssertTrue(hides("oldPosts", "/"))
        XCTAssertFalse(hides("oldPosts", "/p/Ab_1/"), "stary post wysłany w wiadomości ma się otworzyć")
        XCTAssertFalse(hides("oldPosts", "/someone/"))
        XCTAssertTrue(hides("singlePost", "/p/Ab_1/"))
        XCTAssertTrue(hides("singlePost", "/reel/Ab_1/"))
        XCTAssertTrue(hides("singlePost", "/some.one/reel/Ab_1/"), "film z profilu: tylko on, bez kolejnych")
        XCTAssertTrue(hides("singlePost", "/some.one/p/Ab_1/"))
        XCTAssertFalse(hides("singlePost", "/some.one/reels/"), "zakładka Reels na profilu zostaje")
        XCTAssertNil(go("instagram", "https://www.instagram.com/some.one/reels/"), "zakładka Reels na profilu nie jest przekierowana")
        XCTAssertFalse(hides("singlePost", "/direct/t/123/"))
        XCTAssertFalse(hides("singlePost", "/"))
        XCTAssertTrue(hides("ads", "/?variant=following"))
        XCTAssertTrue(hides("ads", "/"))
        XCTAssertFalse(hides("ads", "/p/Ab_1/"), "otwarty post nie jest feedem")
        XCTAssertTrue(hides("dmReels", "/direct/t/123/"))
        XCTAssertFalse(hides("dmReels", "/"), "tylko w wiadomościach")
        XCTAssertTrue(hides("suggestedAccounts", "/?variant=following"))
        XCTAssertFalse(hides("suggestedAccounts", "/explore/search/"))
    }

    func testToggleOffDisablesHideRules() throws {
        let ig = service("instagram")
        XCTAssertTrue(ig.hideRules(defaults).contains { $0.olderThanDays != nil })
        defaults.set(false, forKey: Prefs.key(ig, ig.features.first { $0.id == "oldPosts" }!))
        XCTAssertFalse(ig.hideRules(defaults).contains { $0.olderThanDays != nil })
        XCTAssertTrue(ig.hideRules(defaults).contains { $0.keepFirst == true })

        let json = String(decoding: try JSONEncoder().encode(PageData(css: "a{}", rules: ig.hideRules(defaults))), as: UTF8.self)
        XCTAssertFalse(json.contains("null"), "page.js dostaje tylko ustawione pola")
        XCTAssertTrue(json.contains("\"keepFirst\":true"))
    }

    func testYouTubeUpNextRuleCapturesVideoID() throws {
        let f = service("youtube").features.first { $0.id == "upNext" }!
        let rule = try XCTUnwrap(f.hide?.first { $0.noAutoNext == true })
        let re = try NSRegularExpression(pattern: rule.paths)
        func id(_ path: String) -> String? {
            guard let m = re.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)),
                  let r = Range(m.range(at: 1), in: path) else { return nil }
            return String(path[r])
        }
        XCTAssertEqual(id("/watch?v=abc_1"), "abc_1")
        XCTAssertEqual(id("/watch?pp=x&v=abc-2&t=5"), "abc-2")
        XCTAssertNil(id("/results?search_query=kot"))
    }

    func testUsageCounter() {
        let day1 = Date(timeIntervalSince1970: 1_797_000_000)
        let day2 = day1.addingTimeInterval(86_400)
        Usage.add(90, to: "instagram", at: day1, defaults)
        Usage.add(30, to: "instagram", at: day1, defaults)
        Usage.add(-5, to: "instagram", at: day1, defaults)
        XCTAssertEqual(Usage.today("instagram", at: day1, defaults), 120)
        XCTAssertEqual(Usage.today("instagram", at: day2, defaults), 0, "nowy dzień liczy od zera")
        XCTAssertEqual(Usage.today("youtube", at: day1, defaults), 0)
        XCTAssertEqual(Usage.label(30), "mniej niż 1 min")
        XCTAssertEqual(Usage.label(18 * 60 + 59), "18 min")
        XCTAssertEqual(Usage.label(75 * 60), "1 h 15 min")
    }

    private func day(hour: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: hour, minute: 30))!
    }

    func testPauseKinds() {
        XCTAssertEqual(Pause.current(at: day(hour: 14), defaults), .normal)
        XCTAssertEqual(Pause.current(at: day(hour: 0), defaults), .night, "po północy pora snu")
        XCTAssertEqual(Pause.current(at: day(hour: 5), defaults), .night)
        XCTAssertEqual(Pause.current(at: day(hour: 6), defaults), .normal, "pora snu do 6:00")
        XCTAssertEqual(Pause.current(at: day(hour: 23), defaults), .normal)
        XCTAssertEqual([Pause.Kind.normal.seconds, Pause.Kind.night.seconds, Pause.Kind.study.seconds], [5, 30, 60])
        XCTAssertEqual(Pause.awayLimit(at: day(hour: 14), defaults), 180)
        defaults.set(false, forKey: Pause.nightKey)
        XCTAssertEqual(Pause.current(at: day(hour: 1), defaults), .normal)
        defaults.set(false, forKey: Pause.key)
        XCTAssertNil(Pause.current(at: day(hour: 14), defaults))
    }

    func testStudyMode() {
        let start = day(hour: 22)
        XCTAssertFalse(Pause.isStudying(at: start, defaults))
        Pause.startStudy(at: start, defaults)
        defaults.set(false, forKey: Pause.key) // działa nawet przy wyłączonej zwykłej pauzie
        XCTAssertEqual(Pause.current(at: start.addingTimeInterval(3600), defaults), .study)
        XCTAssertEqual(Pause.current(at: start.addingTimeInterval(3 * 3600), defaults), .study, "nauka ważniejsza niż pora snu")
        XCTAssertEqual(Pause.awayLimit(at: start.addingTimeInterval(60), defaults), 0, "w trybie nauki pauza po każdym powrocie")
        XCTAssertNotEqual(Pause.current(at: start.addingTimeInterval(5 * 3600 + 1), defaults), .study, "po 5 h wyłącza się sam")
        XCTAssertFalse(Pause.stopStudy(reason: "nie chce mi się", defaults), "za mało liter")
        XCTAssertTrue(Pause.isStudying(at: start.addingTimeInterval(60), defaults))
        XCTAssertTrue(Pause.stopStudy(reason: "skończyłem naukę wcześniej, idę odpocząć teraz", defaults))
        XCTAssertFalse(Pause.isStudying(at: start.addingTimeInterval(60), defaults))
    }

    func testPauseAnswer() {
        XCTAssertFalse(Pause.isValid(""))
        XCTAssertFalse(Pause.isValid("aaaa 12345 !!!"), "cyfry i znaki się nie liczą")
        XCTAssertFalse(Pause.isValid("odpisać"))
        XCTAssertTrue(Pause.isValid("odpisać Ani"))
        XCTAssertTrue(Pause.isValid("check messages"))
        XCTAssertTrue(Prefs.isOn(Pause.key, defaults), "pauza domyślnie włączona")
    }

    // MARK: Bezpieczeństwo

    func testRemoteConfigCannotAddDomains() {
        XCTAssertTrue(config.allowsRemote(config), "ten sam plik jest w porządku")
        var fewer = config
        fewer.services[0].features.removeLast()
        XCTAssertTrue(config.allowsRemote(fewer), "zmiana reguł bez nowych domen jest w porządku")

        var phishingURL = config
        phishingURL.services[0].url = URL(string: "https://instagram.com.zly.pl/login")!
        XCTAssertFalse(config.allowsRemote(phishingURL), "fałszywy adres logowania")
        var newDomain = config
        newDomain.services[0].domains.append("zly.pl")
        XCTAssertFalse(config.allowsRemote(newDomain), "nowa domena")
        var newLogin = config
        newLogin.loginDomains.append("logowanie-instagram.com")
        XCTAssertFalse(config.allowsRemote(newLogin), "nowa domena logowania")
        var http = config
        http.services[0].url = URL(string: "http://www.instagram.com/")!
        XCTAssertFalse(config.allowsRemote(http), "bez szyfrowania")
        var newService = config
        newService.services.append(Service(id: "x", name: "X", url: URL(string: "https://x.com/")!, mode: .mobile,
                                           domains: ["x.com"], features: []))
        XCTAssertFalse(config.allowsRemote(newService), "nowy serwis tylko z aktualizacją aplikacji")
    }

    func testRedirectNeverLeavesSite() {
        var ig = service("instagram")
        ig.redirects = [Redirect(from: "^/login", to: "https://instagram.com.zly.pl/login"),
                        Redirect(from: "^/a$", to: "//zly.pl/a")]
        XCTAssertNil(ig.redirect(URL(string: "https://www.instagram.com/login")!, defaults))
        XCTAssertNil(ig.redirect(URL(string: "https://www.instagram.com/a")!, defaults))
    }

    func testCSSSafety() throws {
        let dir = Self.root.appendingPathComponent("css")
        for name in try FileManager.default.contentsOfDirectory(atPath: dir.path) {
            let css = try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8)
            XCTAssertTrue(Config.isSafeCSS(css), "\(name) musi przejść kontrolę bezpieczeństwa")
        }
        for bad in ["a{background:url(https://zly.pl/x)}", "@import 'https://zly.pl/x.css';",
                    "input[value^=a]{background-image:URL(//zly.pl/a)}", "a{background:\\75 rl(x)}",
                    "@font-face{src:local(x)}", "a{content:image-set('x' 1x)}"] {
            XCTAssertFalse(Config.isSafeCSS(bad), bad)
        }
    }

    // MARK: Statystyki

    func testStatsLastDaysAndChange() {
        let cal = Calendar.current
        let end = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 20))!
        let twoDaysAgo = cal.date(byAdding: .day, value: -2, to: end)!
        Usage.add(600, to: "instagram", at: end, defaults)
        Usage.add(300, to: "youtube", at: end, defaults)
        Usage.add(1200, to: "instagram", at: twoDaysAgo, defaults)
        let days = Stats.lastDays(7, ending: end, services: ["instagram", "youtube"], defaults)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days.last?.total, 900, "dziś na końcu")
        XCTAssertEqual(days[4].seconds["instagram"], 1200, "przedwczoraj")
        XCTAssertEqual(days.first?.total, 0)
        XCTAssertTrue(days.first!.date < days.last!.date)

        XCTAssertEqual(Stats.change(now: 75, before: 100)!, -0.25, accuracy: 0.0001)
        XCTAssertNil(Stats.change(now: 10, before: 0), "brak danych z poprzedniego tygodnia")
        XCTAssertEqual(Stats.percentLabel(-0.25), "−25%")
        XCTAssertEqual(Stats.percentLabel(0.104), "+10%")
        XCTAssertEqual(Stats.percentLabel(0.001), "bez zmian")
    }

    func testPhoneTimeWeeks() {
        let thursday = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))!
        let monday = PhoneTime.weekStart(thursday)
        XCTAssertEqual(PhoneTime.calendar.component(.weekday, from: monday), 2, "tydzień od poniedziałku")
        XCTAssertEqual(PhoneTime.calendar.component(.day, from: monday), 14)
        PhoneTime.set(dailyMinutes: 240, week: thursday, defaults)
        XCTAssertEqual(PhoneTime.get(week: monday, defaults), 240, "ten sam tydzień, inny dzień")
        let lastWeek = PhoneTime.calendar.date(byAdding: .day, value: -7, to: thursday)!
        PhoneTime.set(dailyMinutes: 300, week: lastWeek, defaults)
        let h = PhoneTime.history(4, ending: thursday, defaults)
        XCTAssertEqual(h.map(\.minutes), [nil, nil, 300, 240])
        XCTAssertEqual(Stats.change(now: 240, before: 300)!, -0.2, accuracy: 0.0001)
    }
}
