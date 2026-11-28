import AVFoundation
import AVKit
import Charts
import SwiftUI
import UserNotifications

// MARK: - Rueda de prensa

struct PlayerView: UIViewControllerRepresentable {
    let url: URL

    final class Coordinator { var url: URL?; init() {} }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        let vc = AVPlayerViewController()
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = true
        vc.player = AVPlayer(url: url)
        context.coordinator.url = url
        vc.player?.play()
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.url = url
        vc.player?.pause()
        vc.player = AVPlayer(url: url)
        vc.player?.play()
    }
}

struct PressView: View {
    @State private var info: PressInfo?
    @State private var error: String?
    @State private var current: URL?
    @State private var currentTitle = ""

    var body: some View {
        NavigationStack {
            List {
                if let current {
                    Section {
                        PlayerView(url: current)
                            .frame(height: 220)
                            .listRowInsets(EdgeInsets())
                    } footer: {
                        Text("\(currentTitle). Puedes salir de la app y seguir viéndolo en imagen dentro de imagen.")
                    }
                }
                Section {
                    if let live = info?.live {
                        Button {
                            current = live
                            currentTitle = "Señal en directo"
                        } label: {
                            Label("Ver la señal en directo", systemImage: "dot.radiowaves.left.and.right")
                        }
                    } else if info != nil {
                        Text("Sin señal en directo configurada.").foregroundStyle(.secondary)
                    }
                } header: { Text("Centro Nacional de Datos") } footer: {
                    Text("Comparecencias del Gobierno durante la jornada electoral (avances de participación y resultados).")
                }
                if let videos = info?.videos, !videos.isEmpty {
                    Section("Comparecencias") {
                        ForEach(videos) { v in
                            Button {
                                current = v.url
                                currentTitle = v.title
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(v.title).foregroundStyle(.primary)
                                        if !v.start.isEmpty {
                                            Text(v.start.replacingOccurrences(of: "T", with: " ")).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if v.status == "live" {
                                        Text("EN DIRECTO").font(.caption2.bold()).foregroundStyle(.white)
                                            .padding(.horizontal, 6).padding(.vertical, 3)
                                            .background(Color.red, in: Capsule())
                                    }
                                }
                            }
                        }
                    }
                } else if info != nil {
                    Section("Comparecencias") {
                        Text("Aparecerán aquí a medida que se publiquen.").foregroundStyle(.secondary)
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Rueda de prensa")
            .refreshable { await load() }
            .task {
                while !Task.isCancelled {
                    await load()
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                }
            }
        }
    }

    private func load() async {
        do {
            info = try await MinisterioProvider().press()
            error = nil
        } catch {
            self.error = "No se pudo cargar la configuración de la web oficial: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }
}

// MARK: - Comparativa con 2023

struct CompareCard: View {
    let s: ElectionSnapshot
    @State private var seats = false

    struct Row: Identifiable {
        let id: String
        let party: String
        let year: String
        let value: Double
    }

    private var parties: [PartyResult] {
        let current = s.sortedParties.filter { $0.votes > 0 || ($0.previousPct ?? 0) > 0.5 }.prefix(8)
        let gone = s.previousOnly.filter { ($0.previousPct ?? 0) > 0.5 }
            .sorted { ($0.previousPct ?? 0) > ($1.previousPct ?? 0) }.prefix(3)
        return Array(current) + Array(gone)
    }

    private var rows: [Row] {
        parties.flatMap { p -> [Row] in
            [Row(id: p.id + "23", party: p.acronym, year: "2023",
                 value: seats ? Double(p.previousSeats ?? 0) : (p.previousPct ?? 0)),
             Row(id: p.id + "26", party: p.acronym, year: "29N",
                 value: seats ? Double(p.seats) : p.pct)]
        }
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Comparativa con 2023").font(.headline)
                    Spacer()
                    Picker("", selection: $seats) {
                        Text("% voto").tag(false)
                        Text("Escaños").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 160)
                }
                Chart(rows) { r in
                    BarMark(x: .value("Formación", r.party), y: .value("Valor", r.value))
                        .foregroundStyle(by: .value("Elección", r.year))
                        .position(by: .value("Elección", r.year))
                }
                .chartForegroundStyleScale(["2023": Color.gray.opacity(0.45), "29N": Color.accentColor])
                .frame(height: 220)

                VStack(spacing: 6) {
                    ForEach(parties) { p in
                        HStack {
                            Circle().fill(Color(hex: p.colorHex ?? PartyColors.hex(for: p.acronym))).frame(width: 8, height: 8)
                            Text(p.acronym).font(.caption.bold()).lineLimit(1)
                            Spacer()
                            if seats {
                                let d = p.seats - (p.previousSeats ?? 0)
                                Text("\(p.previousSeats ?? 0) → \(p.seats)").font(.caption).monospacedDigit()
                                Text(String(format: "%+d", d)).font(.caption.bold()).monospacedDigit()
                                    .foregroundStyle(d > 0 ? Color.green : (d < 0 ? Color.red : Color.secondary))
                                    .frame(width: 44, alignment: .trailing)
                            } else {
                                let d = p.pct - (p.previousPct ?? 0)
                                Text("\(Fmt.pct(p.previousPct ?? 0, decimals: 1)) → \(Fmt.pct(p.pct, decimals: 1))").font(.caption).monospacedDigit()
                                Text(Fmt.signed(d)).font(.caption.bold()).monospacedDigit()
                                    .foregroundStyle(d > 0 ? Color.green : (d < 0 ? Color.red : Color.secondary))
                                    .frame(width: 44, alignment: .trailing)
                            }
                        }
                    }
                }
                if let t = s.turnoutPct, let p = s.previousTurnoutPct, p > 0 {
                    Text("Participación: \(Fmt.pct(p)) → \(Fmt.pct(t)) (\(Fmt.signed(t - p, decimals: 2)) puntos)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !s.previousOnly.isEmpty {
                    Text("Las formaciones que no se presentan este año aparecen con 0 en 29N.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Candidatos al Senado

struct CandidatesCard: View {
    let s: ElectionSnapshot

    var body: some View {
        let pre = s.isPreResults
        let list = pre ? s.candidates.sorted { ($0.party, $0.order) < ($1.party, $1.order) }
                       : s.candidates.sorted { $0.votes > $1.votes }
        Card {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Candidatos al Senado").font(.headline)
                    Spacer()
                    let elected = s.candidates.filter(\.elected).count
                    if elected > 0 { Text("\(elected) electos").font(.caption).foregroundStyle(.secondary) }
                }
                .padding(.bottom, 6)
                ForEach(list) { c in
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color(hex: c.colorHex ?? PartyColors.hex(for: c.party)))
                            .frame(width: 5, height: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.name).font(.subheadline).lineLimit(1)
                            Text(c.party).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if !pre {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(Fmt.int(c.votes)).font(.subheadline).monospacedDigit()
                                Text(Fmt.pct(c.pct)).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        if c.elected {
                            Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                        }
                    }
                    .padding(.vertical, 6)
                    Divider()
                }
                Text("En el Senado se vota a personas: cada elector puede marcar hasta 3 candidatos (en la mayoría de provincias se eligen 4).")
                    .font(.caption2).foregroundStyle(.secondary).padding(.top, 6)
            }
        }
    }
}

// MARK: - Batalla por el último escaño

@MainActor
final class BattleMonitor: ObservableObject {
    static let shared = BattleMonitor()
    @Published private(set) var items: [BattleItem] = []
    /// Las 52 circunscripciones (mapa y lo que falta por escrutar).
    @Published private(set) var provinces: [ProvinceStatus] = []
    /// Senado por provincias (mapa del Senado).
    @Published private(set) var senate: [ProvinceStatus] = []
    @Published private(set) var senateUpdated: Date?
    @Published private(set) var senateLoading = false
    @Published var senateError: String?
    /// Registro de escaños que cambian de manos durante el escrutinio.
    @Published private(set) var changes: [SeatChange] = SeatChange.load()
    private var lastSeats: [String: [String: Int]] = [:]
    private var lastSenateScan = Date.distantPast
    @Published private(set) var updated: Date?
    @Published private(set) var loading = false
    @Published var error: String?
    private var lastByScope: [String: String] = [:]
    private var lastScan = Date.distantPast

    func scan(notify: Bool) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let provider = MinisterioProvider()
            let provs = try await provider.provinces()
            recordChanges(provs)
            provinces = provs
            let new = provider.battle(from: provs)
            if notify && !lastByScope.isEmpty {
                var changes: [BattleItem] = []
                for it in new {
                    if let before = lastByScope[it.scopeId], before != it.lastParty { changes.append(it) }
                }
                for it in changes.prefix(3) {
                    let c = UNMutableNotificationContent()
                    c.title = "Último escaño en \(it.name)"
                    c.body = "Ahora es para \(it.lastParty) (antes \(lastByScope[it.scopeId] ?? "?"))."
                        + (it.chaser.map { " \($0) queda a \(it.votesMissing.map { Fmt.int($0) } ?? "?") votos." } ?? "")
                    c.sound = .default
                    c.threadIdentifier = "ultimo-escano"
                    try? await UNUserNotificationCenter.current().add(
                        UNNotificationRequest(identifier: "ue-\(it.scopeId)-\(it.lastParty)", content: c, trigger: nil))
                }
            }
            for it in new { lastByScope[it.scopeId] = it.lastParty }
            items = new
            updated = Date()
            lastScan = Date()
            error = nil
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Escaneo en segundo plano durante el escrutinio (como mucho cada 2,5 minutos).
    private func recordChanges(_ provs: [ProvinceStatus]) {
        var new: [SeatChange] = []
        for p in provs {
            var now: [String: Int] = [:]
            for x in p.parties where x.seats > 0 { now[x.acronym, default: 0] += x.seats }
            if let before = lastSeats[p.scopeId], before.values.reduce(0, +) > 0, before != now {
                let colors = Dictionary(p.parties.map { ($0.acronym, $0.color) }, uniquingKeysWith: { a, _ in a })
                var gained: [SeatChange.Delta] = []
                var lost: [SeatChange.Delta] = []
                for k in Set(before.keys).union(now.keys) {
                    let d = (now[k] ?? 0) - (before[k] ?? 0)
                    let color = colors[k] ?? nil
                    if d > 0 { gained.append(.init(acronym: k, color: color, n: d)) }
                    if d < 0 { lost.append(.init(acronym: k, color: color, n: -d)) }
                }
                if !gained.isEmpty || !lost.isEmpty {
                    new.append(SeatChange(id: UUID(), date: Date(), province: p.name, scopeId: p.scopeId,
                                          counted: p.counted, gained: gained, lost: lost))
                }
            }
            lastSeats[p.scopeId] = now
        }
        if !new.isEmpty {
            changes = Array((new + changes).prefix(400))
            SeatChange.save(changes)
        }
    }

    func clearChanges() {
        changes = []
        SeatChange.save([])
    }

    func scanSenate() async {
        guard !senateLoading else { return }
        senateLoading = true
        defer { senateLoading = false }
        do {
            senate = try await MinisterioProvider().provinces(chamber: .senado)
            senateUpdated = Date()
            lastSenateScan = Date()
            senateError = nil
        } catch {
            senateError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func refreshSenateIfStale(maxAge: TimeInterval = 60) async {
        if Date().timeIntervalSince(lastSenateScan) > maxAge || senate.isEmpty { await scanSenate() }
    }

    /// Recarga si los datos tienen más de `maxAge` segundos (pantallas de mapa y pendientes).
    func refreshIfStale(maxAge: TimeInterval = 60) async {
        if Date().timeIntervalSince(lastScan) > maxAge || provinces.isEmpty { await scan(notify: false) }
    }

    func maybeScan(snapshot: ElectionSnapshot, settings: AppSettings) async {
        // También alimenta el registro de cambios de escaño y la proyección
        guard settings.provider == .ministerio,
              snapshot.parties.contains(where: { $0.votes > 0 }),
              Date().timeIntervalSince(lastScan) > 120 else { return }
        await scan(notify: settings.battleAlerts)
    }
}

struct BattleView: View {
    @EnvironmentObject var settings: AppSettings
    @StateObject private var monitor = BattleMonitor.shared

    var body: some View {
        List {
            Section {
                Toggle("Avisarme cuando cambie un último escaño", isOn: $settings.battleAlerts)
            } footer: {
                Text("Para cada circunscripción del Congreso: qué formación se lleva el último escaño en juego y cuántos votos le faltan a la siguiente para quitárselo. Ordenado de más a menos ajustado.")
            }
            if let e = monitor.error { Section { Text(e).foregroundStyle(.secondary) } }
            if monitor.items.isEmpty && !monitor.loading {
                Section { Text("Sin datos todavía: aparecerán con el escrutinio, a partir de las 20:00.").foregroundStyle(.secondary) }
            }
            Section {
                ForEach(monitor.items) { it in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(it.name).font(.subheadline.bold())
                            Spacer()
                            Text("\(Fmt.pct(it.counted, decimals: 1)) escrutado").font(.caption).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 6) {
                            Circle().fill(Color(hex: it.lastColor ?? PartyColors.hex(for: it.lastParty))).frame(width: 9, height: 9)
                            Text("Último escaño: \(it.lastParty)").font(.caption)
                            if let seats = it.seats, seats > 0 { Text("(de \(seats))").font(.caption).foregroundStyle(.secondary) }
                        }
                        if let ch = it.chaser {
                            HStack(spacing: 6) {
                                Circle().fill(Color(hex: it.chaserColor ?? PartyColors.hex(for: ch))).frame(width: 9, height: 9)
                                Text("\(ch) a \(it.votesMissing.map { Fmt.int($0) } ?? "?") votos").font(.caption.bold())
                                    .foregroundStyle((it.votesMissing ?? Int.max) < 1000 ? Color.red : Color.primary)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                if let u = monitor.updated { Text("Actualizado \(u.formatted(date: .omitted, time: .shortened))") }
            }
        }
        .navigationTitle("Último escaño")
        .overlay { if monitor.loading && monitor.items.isEmpty { ProgressView() } }
        .refreshable { await monitor.scan(notify: settings.battleAlerts) }
        .task {
            while !Task.isCancelled {
                await monitor.scan(notify: settings.battleAlerts)
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }
}
