import Foundation

/// services.json i CSS: najpierw ostatnia pobrana kopia, potem wbudowana. Przy starcie pobiera nowe z repo.
@MainActor
final class Store: ObservableObject {
    @Published var config: Config

    private static let remote = URL(string: "https://raw.githubusercontent.com/damianoxx/stop-scroll/main/")!
    private static let cache = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("rules")

    /// Wbudowany w aplikację services.json: wyznacza domeny, których repo nie może rozszerzyć.
    private static let bundled = try! JSONDecoder().decode(
        Config.self, from: Data(contentsOf: Bundle.main.url(forResource: "services", withExtension: "json")!))

    init() {
        let cached = (try? Data(contentsOf: Self.cache.appendingPathComponent("services.json")))
            .flatMap { try? JSONDecoder().decode(Config.self, from: $0) }
            .flatMap { Self.bundled.allowsRemote($0) ? $0 : nil }
        config = cached ?? Self.bundled
    }

    private var lastRefresh = Date.distantPast

    /// Po powrocie do aplikacji: pobierz reguły, jeśli ostatnio ponad 6 h temu (aplikacja potrafi
    /// siedzieć w pamięci telefonu kilka dni, a poprawki reguł mają dotrzeć bez zamykania jej).
    func refreshIfStale() async {
        guard Date().timeIntervalSince(lastRefresh) > 6 * 3600 else { return }
        await refresh()
    }

    func refresh() async {
        lastRefresh = Date()
        guard let data = await Self.fetch("services.json"),
              let fresh = try? JSONDecoder().decode(Config.self, from: data),
              Self.bundled.allowsRemote(fresh) else { return }
        var files = ["services.json": data]
        for path in fresh.cssPaths {
            // wszystko albo nic, żeby kopia była spójna; niebezpieczny CSS = zostaje stara kopia
            guard let css = await Self.fetch(path), Config.isSafeCSS(String(decoding: css, as: UTF8.self)) else { return }
            files[path] = css
        }
        for (path, content) in files {
            let url = Self.cache.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? content.write(to: url, options: .atomic)
        }
        config = fresh
    }

    private static let engine = try! String(contentsOf: Bundle.main.url(forResource: "page", withExtension: "js")!, encoding: .utf8)

    /// Skrypt strony: lokalny page.js + dane (CSS i reguły) włączonych funkcji jako JSON.
    func pageScript(for service: Service) -> String {
        PageData(css: css(for: service), rules: service.hideRules(), stubServiceWorker: service.stubServiceWorker ?? false,
                 desktopPlatform: service.mode == .desktopBrowser)
            .script(engine: Self.engine)
    }

    /// CSS włączonych funkcji serwisu.
    func css(for service: Service) -> String {
        service.cssPaths().compactMap { path in
            (try? String(contentsOf: Self.cache.appendingPathComponent(path), encoding: .utf8)).flatMap { Config.isSafeCSS($0) ? $0 : nil }
                ?? (try? String(contentsOf: Bundle.main.bundleURL.appendingPathComponent(path), encoding: .utf8))
        }.joined(separator: "\n")
    }

    private static func fetch(_ path: String) async -> Data? {
        let request = URLRequest(url: remote.appendingPathComponent(path),
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}
