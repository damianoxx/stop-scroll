import Charts
import SwiftUI

/// Kolory serwisów na wykresach (fioletowa paleta aplikacji).
let servicePalette: [Color] = [
    Color(red: 0.55, green: 0.36, blue: 0.96),
    Color(red: 0.93, green: 0.36, blue: 0.62),
    Color(red: 0.33, green: 0.56, blue: 0.98),
    Color(red: 0.98, green: 0.62, blue: 0.25),
]

/// Statystyki: ostatnie 7 dni w serwisach (z licznika aplikacji) i czas na całym telefonie (wpisywany).
struct StatsView: View {
    @EnvironmentObject var store: Store
    @State private var showPhoneEntry = false
    @State private var refresh = 0

    var body: some View {
        let services = store.config.services
        let days = Stats.lastDays(14, services: services.map(\.id))
        let thisWeek = Array(days.suffix(7))
        let lastWeek = Array(days.prefix(7))
        ScrollView {
            VStack(spacing: 14) {
                SummaryCard(now: thisWeek.reduce(0) { $0 + $1.total }, before: lastWeek.reduce(0) { $0 + $1.total })
                WeekChartCard(days: thisWeek, services: services)
                BreakdownCard(thisWeek: thisWeek, lastWeek: lastWeek, services: services)
                PhoneTimeCard(showEntry: $showPhoneEntry).id(refresh)
                Text("Czas w serwisach liczy Stop Scrolling na telefonie, tylko gdy serwis jest otwarty. Nic nie wychodzi poza telefon.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Statystyki")
        .sheet(isPresented: $showPhoneEntry, onDismiss: { refresh += 1 }) { PhoneTimeEntry() }
    }
}

/// Zielona strzałka w dół = mniej niż wcześniej (dobrze), pomarańczowa w górę = więcej.
struct ChangeChip: View {
    let change: Double?
    var body: some View {
        if let change {
            let down = change < 0
            Label(Stats.percentLabel(change), systemImage: down ? "arrow.down.right" : "arrow.up.right")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundStyle(down ? Color.green : Color.orange)
                .background((down ? Color.green : Color.orange).opacity(0.15), in: Capsule())
        } else {
            Text("za mało danych")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

private struct CardStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

private struct SummaryCard: View {
    let now: TimeInterval
    let before: TimeInterval
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ostatnie 7 dni w serwisach").font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.85))
            Text(now < 60 ? "0 min" : Usage.label(now))
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            HStack {
                Text("średnio \(Usage.label(now / 7)) dziennie").font(.footnote).foregroundStyle(.white.opacity(0.8))
                Spacer()
                ChangeChip(change: Stats.change(now: now, before: before))
                    .background(.white.opacity(0.9), in: Capsule())
            }
            Text("w porównaniu z poprzednimi 7 dniami").font(.caption).foregroundStyle(.white.opacity(0.7))
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Color(red: 0.77, green: 0.63, blue: 1.0), Color(red: 0.55, green: 0.36, blue: 0.96),
                                            Color(red: 0.35, green: 0.11, blue: 0.53)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

private struct WeekChartCard: View {
    let days: [Stats.Day]
    let services: [Service]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Dzień po dniu").font(.headline)
            Chart {
                ForEach(days) { day in
                    ForEach(services) { service in
                        BarMark(x: .value("Dzień", day.date, unit: .day),
                                y: .value("Minuty", (day.seconds[service.id] ?? 0) / 60))
                            .foregroundStyle(by: .value("Serwis", service.name))
                            .cornerRadius(5)
                    }
                }
            }
            .chartForegroundStyleScale(domain: services.map(\.name), range: Array(servicePalette.prefix(services.count)))
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
                }
            }
            .chartYAxisLabel("min")
            .chartLegend(position: .bottom, spacing: 12)
            .frame(height: 220)
        }
        .modifier(CardStyle())
    }
}

private struct BreakdownCard: View {
    let thisWeek: [Stats.Day]
    let lastWeek: [Stats.Day]
    let services: [Service]
    var body: some View {
        let totals = services.map { s in thisWeek.reduce(0) { $0 + ($1.seconds[s.id] ?? 0) } }
        let before = services.map { s in lastWeek.reduce(0) { $0 + ($1.seconds[s.id] ?? 0) } }
        let maxTotal = max(totals.max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 14) {
            Text("Gdzie spędzasz czas").font(.headline)
            ForEach(Array(services.enumerated()), id: \.element.id) { index, service in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Circle().fill(servicePalette[index % servicePalette.count]).frame(width: 10, height: 10)
                        Text(service.name).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(totals[index] < 60 ? "0 min" : Usage.label(totals[index])).font(.subheadline).monospacedDigit()
                        ChangeChip(change: Stats.change(now: totals[index], before: before[index]))
                    }
                    GeometryReader { geo in
                        Capsule().fill(Color(uiColor: .tertiarySystemFill))
                            .overlay(alignment: .leading) {
                                Capsule().fill(servicePalette[index % servicePalette.count])
                                    .frame(width: geo.size.width * totals[index] / maxTotal)
                            }
                    }
                    .frame(height: 8)
                }
            }
        }
        .modifier(CardStyle())
    }
}

