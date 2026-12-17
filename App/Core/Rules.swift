import Foundation

// Opis serwisów z services.json. Tylko dane: przekierowania (regex) i ścieżki do CSS.

struct Config: Codable {
    var loginDomains: [String]
    var services: [Service]

    /// Wszystkie pliki CSS do pobrania. Tylko "css/nazwa.css", żeby zdalny plik nie wskazał innego miejsca.
    var cssPaths: [String] { services.flatMap { $0.features.compactMap(\.css) }.filter(Config.isSafePath) }

    /// Zdalny services.json (z repo) może zmieniać tylko reguły w obrębie domen wbudowanych w aplikację.
    /// Nie może dodać nowej domeny ani zmienić adresu serwisu na obcy (np. fałszywą stronę logowania).
    func allowsRemote(_ remote: Config) -> Bool {
        let trusted = services.flatMap(\.domains) + loginDomains
        func ok(_ host: String?) -> Bool { host.map { Config.matches($0, trusted) } ?? false }
        return remote.loginDomains.allSatisfy { ok($0) } && remote.services.allSatisfy { s in
            s.url.scheme == "https" && ok(s.url.host) && s.domains.allSatisfy { ok($0) }
        }
    }

    /// CSS z repo może tylko ukrywać i pisać tekst. Bez url(), @import itp. — CSS umie wysyłać zapytania
    /// do obcych serwerów (a nawet zdradzać wpisany tekst), gdyby ktoś podmienił pliki w repo.
    static func isSafeCSS(_ css: String) -> Bool {
        let lower = css.lowercased()
        return !["url(", "@import", "image(", "image-set(", "src(", "@font-face", "expression(", "\\"].contains { lower.contains($0) }
    }

    static func isSafePath(_ path: String) -> Bool {
        path.range(of: #"^css/[A-Za-z0-9_-]+\.css$"#, options: .regularExpression) != nil
    }

    /// host to domena albo jej subdomena ("evilinstagram.com" i "instagram.com.zly.pl" nie pasują).
    static func matches(_ host: String, _ domains: [String]) -> Bool {
        let h = host.lowercased()
        return domains.contains { h == $0 || h.hasSuffix("." + $0) }
    }

    /// Czy adres może się otworzyć w aplikacji (domeny serwisu + logowanie).
    func isAllowed(_ url: URL, in service: Service) -> Bool {
        switch url.scheme?.lowercased() {
        case "about", "blob": return true
        case "http", "https": return url.host.map { Config.matches($0, service.domains + loginDomains) } ?? false
        default: return false
        }
    }
}

struct Service: Codable, Identifiable {
    /// mobile = strona na telefon; desktop = wersja komputerowa (szeroka, pomniejszona);
    /// desktopBrowser = układ na szerokość telefonu, ale przeglądarka przedstawia się jak Safari na komputerze
    /// (Snapchat Web wpuszcza tylko komputery, a pomniejszona wersja komputerowa jest za mała).
    enum Mode: String, Codable { case mobile, desktop, desktopBrowser }

    var id: String
    var name: String
    var url: URL
    var mode: Mode
    var domains: [String]
    var redirects: [Redirect]?  // zawsze włączone (bez przełącznika), np. obejście strony głównej Snapchata
    var stubServiceWorker: Bool? // atrapa navigator.serviceWorker (Snapchat Web bez niej pada)
    var features: [Feature]

    func activeFeatures(_ defaults: UserDefaults = .standard) -> [Feature] {
        features.filter { Prefs.isOn(Prefs.key(self, $0), defaults) }
    }

    func cssPaths(_ defaults: UserDefaults = .standard) -> [String] {
        activeFeatures(defaults).compactMap(\.css).filter(Config.isSafePath)
    }

    func hideRules(_ defaults: UserDefaults = .standard) -> [HideRule] {
        activeFeatures(defaults).flatMap { $0.hide ?? [] }
    }

