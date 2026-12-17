import Foundation

/// services.json i CSS: najpierw ostatnia pobrana kopia, potem wbudowana. Przy starcie pobiera nowe z repo.
@MainActor
final class Store: ObservableObject {
    @Published var config: Config

    private static let remote = URL(string: "https://raw.githubusercontent.com/damianoxx/stop-scroll/main/")!
    private static let cache = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("rules")

    init() {
        let cached = (try? Data(contentsOf: Self.cache.appendingPathComponent("services.json")))
            .flatMap { try? JSONDecoder().decode(Config.self, from: $0) }
        let bundled = Bundle.main.url(forResource: "services", withExtension: "json")!
        config = cached ?? (try! JSONDecoder().decode(Config.self, from: Data(contentsOf: bundled)))
    }

    func refresh() async {
        guard let data = await Self.fetch("services.json"),
              let fresh = try? JSONDecoder().decode(Config.self, from: data) else { return }
        var files = ["services.json": data]
        for path in fresh.cssPaths {
            guard let css = await Self.fetch(path) else { return } // wszystko albo nic, żeby kopia była spójna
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
        let data = PageData(css: css(for: service), rules: service.hideRules(),
                            stubServiceWorker: service.stubServiceWorker ?? false)
        let json = String(decoding: try! JSONEncoder().encode(data), as: UTF8.self)
        return "(function () {\nconst STOPSCROLL_DATA = \(json);\n\(Self.engine)\n})();"
    }

    /// CSS włączonych funkcji serwisu.
    func css(for service: Service) -> String {
        service.cssPaths().compactMap { path in
            (try? String(contentsOf: Self.cache.appendingPathComponent(path), encoding: .utf8))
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
