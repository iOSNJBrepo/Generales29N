import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject var store: ElectionStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var live: LiveActivityManager
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = 0

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                tabs
                    .tabBarMinimizeBehavior(.onScrollDown)
                    .tabViewBottomAccessory { MiniStatusBar() }
            } else {
                tabs
            }
        }
        .onChange(of: settings.chamber) { _, _ in store.contextChanged() }
        .onChange(of: settings.scope) { _, _ in store.contextChanged() }
        .onChange(of: settings.provider) { _, _ in store.contextChanged() }
        .onChange(of: scenePhase) { _, phase in store.handle(phase) }
        .onAppear {
            store.handle(.active)
            if settings.remotePushEnabled { UIApplication.shared.registerForRemoteNotifications() }
        }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            MainResultsTab()
                .tabItem { Label("Resultados", systemImage: "chart.bar.fill") }
                .tag(0)
            TerritoriesView()
                .tabItem { Label("Territorios", systemImage: "map") }
                .tag(1)
            PactsView()
                .tabItem { Label("Pactos", systemImage: "person.3.sequence.fill") }
                .tag(2)
            PressView()
                .tabItem { Label("Directo", systemImage: "video.fill") }
                .tag(3)
            SettingsView(inTab: true)
                .tabItem { Label("Ajustes", systemImage: "gearshape") }
                .tag(4)
        }
    }
}

struct ChamberPicker: View {
    @EnvironmentObject var settings: AppSettings
    var body: some View {
        Picker("Cámara", selection: $settings.chamber) {
            ForEach(Chamber.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

struct MainResultsTab: View {
    @EnvironmentObject var store: ElectionStore
    @EnvironmentObject var settings: AppSettings
    @State private var showScopes = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ChamberPicker()

                    Button { showScopes = true } label: {
                        HStack {
                            Image(systemName: "mappin.and.ellipse")
                            Text(settings.scope.name).fontWeight(.semibold)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down").font(.caption)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .contentShape(Capsule())
                        .glassCapsule()
                    }
                    .buttonStyle(.plain)

                    if let e = store.error {
                        Label(e, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    }

                    if let s = store.snapshot {
                        ResultsView(snapshot: s)
                    } else if store.isLoading {
                        ProgressView("Cargando…").padding(40)
                    } else {
                        ContentUnavailableView("Sin datos todavía", systemImage: "chart.bar.xaxis",
                                               description: Text("Desliza hacia abajo para actualizar o revisa la fuente de datos en Ajustes."))
                    }
                }
                .padding()
            }
            .refreshable { await store.refresh(reason: .manual) }
            .navigationTitle("Elecciones 29N")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if store.isLoading { ProgressView() }
                }
            }
            .sheet(isPresented: $showScopes) {
                ScopePickerView()
                    .environmentObject(store).environmentObject(settings)
            }
        }
    }
}

// MARK: - Resultados

struct ResultsView: View {
    let snapshot: ElectionSnapshot
    var showLiveActivity: Bool = true
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let pre = snapshot.isPreResults
        let table = snapshot.seatsTable(use2023: pre)
        let tableTotal = pre ? max(table.reduce(0) { $0 + $1.seats }, 1) : snapshot.totalSeatsForDisplay
        VStack(spacing: 14) {
            StatusCard(s: snapshot)

            if snapshot.parties.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(snapshot.phase == "embargo" ? "Datos en embargo hasta el cierre de los colegios." :
                                "El escrutinio empieza a las 20:00; los primeros resultados llegan hacia las 21:00.",
                              systemImage: "clock")
                        if let note = snapshot.seatsNote {
                            Text(note).font(.subheadline.bold())
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                if !table.isEmpty {
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(pre ? "Reparto de 2023 (referencia)" : "Reparto de escaños").font(.headline)
                                Spacer()
                                Text("Mayoría: \(tableTotal / 2 + 1)").font(.caption).foregroundStyle(.secondary)
                            }
                            if tableTotal >= 20 {
                                HemicycleView(parties: table, totalSeats: tableTotal)
                                    .frame(maxWidth: .infinity)
                            }
                            SeatBar(parties: table, total: tableTotal, majority: tableTotal / 2 + 1)
                            if pre {
                                Text("Aún no hay votos escrutados: se muestran los escaños de julio de 2023.")
                                    .font(.caption2).foregroundStyle(.secondary)
                            } else if let note = snapshot.seatsNote {
                                Text(note).font(.caption2).foregroundStyle(.secondary)
                            } else if !snapshot.seatsOfficial && snapshot.countedPct < 100 {
                                Text("Escaños provisionales según el escrutinio en curso.").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Card {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(pre ? "Candidaturas (\(snapshot.parties.count))" : "Resultados por candidatura")
                            .font(.headline).padding(.bottom, 4)
                        let list = snapshot.sortedParties
                        let maxPct = list.map { pre ? ($0.previousPct ?? 0) : $0.pct }.max() ?? 100
                        ForEach(list) { p in
                            PartyRow(p: p, maxPct: maxPct, preview: pre,
                                     favorite: settings.isFavorite(p))
                            if p.id != list.last?.id { Divider() }
                        }
                    }
                }
            }

            if !snapshot.candidates.isEmpty {
                CandidatesCard(s: snapshot)
            } else if snapshot.chamber == .senado && !snapshot.parties.isEmpty {
                Card {
                    Label("Elige una provincia en Territorios para ver los candidatos al Senado y sus votos.",
                          systemImage: "person.text.rectangle")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if !pre && !snapshot.parties.isEmpty {
                CompareCard(s: snapshot)
            }

            TurnoutCard(s: snapshot)
            TotalsCard(s: snapshot)
            if showLiveActivity { LiveActivityCard(s: snapshot) }

            Text(snapshot.source)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Resultados provisionales sin validez jurídica hasta el escrutinio general de las Juntas Electorales.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        if #available(iOS 26.0, *) {
            content
                .padding(16)
                .frame(maxWidth: .infinity)
                .glassEffect(.regular, in: .rect(cornerRadius: 26))
        } else {
            content
                .padding(14)
                .frame(maxWidth: .infinity)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

extension View {
    /// Vidrio interactivo en iOS 26; material fino en versiones anteriores.
    @ViewBuilder func glassCapsule() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            self.background(.thinMaterial, in: Capsule())
        }
    }

    @ViewBuilder func prominentGlassButton(tint: Color) -> some View {
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glassProminent).tint(tint)
        } else {
            self.buttonStyle(.borderedProminent).tint(tint)
        }
    }
}