    /// Nowy adres albo nil, gdy strona jest dozwolona. Reguły sprawdzają "ścieżka?zapytanie".
    func redirect(_ url: URL, _ defaults: UserDefaults = .standard) -> URL? {
        guard let host = url.host, Config.matches(host, domains),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let target = parts.percentEncodedPath + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
        let range = NSRange(target.startIndex..., in: target)
        for rule in (redirects ?? []) + activeFeatures(defaults).flatMap({ $0.redirects ?? [] }) {
            guard let re = try? NSRegularExpression(pattern: rule.from),
                  let m = re.firstMatch(in: target, range: range) else { continue }
            let to = re.replacementString(for: m, in: target, offset: 0, template: rule.to)
            guard to != target, let dest = URL(string: to, relativeTo: url)?.absoluteURL,
                  dest.host == url.host, dest.scheme == url.scheme else { return nil } // tylko ścieżka, nigdy inna strona
            return dest
        }
        return nil
    }
}

struct Feature: Codable, Identifiable {
    var id: String
    var name: String
    var css: String?
    var redirects: [Redirect]?
    var hide: [HideRule]?
}

/// Co ukryć na stronach pasujących do `paths` (regex na "ścieżka?zapytanie"). Wykonuje to App/page.js.
struct HideRule: Codable, Equatable {
    var paths: String
    var item: String?              // element posta, domyślnie "article"
    var olderThanDays: Double?     // ukryj posty starsze niż tyle dni
    var cut: Bool?                 // ...i wszystko za pierwszym starym (feed po kolei w czasie)
    var keepFirst: Bool?           // zostaw pierwszy post, ukryj wszystko pod nim
    var itemsWithText: [String]?   // ukryj posty z takim napisem
    var blocksWithText: [String]?  // ukryj blok z takim napisem poza postami
    var noAutoNext: Bool?          // cofnij, gdy strona sama przejdzie na inny film (grupa 1 w paths = id)
    var keepFirstSlide: Bool?      // przeglądarka filmów: zostaw pierwszy slajd, ukryj kolejne obok niego
    var slideHas: String?          // ...tylko slajd zawierający taki element (np. link do Reels)
    var openAppWithText: [String]? // element z takim napisem po stuknięciu otwiera aplikację (openAppURL)
    var openAppURL: String?        // tylko adres aplikacji, np. "snapchat://" (page.js odrzuca strony www)
    var openAppClosest: String?    // który element ma reagować na stuknięcie (najbliższy pasujący)
}

/// Czas spędzony w serwisie, liczony lokalnie na telefonie (bez limitu, tylko licznik).
enum Usage {
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func key(_ id: String, _ date: Date) -> String { "usage.\(day.string(from: date)).\(id)" }

    static func add(_ seconds: TimeInterval, to id: String, at date: Date = Date(), _ defaults: UserDefaults = .standard) {
        guard seconds > 0 else { return }
        let k = key(id, date)
        defaults.set(defaults.double(forKey: k) + seconds, forKey: k)
    }

    static func today(_ id: String, at date: Date = Date(), _ defaults: UserDefaults = .standard) -> TimeInterval {
        defaults.double(forKey: key(id, date))
    }

    static func label(_ seconds: TimeInterval) -> String {
        let min = Int(seconds) / 60
        if min < 1 { return "mniej niż 1 min" }
        return min < 60 ? "\(min) min" : "\(min / 60) h \(min % 60) min"
    }
}

/// Statystyki z licznika Usage: dni, sumy, zmiana procentowa.
enum Stats {
    struct Day: Identifiable {
        var date: Date
        var seconds: [String: TimeInterval] // serwis -> sekundy
        var id: Date { date }
        var total: TimeInterval { seconds.values.reduce(0, +) }
    }

    /// Ostatnie `count` dni (najstarszy pierwszy), kończąc na dniu `ending`.
    static func lastDays(_ count: Int, ending: Date = Date(), services: [String],
                         _ defaults: UserDefaults = .standard) -> [Day] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: ending)
        return (0..<count).reversed().map { back in
            let date = cal.date(byAdding: .day, value: -back, to: today)!
            return Day(date: date, seconds: Dictionary(uniqueKeysWithValues: services.map {
                ($0, Usage.today($0, at: date, defaults))
            }))
        }
    }

    /// Zmiana względem wcześniej (np. -0.25 = o 25% mniej). Brak danych wcześniej = nil.
    static func change(now: Double, before: Double) -> Double? {
        before > 0 ? (now - before) / before : nil
    }

    /// "−25%" / "+10%" / "bez zmian".
    static func percentLabel(_ change: Double) -> String {
        let p = Int((change * 100).rounded())
        return p == 0 ? "bez zmian" : (p > 0 ? "+\(p)%" : "−\(-p)%")
    }
}

