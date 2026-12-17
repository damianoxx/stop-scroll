import SwiftUI

@main
struct StopScrollApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(store)
                .task { await store.refresh() }
        }
    }
}

enum Route: Hashable {
    case service(String)
    case settings
}

struct HomeView: View {
    @EnvironmentObject var store: Store
    @State private var path: [Route] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(store.config.services) { service in
                        NavigationLink(service.name, value: Route.service(service.id))
                    }
                }
                Section {
                    NavigationLink("Ustawienia", value: Route.settings)
                }
            }
            .navigationTitle("Stop Scroll")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .service(let id):
                    if let service = store.config.services.first(where: { $0.id == id }) {
                        ServiceView(service: service)
                    }
                case .settings:
                    SettingsView()
                }
            }
        }
        // stopscroll://instagram otwiera od razu Instagram (np. ze Skrótu przy ikonie Instagrama).
        // Gdy ten serwis jest już otwarty, zostaje tam, gdzie był.
        .onOpenURL { url in
            guard let id = url.host, store.config.services.contains(where: { $0.id == id }) else { return }
            if path.first != .service(id) { path = [.service(id)] }
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        List {
            ForEach(store.config.services) { service in
                Section {
                    ForEach(service.features) { feature in
                        SettingToggle(title: feature.name, key: Prefs.key(service, feature))
                    }
                } header: {
                    Text(service.name + ": ukrywaj")
                }
            }
            Section {
                SettingToggle(title: "Pytaj przed otwarciem linków", key: Prefs.askLinks)
            } footer: {
                Text("Zmiany działają po ponownym otwarciu serwisu.")
            }
        }
        .navigationTitle("Ustawienia")
    }
}

struct SettingToggle: View {
    let title: String
    @AppStorage var isOn: Bool

    init(title: String, key: String) {
        self.title = title
        _isOn = AppStorage(wrappedValue: true, key)
    }

    var body: some View { Toggle(title, isOn: $isOn) }
}

struct ServiceView: View {
    @EnvironmentObject var store: Store
    let service: Service
    @State private var external: URL?
    @State private var topColor: UIColor = .systemBackground
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // Bez paska aplikacji: wygląda jak zwykły Instagram. Powrót: przeciągnięcie od lewej krawędzi,
        // gdy strona nie ma już dokąd się cofnąć. Pas pod zegarem ma kolor strony.
        WebView(service: service, config: store.config, script: store.pageScript(for: service),
                external: $external, topColor: $topColor, onExit: { dismiss() })
            .ignoresSafeArea(edges: .bottom)
            .background(Color(uiColor: topColor).ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .alert("Otworzyć poza aplikacją?",
                   isPresented: Binding(get: { external != nil }, set: { if !$0 { external = nil } }),
                   presenting: external) { url in
                Button("Anuluj", role: .cancel) {}
                Button("Otwórz w Safari") { UIApplication.shared.open(url) }
            } message: { url in
                Text(url.absoluteString)
            }
    }
}