private struct WeekEntry: Identifiable {
    let week: Date
    let minutes: Int
    var id: Date { week }
}

/// Czas na całym telefonie: tygodniowa średnia dzienna wpisana z Ustawień, wykres i zmiana procentowa.
private struct PhoneTimeCard: View {
    @Binding var showEntry: Bool
    var body: some View {
        let history = PhoneTime.history(8)
        let entered = history.compactMap { entry in entry.minutes.map { WeekEntry(week: entry.week, minutes: $0) } }
        let change = entered.count >= 2
            ? Stats.change(now: Double(entered[entered.count - 1].minutes), before: Double(entered[entered.count - 2].minutes))
            : nil
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Czas na całym telefonie", systemImage: "iphone").font(.headline)
                Spacer()
                ChangeChip(change: change)
            }
            if entered.isEmpty {
                Text("Wpisz średnią dzienną z tego tygodnia, a tu pojawi się wykres i to, o ile procent spada Twój czas na telefonie.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Chart(entered) { entry in
                    BarMark(x: .value("Tydzień", entry.week, unit: .weekOfYear),
                            y: .value("Godziny dziennie", Double(entry.minutes) / 60))
                        .foregroundStyle(LinearGradient(colors: [Color(red: 0.77, green: 0.63, blue: 1.0), Color(red: 0.55, green: 0.36, blue: 0.96)],
                                                        startPoint: .top, endPoint: .bottom))
                        .cornerRadius(6)
                        .annotation(position: .top) {
                            Text(Usage.label(Double(entry.minutes) * 60)).font(.caption2).foregroundStyle(.secondary)
                        }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .weekOfYear)) { _ in
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    }
                }
                .chartYAxisLabel("h / dzień")
                .frame(height: 180)
            }
            Button { showEntry = true } label: {
                Label(PhoneTime.get(week: Date()) == nil ? "Wpisz ten tydzień" : "Popraw ten tydzień", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(.purple)
            Text("iOS nie pozwala aplikacjom z darmowym Apple ID same czytać Czasu przed ekranem, dlatego wpisujesz go raz w tygodniu (10 sekund).")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .modifier(CardStyle())
    }
}

/// Wpis średniej dziennej z Ustawień → Czas przed ekranem.
struct PhoneTimeEntry: View {
    @Environment(\.dismiss) private var dismiss
    @State private var lastWeek = false
    @State private var hours = 3
    @State private var minutes = 0

    private var week: Date {
        lastWeek ? PhoneTime.calendar.date(byAdding: .weekOfYear, value: -1, to: Date())! : Date()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Tydzień", selection: $lastWeek) {
                        Text("Ten tydzień").tag(false)
                        Text("Poprzedni").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    HStack(spacing: 0) {
                        Picker("Godziny", selection: $hours) {
                            ForEach(0..<17) { Text("\($0) h").tag($0) }
                        }
                        Picker("Minuty", selection: $minutes) {
                            ForEach(Array(stride(from: 0, to: 60, by: 5)), id: \.self) { Text("\($0) min").tag($0) }
                        }
                    }
                    .pickerStyle(.wheel)
                    .frame(height: 150)
                } header: {
                    Text("Średnio dziennie")
                } footer: {
                    Text("Gdzie to znaleźć: Ustawienia → Czas przed ekranem → Pokaż całą aktywność → Tydzień. Wpisz \"Średnio dziennie\".")
                }
            }
            .navigationTitle("Czas na telefonie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Anuluj") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Zapisz") {
                        PhoneTime.set(dailyMinutes: hours * 60 + minutes, week: week)
                        dismiss()
                    }
                }
            }
            .onAppear(perform: load)
            .onChange(of: lastWeek) { _, _ in load() }
        }
        .presentationDetents([.medium, .large])
    }

    private func load() {
        guard let saved = PhoneTime.get(week: week) else { return }
        hours = saved / 60
        minutes = saved % 60 - saved % 5
    }
}