/// Czas na całym telefonie, wpisywany ręcznie raz w tygodniu (średnia dzienna z Ustawień → Czas przed
/// ekranem). iOS nie pozwala aplikacjom z darmowym Apple ID czytać tych danych samodzielnie.
enum PhoneTime {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = .current
        return c
    }()
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Poniedziałek tygodnia, w którym jest data.
    static func weekStart(_ date: Date) -> Date { calendar.dateInterval(of: .weekOfYear, for: date)!.start }
    static func key(_ date: Date) -> String { "phone.\(day.string(from: weekStart(date)))" }

    static func set(dailyMinutes: Int, week: Date, _ defaults: UserDefaults = .standard) {
        defaults.set(max(0, dailyMinutes), forKey: key(week))
    }

    static func get(week: Date, _ defaults: UserDefaults = .standard) -> Int? {
        defaults.object(forKey: key(week)) as? Int
    }

    /// Ostatnie `count` tygodni (najstarszy pierwszy) z wpisaną średnią albo nil.
    static func history(_ count: Int, ending: Date = Date(), _ defaults: UserDefaults = .standard) -> [(week: Date, minutes: Int?)] {
        let current = weekStart(ending)
        return (0..<count).reversed().map { back in
            let w = calendar.date(byAdding: .weekOfYear, value: -back, to: current)!
            return (w, get(week: w, defaults))
        }
    }
}

/// Pauza przed otwarciem serwisu. Zwykła 5 s; pora snu (0:00–6:00) 30 s; tryb nauki 60 s.
/// Zawsze trzeba też odpowiedzieć (dowolnie, min. 10 liter) na "Why are you opening…?".
enum Pause {
    enum Kind: Hashable {
        case normal, night, study
        var seconds: Int {
            switch self {
            case .normal: return 5
            case .night: return 30
            case .study: return 60
            }
        }
    }

    static let key = "pauseBeforeOpening"      // zwykła pauza 5 s
    static let nightKey = "nightPause"         // pora snu
    static let studyUntilKey = "studyUntil"    // koniec trybu nauki (sekundy od 1970), 0 = wyłączony
    static let minLetters = 10
    static let studyOffLetters = 30
    static let studyDuration: TimeInterval = 5 * 3600
    static let nightHours = 0..<6
    static let awayToAskAgain: TimeInterval = 180 // powrót po 3 min przerwy = pauza znowu (w trybie nauki zawsze)

    /// Jaka pauza teraz; nil = bez pauzy.
    static func current(at date: Date = Date(), _ defaults: UserDefaults = .standard) -> Kind? {
        if isStudying(at: date, defaults) { return .study }
        if Prefs.isOn(nightKey, defaults), nightHours.contains(Calendar.current.component(.hour, from: date)) { return .night }
        return Prefs.isOn(key, defaults) ? .normal : nil
    }

    static func awayLimit(at date: Date = Date(), _ defaults: UserDefaults = .standard) -> TimeInterval {
        isStudying(at: date, defaults) ? 0 : awayToAskAgain
    }

    static func studyUntil(_ defaults: UserDefaults = .standard) -> Date? {
        let t = defaults.double(forKey: studyUntilKey)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    static func isStudying(at date: Date = Date(), _ defaults: UserDefaults = .standard) -> Bool {
        (studyUntil(defaults) ?? .distantPast) > date
    }

    static func startStudy(at date: Date = Date(), _ defaults: UserDefaults = .standard) {
        defaults.set(date.addingTimeInterval(studyDuration).timeIntervalSince1970, forKey: studyUntilKey)
    }

    /// Wyłączenie trybu nauki przed czasem wymaga napisania min. 30 liter.
    @discardableResult
    static func stopStudy(reason: String, _ defaults: UserDefaults = .standard) -> Bool {
        guard letters(reason) >= studyOffLetters else { return false }
        defaults.removeObject(forKey: studyUntilKey)
        return true
    }

    static func letters(_ text: String) -> Int { text.filter(\.isLetter).count }
    static func isValid(_ answer: String) -> Bool { letters(answer) >= minLetters }
}

/// Dane dla App/page.js: CSS i reguły włączonych funkcji.
struct PageData: Encodable {
    var css: String
    var rules: [HideRule]
    var stubServiceWorker = false
    var desktopPlatform = false

    /// Skrypt wstrzykiwany do strony: lokalny page.js + te dane jako JSON. To samo w aplikacji i w testach WebKit.
    func script(engine: String) -> String {
        let json = String(decoding: try! JSONEncoder().encode(self), as: UTF8.self)
        return "(function () {\nconst STOPSCROLL_DATA = \(json);\n\(engine)\n})();"
    }
}

struct Redirect: Codable {
    var from: String
    var to: String
}

/// Przełączniki z ekranu Ustawienia. Brak zapisanej wartości = włączone.
enum Prefs {
    static let askLinks = "askLinks"
    static func key(_ s: Service, _ f: Feature) -> String { "feature.\(s.id).\(f.id)" }
    static func isOn(_ key: String, _ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }
}