/// Resumen compacto que acompaña a la barra de pestañas (iOS 26).
struct MiniStatusBar: View {
    @EnvironmentObject var store: ElectionStore
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        if let s = store.snapshot {
            HStack(spacing: 10) {
                Text(s.isPreResults ? (s.turnoutPct.map { "Part. \(Fmt.pct($0, decimals: 1))" } ?? s.chamber.title)
                                    : "\(Fmt.pct(s.countedPct, decimals: 1))")
                    .font(.subheadline.bold()).monospacedDigit()
                if !s.isPreResults {
                    ForEach(Array(s.sortedParties.prefix(3))) { p in
                        HStack(spacing: 3) {
                            Circle().fill(Color(hex: p.colorHex ?? PartyColors.hex(for: p.acronym))).frame(width: 7, height: 7)
                            Text("\(p.acronym) \(p.seats)").font(.caption.bold()).lineLimit(1)
                        }
                    }
                } else {
                    Text(s.scopeName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(s.updatedAt, style: .time).font(.caption2).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
        } else {
            Text("Elecciones 29N").font(.subheadline.bold())
        }
    }
}

struct StatusCard: View {
    let s: ElectionSnapshot
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading) {
                        Text("Escrutado").font(.caption).foregroundStyle(.secondary)
                        Text(Fmt.pct(s.countedPct)).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                    }
                    Spacer()
                    if s.isSimulation {
                        Text("SIMULACIÓN").font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Color.purple.opacity(0.2), in: Capsule())
                    }
                    VStack(alignment: .trailing) {
                        Text("Actualizado").font(.caption).foregroundStyle(.secondary)
                        Text(s.updatedAt, style: .time).font(.headline).monospacedDigit()
                    }
                }
                if !s.phase.isEmpty {
                    Label(s.phase, systemImage: "clock.badge.checkmark").font(.caption).foregroundStyle(.secondary)
                }
                ProgressView(value: min(100, s.countedPct), total: 100)
                if let c = s.countedTables, let t = s.totalTables, t > 0 {
                    Text("\(Fmt.int(c)) de \(Fmt.int(t)) mesas").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct PartyRow: View {
    let p: PartyResult
    let maxPct: Double
    var preview: Bool = false
    var favorite: Bool = false

    var body: some View {
        let color = Color(hex: p.colorHex ?? PartyColors.hex(for: p.acronym))
        let shownPct = preview ? (p.previousPct ?? 0) : p.pct
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 6, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if favorite { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow) }
                    Text(p.acronym).font(.subheadline.bold()).lineLimit(1)
                }
                if p.name != p.acronym {
                    Text(p.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                GeometryReader { g in
                    Capsule().fill(color.opacity(preview ? 0.35 : 0.7))
                        .frame(width: max(2, g.size.width * CGFloat(shownPct / max(maxPct, 1))))
                }
                .frame(height: 4)
            }
            Spacer(minLength: 8)
            if preview {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("2023").font(.caption2).foregroundStyle(.secondary)
                    Text(p.previousPct.map { Fmt.pct($0) } ?? "nueva").font(.subheadline).monospacedDigit()
                }
                Text(p.previousSeats.map { "\($0)" } ?? "–")
                    .font(.title3.bold()).monospacedDigit().foregroundStyle(.secondary)
                    .frame(minWidth: 40)
            } else {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Fmt.pct(p.pct)).font(.subheadline).monospacedDigit()
                    Text(Fmt.int(p.votes)).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    if let prev = p.previousPct {
                        Text("\(Fmt.signed(p.pct - prev)) vs 2023").font(.caption2)
                            .foregroundStyle(p.pct - prev >= 0 ? Color.green : Color.red)
                    }
                }
                VStack(spacing: 0) {
                    Text("\(p.seats)").font(.title3.bold()).monospacedDigit()
                    if let ps = p.previousSeats {
                        let diff = p.seats - ps
                        Text(diff == 0 ? "=" : String(format: "%+d", diff)).font(.caption2)
                            .foregroundStyle(diff > 0 ? Color.green : (diff < 0 ? Color.red : Color.secondary))
                    }
                }
                .frame(minWidth: 40)
            }
        }
        .padding(.vertical, 8)
    }
}

