import SwiftUI
import WebKit

struct WebView: UIViewRepresentable {
    let service: Service
    let config: Config
    let script: String
    @Binding var external: URL?
    @Binding var topColor: UIColor
    let onExit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let conf = WKWebViewConfiguration()
        conf.websiteDataStore = .default() // zapamiętuje logowanie
        conf.allowsInlineMediaPlayback = true
        let desktop = service.mode == .desktop
        conf.defaultWebpagePreferences.preferredContentMode = desktop ? .desktop : .mobile
        // Bez "Safari" w nazwie przeglądarki Google może odmówić logowania.
        conf.applicationNameForUserAgent = desktop ? "Version/26.0 Safari/605.1.15" : "Version/26.0 Mobile/15E148 Safari/604.1"

        // Lokalny page.js z danymi z repo (CSS i reguły ukrywania).
        conf.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        let web = WKWebView(frame: .zero, configuration: conf)
        if service.mode == .desktopBrowser {
            web.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        }
        web.allowsBackForwardNavigationGestures = true
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        context.coordinator.web = web
        context.coordinator.watchURL(of: web)
        context.coordinator.watchColor(of: web)

        // Przeciągnięcie od lewej krawędzi, gdy strona nie ma już dokąd się cofnąć = powrót do Stop Scrolling.
        let edge = UIScreenEdgePanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.edgePan(_:)))
        edge.edges = .left
        edge.delegate = context.coordinator
        web.addGestureRecognizer(edge)

        // Pociągnięcie w dół na górze strony = odśwież.
        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.reload(_:)), for: .valueChanged)
        web.scrollView.refreshControl = refresh

        // Przytrzymanie dwoma palcami = "Zgłoś stronę" (budowa strony bez treści do schowka).
        let report = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.report(_:)))
        report.numberOfTouchesRequired = 2
        report.minimumPressDuration = 1
        report.delegate = context.coordinator
        web.addGestureRecognizer(report)

        web.load(URLRequest(url: service.url))
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, UIGestureRecognizerDelegate {
        var parent: WebView
        private var urlWatch: NSKeyValueObservation?
        private var colorWatch: NSKeyValueObservation?
        private var edgeStartedWithBack = false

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

        // Kolor tła strony (jasny lub ciemny) wypełnia pas pod zegarem.
        func watchColor(of web: WKWebView) {
            colorWatch = web.observe(\.underPageBackgroundColor, options: [.initial, .new]) { [weak self] web, _ in
                MainActor.assumeIsolated {
                    guard let self, let color = web.underPageBackgroundColor else { return }
                    self.parent.topColor = color
                }
            }
        }

        @objc func edgePan(_ gesture: UIScreenEdgePanGestureRecognizer) {
            guard let web = gesture.view as? WKWebView else { return }
            switch gesture.state {
            case .began:
                // Sprawdzone na starcie gestu: cofnięcie strony tym samym gestem nie może wyjść z serwisu.
                edgeStartedWithBack = web.canGoBack
            case .ended:
                if !edgeStartedWithBack && gesture.translation(in: web).x > 80 { parent.onExit() }
            default:
                break
            }
        }

        weak var web: WKWebView?

        @objc func reload(_ refresh: UIRefreshControl) {
            guard let web else { return refresh.endRefreshing() }
            web.reload()
        }

        private func stopRefreshing(_ web: WKWebView) { web.scrollView.refreshControl?.endRefreshing() }
        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) { stopRefreshing(web) }
        func webView(_ web: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { stopRefreshing(web) }
        func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            stopRefreshing(web)
        }

        private static let dumpScript = try! String(contentsOf: Bundle.main.url(forResource: "dump", withExtension: "js")!, encoding: .utf8)

        @objc func report(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let web = gesture.view as? WKWebView else { return }
            let ask = UIAlertController(title: "Zgłoś stronę",
                                        message: "Skopiować budowę tej strony do schowka? Bez tekstów, zdjęć i nazw kont. Wklej ją potem w czacie z Claude.",
                                        preferredStyle: .alert)
            ask.addAction(UIAlertAction(title: "Anuluj", style: .cancel))
            let script = Self.dumpScript
            ask.addAction(UIAlertAction(title: "Kopiuj", style: .default) { _ in
                // Osobny świat JS: strona nie widzi ani nie podmieni tego skryptu.
                web.evaluateJavaScript(script, in: nil, in: .defaultClient) { result in
                    MainActor.assumeIsolated {
                        let text = (try? result.get()) as? String ?? ""
                        UIPasteboard.general.string = text
                        let done = UIAlertController(title: text.isEmpty ? "Nie udało się" : "Skopiowano",
                                                     message: text.isEmpty ? nil : "\(text.split(separator: "\n").count) linii w schowku.",
                                                     preferredStyle: .alert)
                        done.addAction(UIAlertAction(title: "OK", style: .default))
                        Coordinator.present(done, from: web)
                    }
                }
            })
            Self.present(ask, from: web)
        }

        private static func present(_ alert: UIAlertController, from view: UIView) {
            var top = view.window?.rootViewController
            while let next = top?.presentedViewController { top = next }
            top?.present(alert, animated: true)
        }

        // Nasz gest działa razem z cofaniem strony wbudowanym w WKWebView.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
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
