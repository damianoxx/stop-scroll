import Foundation

// Opis serwisów z services.json. Tylko dane: przekierowania (regex) i ścieżki do CSS.

struct Config: Codable {
    var loginDomains: [String]
    var services: [Service]

    /// Wszystkie pliki CSS do pobrania. Tylko "css/nazwa.css", żeby zdalny plik nie wskazał innego miejsca.
    var cssPaths: [String] { services.flatMap { $0.features.compactMap(\.css) }.filter(Config.isSafePath) }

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
    enum Mode: String, Codable { case mobile, desktop }

    var id: String
    var name: String
    var url: URL
    var mode: Mode
    var domains: [String]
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
        for feature in activeFeatures(defaults) {
            for rule in feature.redirects ?? [] {
                guard let re = try? NSRegularExpression(pattern: rule.from),
                      let m = re.firstMatch(in: target, range: range) else { continue }
                let to = re.replacementString(for: m, in: target, offset: 0, template: rule.to)
                return to == target ? nil : URL(string: to, relativeTo: url)?.absoluteURL
            }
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
}

/// Dane dla App/page.js: CSS i reguły włączonych funkcji.
struct PageData: Encodable {
    var css: String
    var rules: [HideRule]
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