struct TurnoutCard: View {
    let s: ElectionSnapshot
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("Participación").font(.headline)
                HStack {
                    Metric(title: "Participación", value: s.turnoutPct.map { Fmt.pct($0) } ?? "—")
                    Metric(title: "Votantes", value: Fmt.int(s.voters))
                    Metric(title: "Censo", value: Fmt.int(s.census))
                }
                if let t = s.turnoutPct, let p = s.previousTurnoutPct {
                    Text("\(Fmt.signed(t - p, decimals: 2)) puntos respecto a 2023 (\(Fmt.pct(p)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !s.turnoutProgress.isEmpty {
                    Divider()
                    ForEach(s.turnoutProgress) { tp in
                        HStack {
                            Text(tp.label).font(.subheadline)
                            Spacer()
                            Text(Fmt.pct(tp.pct)).monospacedDigit()
                            if let prev = tp.previousPct {
                                Text("(2023: \(Fmt.pct(prev)))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct TotalsCard: View {
    let s: ElectionSnapshot
    var body: some View {
        if s.validVotes != nil || s.blankVotes != nil || s.nullVotes != nil {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Votos").font(.headline)
                    HStack {
                        Metric(title: "Válidos", value: Fmt.int(s.validVotes))
                        Metric(title: "En blanco", value: Fmt.int(s.blankVotes))
                        Metric(title: "Nulos", value: Fmt.int(s.nullVotes))
                    }
                    if let c = s.candidacyVotes {
                        Text("A candidaturas: \(Fmt.int(c))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct Metric: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.bold()).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LiveActivityCard: View {
    let s: ElectionSnapshot
    @EnvironmentObject var live: LiveActivityManager
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label("Actividad en directo", systemImage: "livephoto").font(.headline)
                Text(live.isActive ? "Mostrando \(s.activityTitle) en la pantalla de bloqueo y la Dynamic Island."
                                   : "Sigue el escrutinio desde la pantalla de bloqueo y la Dynamic Island.")
                    .font(.caption).foregroundStyle(.secondary)
                if let e = live.lastError { Text(e).font(.caption).foregroundStyle(.red) }
                Button {
                    Task {
                        if live.isActive {
                            UserDefaults.standard.set(false, forKey: "laWanted")
                            await live.endAll()
                        } else {
                            UserDefaults.standard.set(true, forKey: "laWanted")
                            await live.start(with: s)
                        }
                    }
                } label: {
                    Text(live.isActive ? "Detener" : "Iniciar Actividad en directo").frame(maxWidth: .infinity)
                }
                .prominentGlassButton(tint: live.isActive ? Color.red : Color.accentColor)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SeatBar: View {
    let parties: [PartyResult]
    let total: Int
    let majority: Int

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                HStack(spacing: 1) {
                    ForEach(parties.filter { $0.seats > 0 }) { p in
                        Rectangle()
                            .fill(Color(hex: p.colorHex ?? PartyColors.hex(for: p.acronym)))
                            .frame(width: max(1, g.size.width * CGFloat(p.seats) / CGFloat(max(total, 1)) - 1))
                    }
                    Spacer(minLength: 0)
                }
                .background(Color.gray.opacity(0.2))
                .clipShape(RoundedRectangle(cornerRadius: 4))
                Rectangle()
                    .fill(Color.primary)
                    .frame(width: 2, height: 22)
                    .offset(x: g.size.width * CGFloat(majority) / CGFloat(max(total, 1)) - 1)
            }
        }
        .frame(height: 18)
    }
}
