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

struct HomeView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.config.services) { service in
                        NavigationLink(service.name) { ServiceView(service: service) }
                    }
                }
                Section {
                    NavigationLink("Ustawienia") { SettingsView() }
                }
            }
            .navigationTitle("Stop Scroll")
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

    var body: some View {
        WebView(service: service, config: store.config, css: store.css(for: service), external: $external)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(service.name)
            .navigationBarTitleDisplayMode(.inline)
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
