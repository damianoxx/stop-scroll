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
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [Route] = []
    @State private var openedByURL = false
    @State private var wasInBackground = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(store.config.services) { service in
                        NavigationLink(value: Route.service(service.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(service.name)
                                Text("Dziś: " + Usage.label(Usage.today(service.id)))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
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
            openedByURL = true
            guard let id = url.host, store.config.services.contains(where: { $0.id == id }) else { return }
            if path.first != .service(id) { path = [.service(id)] }
        }
        // Otwarcie z ikony Stop Scroll (bez adresu stopscroll://) = ekran startowy, nie ostatni serwis.
        // Adres przychodzi chwilę po wejściu na pierwszy plan, więc czekamy na niego pół sekundy.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                wasInBackground = true
                openedByURL = false
            } else if phase == .active && wasInBackground {
                wasInBackground = false
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    if !openedByURL { path = [] }
                    openedByURL = false
                }
            }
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
                SettingToggle(title: "Pauza przed otwarciem (\(Pause.seconds) s)", key: Pause.key)
            } header: {
                Text("Ogólne")
            } footer: {
                Text("""
                Zmiany działają po ponownym otwarciu serwisu.
                Gesty w serwisie: od lewej krawędzi = cofnij (na pierwszej stronie: powrót tutaj), \
                pociągnij w dół = odśwież, przytrzymaj dwoma palcami = zgłoś stronę.
                """)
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
    @Environment(\.scenePhase) private var scenePhase
    @State private var paused = Prefs.isOn(Pause.key)
    @State private var activeSince: Date?
    @State private var leftAt: Date?
    private let tick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        // Bez paska aplikacji: wygląda jak zwykły Instagram. Powrót: przeciągnięcie od lewej krawędzi,
        // gdy strona nie ma już dokąd się cofnąć. Pas pod zegarem ma kolor strony.
        ZStack {
            WebView(service: service, config: store.config, script: store.pageScript(for: service),
                    external: $external, topColor: $topColor, onExit: { dismiss() })
                .ignoresSafeArea(edges: .bottom)
                .background(Color(uiColor: topColor).ignoresSafeArea())
            if paused {
                PauseView(serviceName: service.name, onDone: {
                    paused = false
                    activeSince = Date()
                }, onBack: { dismiss() })
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        // Licznik czasu: liczy tylko, gdy serwis jest na ekranie, aplikacja aktywna i nie ma pauzy.
        .onAppear { if !paused { activeSince = Date() } }
        .onDisappear { countTime() }
        .onReceive(tick) { _ in
            countTime()
            if !paused && scenePhase == .active { activeSince = Date() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                if let leftAt, Date().timeIntervalSince(leftAt) >= Pause.awayToAskAgain, Prefs.isOn(Pause.key) {
                    paused = true
                }
                leftAt = nil
                if !paused { activeSince = Date() }
            case .background:
                countTime()
                leftAt = Date()
            default:
                countTime()
            }
        }
        .alert("Otworzyć poza aplikacją?",
               isPresented: Binding(get: { external != nil }, set: { if !$0 { external = nil } }),
               presenting: external) { url in
            Button("Anuluj", role: .cancel) {}
            Button("Otwórz w Safari") { UIApplication.shared.open(url) }
        } message: { url in
            Text(url.absoluteString)
        }
    }

    private func countTime() {
        guard let start = activeSince else { return }
        Usage.add(Date().timeIntervalSince(start), to: service.id)
        activeSince = nil
    }
}

/// Pauza przed otwarciem: 5 s i odpowiedź na pytanie (dowolna, min. 10 liter). Po angielsku.
struct PauseView: View {
    let serviceName: String
    let onDone: () -> Void
    let onBack: () -> Void
    @State private var left = Pause.seconds
    @State private var answer = ""
    @FocusState private var focused: Bool

    private var hint: String {
        if left > 0 { return "Wait \(left) s" }
        let letters = answer.filter(\.isLetter).count
        return letters < Pause.minLetters ? "At least \(Pause.minLetters) letters (\(letters)/\(Pause.minLetters))" : " "
    }

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "wind")
                .font(.system(size: 44))
                .foregroundStyle(.purple)
            Text("Take a breath")
                .font(.largeTitle.bold())
            Text("Why are you opening \(serviceName)?")
                .font(.title3)
                .multilineTextAlignment(.center)
            TextField("Type your reason…", text: $answer, axis: .vertical)
                .lineLimit(1...3)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
            Text(hint)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button(action: onDone) {
                Text(left > 0 ? "\(left)" : "Continue")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(.purple)
            .disabled(left > 0 || !Pause.isValid(answer))
            Button("Not now", action: onBack)
                .tint(.secondary)
            Spacer()
            Spacer()
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .onAppear { focused = true }
        .task {
            while left > 0 {
                try? await Task.sleep(for: .seconds(1))
                left -= 1
            }
        }
    }
}
