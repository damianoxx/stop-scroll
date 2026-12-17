import SwiftUI
import WebKit

struct WebView: UIViewRepresentable {
    let service: Service
    let config: Config
    let css: String
    @Binding var external: URL?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let conf = WKWebViewConfiguration()
        conf.websiteDataStore = .default() // zapamiętuje logowanie
        conf.allowsInlineMediaPlayback = true
        let desktop = service.mode == .desktop
        conf.defaultWebpagePreferences.preferredContentMode = desktop ? .desktop : .mobile
        // Bez "Safari" w nazwie przeglądarki Google może odmówić logowania.
        conf.applicationNameForUserAgent = desktop ? "Version/26.0 Safari/605.1.15" : "Version/26.0 Mobile/15E148 Safari/604.1"

        // Lokalny skrypt aplikacji wstawia CSS jako tekst. adoptedStyleSheets omija blokady CSP stron.
        let literal = String(decoding: try! JSONEncoder().encode(css), as: UTF8.self)
        let js = """
        (() => {
          const s = new CSSStyleSheet();
          s.replaceSync(\(literal));
          const add = () => { if (!document.adoptedStyleSheets.includes(s)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, s]; };
          add();
          setInterval(add, 1000);
        })();
        """
        conf.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        let web = WKWebView(frame: .zero, configuration: conf)
        web.allowsBackForwardNavigationGestures = true
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        context.coordinator.watchURL(of: web)
        web.load(URLRequest(url: service.url))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: WebView
        private var urlWatch: NSKeyValueObservation?

        init(_ parent: WebView) { self.parent = parent }

        // Instagram i YouTube zmieniają adres bez przeładowania strony.
        func watchURL(of web: WKWebView) {
            urlWatch = web.observe(\.url) { [weak self] web, _ in
                MainActor.assumeIsolated {
                    guard let self, let url = web.url, let to = self.parent.service.redirect(url) else { return }
                    web.load(URLRequest(url: to))
                }
            }
        }

        func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // Ramki wewnątrz strony (np. odtwarzacz) nie są wyjściem z aplikacji.
            guard let url = action.request.url, action.targetFrame?.isMainFrame ?? true else {
                return decisionHandler(.allow)
            }
            if let to = parent.service.redirect(url) {
                decisionHandler(.cancel)
                web.load(URLRequest(url: to))
            } else if parent.config.isAllowed(url, in: parent.service) {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
                if Prefs.isOn(Prefs.askLinks) { parent.external = url } else { UIApplication.shared.open(url) }
            }
        }

        // Linki "otwórz w nowym oknie": ładuj tutaj, wtedy przechodzą przez sprawdzenie wyżej.
        func webView(_ web: WKWebView, createWebViewWith conf: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let scheme = action.request.url?.scheme, scheme.hasPrefix("http") { web.load(action.request) }
            return nil
        }

        // Aparat i mikrofon tylko dla stron tego serwisu (iOS i tak zapyta za pierwszym razem).
        func webView(_ web: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                     decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            decisionHandler(Config.matches(origin.host, parent.service.domains) ? .grant : .deny)
        }
    }
}
