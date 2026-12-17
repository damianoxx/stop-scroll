import SwiftUI

@main
struct StopScrollApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(store)
                .tint(.purple)
                .task { await store.refresh() }
        }
    }
}

enum Route: Hashable {
    case service(String)
    case settings
    case stats
}

// MARK: - Ekran startowy

struct HomeView: View {
    @EnvironmentObject var store: Store
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [Route] = []
    @State private var openedByURL = false
    @State private var wasInBackground = false
    @State private var askStudyOff = false
    @AppStorage(Pause.studyUntilKey) private var studyUntil: Double = 0
    @AppStorage(Pause.nightKey) private var night = true

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 14) {
                    NavigationLink(value: Route.stats) { TodayCard(services: store.config.services) }
                        .buttonStyle(.plain)
                    ForEach(store.config.services) { service in
                        NavigationLink(value: Route.service(service.id)) { ServiceCard(service: service) }
                            .buttonStyle(.plain)
                    }
                    StudyCard(studyUntil: studyUntil, askOff: $askStudyOff)
                    NightCard(isOn: $night)
                    NavigationLink(value: Route.settings) {
                        RowCard(icon: "gearshape.fill", title: "Ustawienia", subtitle: "Co ukrywać, linki, pauza, gesty")
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Stop Scrolling")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .service(let id):
                    if let service = store.config.services.first(where: { $0.id == id }) {
                        // Bez .id SwiftUI użyłby tego samego ekranu (i przeglądarki z Instagramem) dla YouTube.
                        ServiceView(service: service).id(id)
                    }
                case .settings:
                    SettingsView()
                case .stats:
                    StatsView()
                }
            }
            .sheet(isPresented: $askStudyOff) { StudyOffSheet() }
        }
        // stopscroll://instagram otwiera od razu Instagram (np. ze Skrótu). Gdy jest już otwarty, zostaje tam, gdzie był.
        .onOpenURL { url in
            openedByURL = true
            guard let id = url.host, store.config.services.contains(where: { $0.id == id }) else { return }
            if path.first != .service(id) { path = [.service(id)] }
        }
        // Otwarcie z ikony aplikacji (bez adresu stopscroll://) = ekran startowy, nie ostatni serwis.
        // Adres przychodzi chwilę po wejściu na pierwszy plan, więc czekamy na niego pół sekundy.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                wasInBackground = true
                openedByURL = false
            } else if phase == .active && wasInBackground {
                wasInBackground = false
                Task { await store.refreshIfStale() }
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    if !openedByURL { path = [] }
                    openedByURL = false
                }
            }
        }
    }
}

private extension View {
    func card() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

private let purpleGradient = LinearGradient(colors: [Color(red: 0.77, green: 0.63, blue: 1.0),
                                                     Color(red: 0.55, green: 0.36, blue: 0.96),
                                                     Color(red: 0.35, green: 0.11, blue: 0.53)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing)

struct IconBadge: View {
    let icon: String
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 42, height: 42)
            .background(purpleGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct RowCard: View {
    let icon: String
    let title: String
    let subtitle: String
    var body: some View {
        HStack(spacing: 14) {
            IconBadge(icon: icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .card()
    }
}

struct TodayCard: View {
    let services: [Service]
    var body: some View {
        // Co 30 s odśwież liczby (licznik czasu zapisuje się co 30 s).
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let total = services.reduce(0) { $0 + Usage.today($1.id) }
            VStack(alignment: .leading, spacing: 6) {
                Text("Dziś w serwisach").font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.85))
                Text(total < 60 ? "0 min" : Usage.label(total)).font(.system(size: 38, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                let days = Stats.lastDays(14, services: services.map(\.id))
                let change = Stats.change(now: days.suffix(7).reduce(0) { $0 + $1.total },
                                          before: days.prefix(7).reduce(0) { $0 + $1.total })
                HStack {
                    Text(change.map { "Tydzień: " + Stats.percentLabel($0) + " vs poprzedni" } ?? "Bez limitu, tylko licznik.")
                        .font(.footnote).foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    Label("Statystyki", systemImage: "chart.bar.fill")
                        .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(purpleGradient, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
    }
}

struct ServiceCard: View {
    let service: Service
    private var icon: String {
        switch service.id {
        case "instagram": return "camera.fill"
        case "youtube": return "play.rectangle.fill"
        case "snapchat": return "bubble.left.and.bubble.right.fill"
        default: return "globe"
        }
    }
    var body: some View {
        RowCard(icon: icon, title: service.name, subtitle: "Dziś: " + Usage.label(Usage.today(service.id)))
    }
}

struct StudyCard: View {
    let studyUntil: Double
    @Binding var askOff: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let end = Date(timeIntervalSince1970: studyUntil)
            let active = end > context.date
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    IconBadge(icon: "book.fill")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(active ? "Tryb nauki włączony" : "Tryb nauki").font(.headline)
                        Text(active ? "Do \(end.formatted(date: .omitted, time: .shortened)) · zostało \(Usage.label(end.timeIntervalSince(context.date)))"
                                    : "5 godzin: każdy serwis z pauzą \(Pause.Kind.study.seconds) s")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                if active {
                    Button("Wyłącz przed czasem…") { askOff = true }
                        .buttonStyle(.bordered)
                } else {
                    Button { Pause.startStudy() } label: {
                        Text("Włącz na 5 h").frame(maxWidth: .infinity).padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .card()
        }
    }
}

struct NightCard: View {
    @Binding var isOn: Bool
    var body: some View {
        HStack(spacing: 14) {
            IconBadge(icon: "moon.stars.fill")
            Toggle(isOn: $isOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pora snu").font(.headline)
                    Text("0:00–6:00: pauza \(Pause.Kind.night.seconds) s zamiast \(Pause.Kind.normal.seconds) s")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .card()
    }
}

/// Wyłączenie trybu nauki przed czasem: trzeba napisać min. 30 liter.
struct StudyOffSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("Napisz, dlaczego chcesz wyłączyć tryb nauki przed czasem.")
                    .font(.headline)
                TextEditor(text: $reason)
                    .frame(minHeight: 150)
                    .padding(8)
                    .background(Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text("\(Pause.letters(reason))/\(Pause.studyOffLetters) liter")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button {
                    if Pause.stopStudy(reason: reason) { dismiss() }
                } label: {
                    Text("Wyłącz tryb nauki").frame(maxWidth: .infinity).padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .disabled(Pause.letters(reason) < Pause.studyOffLetters)
                Spacer()
            }
            .padding()
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Wyłącz tryb nauki")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Anuluj") { dismiss() } }
            }
        }
    }
}

// MARK: - Ustawienia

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
                SettingToggle(title: "Pauza przed otwarciem (\(Pause.Kind.normal.seconds) s)", key: Pause.key)
                SettingToggle(title: "Pora snu 0:00–6:00 (pauza \(Pause.Kind.night.seconds) s)", key: Pause.nightKey)
            } header: {
                Text("Ogólne")
            } footer: {
                Text("""
                Zmiany działają po ponownym otwarciu serwisu.
                Gesty w serwisie: od lewej krawędzi = cofnij (na pierwszej stronie: powrót do Stop Scrolling), \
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

// MARK: - Serwis

struct ServiceView: View {
    @EnvironmentObject var store: Store
    let service: Service
    @State private var external: URL?
    @State private var topColor: UIColor = .systemBackground
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var pause = Pause.current()
    @State private var activeSince: Date?
    @State private var leftAt: Date?
    private let tick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        // Bez paska aplikacji: wygląda jak zwykły Instagram. Powrót: przeciągnięcie od lewej krawędzi,
        // gdy strona nie ma już dokąd się cofnąć. Pas pod zegarem ma kolor strony.
        ZStack {
            WebView(service: service, config: store.config, script: store.pageScript(for: service),
                    external: $external, topColor: $topColor, onExit: { dismiss() })
                // Instagram i YouTube same omijają pasek Home; Snapchat (strona komputerowa) nie,
                // więc tam przeglądarka kończy się nad paskiem, żeby pole wiadomości było widoczne.
                .ignoresSafeArea(edges: service.mode == .desktopBrowser ? [] : .bottom)
                .background(Color(uiColor: topColor).ignoresSafeArea())
            if let pause {
                PauseView(kind: pause, serviceName: service.name, onDone: {
                    self.pause = nil
                    activeSince = Date()
                }, onBack: { dismiss() })
                .id(pause) // nowa pauza = nowe odliczanie
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        // Licznik czasu: liczy tylko, gdy serwis jest na ekranie, aplikacja aktywna i nie ma pauzy.
        .onAppear { if pause == nil { activeSince = Date() } }
        .onDisappear { countTime() }
        .onReceive(tick) { _ in
            countTime()
            if pause == nil && scenePhase == .active { activeSince = Date() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                if let leftAt, Date().timeIntervalSince(leftAt) >= Pause.awayLimit(), let kind = Pause.current() {
                    pause = kind
                }
                leftAt = nil
                if pause == nil { activeSince = Date() }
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
            Button(url.scheme?.hasPrefix("http") == true ? "Otwórz w Safari" : "Otwórz aplikację") { UIApplication.shared.open(url) }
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

/// Pauza przed otwarciem (po angielsku): odliczanie i odpowiedź na pytanie (dowolna, min. 10 liter).
struct PauseView: View {
    let kind: Pause.Kind
    let serviceName: String
    let onDone: () -> Void
    let onBack: () -> Void
    @State private var left: Int
    @State private var answer = ""
    @FocusState private var focused: Bool

    init(kind: Pause.Kind, serviceName: String, onDone: @escaping () -> Void, onBack: @escaping () -> Void) {
        self.kind = kind
        self.serviceName = serviceName
        self.onDone = onDone
        self.onBack = onBack
        _left = State(initialValue: kind.seconds)
    }

    private var icon: String {
        switch kind {
        case .normal: return "wind"
        case .night: return "moon.stars.fill"
        case .study: return "book.fill"
        }
    }

    private var title: String {
        switch kind {
        case .normal: return "Take a breath"
        case .night: return "It's late"
        case .study: return "Study mode is on"
        }
    }

    private var subtitle: String? {
        switch kind {
        case .normal: return nil
        case .night: return "Maybe it's time to sleep?"
        case .study: return "Focus first. Do you really need this now?"
        }
    }

    private var hint: String {
        if left > 0 { return "Wait \(left) s" }
        let letters = Pause.letters(answer)
        return letters < Pause.minLetters ? "At least \(Pause.minLetters) letters (\(letters)/\(Pause.minLetters))" : " "
    }

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 44))
                .foregroundStyle(.purple)
            Text(title)
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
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
