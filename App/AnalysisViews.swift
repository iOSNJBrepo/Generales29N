import SwiftUI

// MARK: - Escaños que están cambiando

struct SeatChange: Codable, Identifiable, Hashable {
    struct Delta: Codable, Hashable {
        let acronym: String
        let color: String?
        let n: Int
    }

    let id: UUID
    let date: Date
    let province: String
    let scopeId: String
    let counted: Double
    let gained: [Delta]
    let lost: [Delta]

    private static let key = "seatChanges"

    static func load() -> [SeatChange] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([SeatChange].self, from: data) else { return [] }
        return list
    }

    static func save(_ list: [SeatChange]) {
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: key) }
    }
}

struct SeatChangeRow: View {
    let c: SeatChange
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(c.province).font(.subheadline.bold())
                Spacer()
                Text(c.date.formatted(date: .omitted, time: .shortened)).font(.caption).monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                ForEach(c.gained, id: \.acronym) { DeltaChip(d: $0, sign: "+") }
                if !c.gained.isEmpty && !c.lost.isEmpty {
                    Image(systemName: "arrow.left.arrow.right").font(.caption2).foregroundStyle(.secondary)
                }
                ForEach(c.lost, id: \.acronym) { DeltaChip(d: $0, sign: "−") }
                Spacer()
                Text("\(Fmt.pct(c.counted, decimals: 1)) escr.").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct DeltaChip: View {
    let d: SeatChange.Delta
    let sign: String
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(Color(hex: d.color ?? PartyColors.hex(for: d.acronym))).frame(width: 8, height: 8)
            Text("\(sign)\(d.n) \(d.acronym)").font(.caption.bold())
                .foregroundStyle(sign == "+" ? Color.green : Color.red)
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Color.gray.opacity(0.15), in: Capsule())
    }
}

struct SeatChangesView: View {
    @StateObject private var monitor = BattleMonitor.shared

    var body: some View {
        List {
            Section {
                if monitor.changes.isEmpty {
                    Text("Todavía no ha cambiado ningún escaño. Aparecerán aquí, con la hora, en cuanto un escaño pase de una formación a otra en alguna provincia.")
                        .foregroundStyle(.secondary)
                }
                ForEach(monitor.changes) { SeatChangeRow(c: $0) }
            } header: {
                if let u = monitor.updated { Text("Revisado a las \(u.formatted(date: .omitted, time: .shortened))") }
            } footer: {
                Text("Congreso. La app compara las 52 circunscripciones cada pocos minutos mientras está abierta durante el escrutinio.")
            }
            if !monitor.changes.isEmpty {
                Section {
                    Button("Borrar el registro", role: .destructive) { monitor.clearChanges() }
                }
            }
        }
        .navigationTitle("Cambios de escaño")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await monitor.scan(notify: false) }
        .task {
            while !Task.isCancelled {
                await monitor.refreshIfStale(maxAge: 60)
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }
}

/// Últimos cambios en Resultados.
struct SeatChangesCard: View {
    @StateObject private var monitor = BattleMonitor.shared

    var body: some View {
        if !monitor.changes.isEmpty {
            NavigationLink {
                SeatChangesView()
            } label: {
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Escaños que están cambiando").font(.headline)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach(monitor.changes.prefix(3)) { c in
                            SeatChangeRow(c: c)
                            if c.id != monitor.changes.prefix(3).last?.id { Divider() }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Proyección de escaños

struct ProjectedParty: Identifiable, Hashable {
    var id: String { acronym }
    let acronym: String
    let color: String?
    let projected: Int
    let current: Int
    let previous: Int
}

enum Projection {
    /// D'Hondt con barrera del 3 % de los votos válidos de la circunscripción.
    static func dhondt(_ shares: [String: Double], seats: Int) -> [String: Int] {
        let eligible = shares.filter { $0.value >= 3 }
        var out: [String: Int] = [:]
        guard seats > 0, !eligible.isEmpty else { return out }
        for _ in 0..<seats {
            let best = eligible.max { a, b in
                let qa = a.value / Double((out[a.key] ?? 0) + 1)
                let qb = b.value / Double((out[b.key] ?? 0) + 1)
                return qa == qb ? a.value < b.value : qa < qb
            }
            if let k = best?.key { out[k, default: 0] += 1 }
        }
        return out
    }

    /// Estima el reparto al 100 %: en cada provincia, lo escrutado pesa según su avance y lo
    /// pendiente se rellena con el resultado de 2023 corregido por el cambio medio de cada formación.
    static func project(_ provinces: [ProvinceStatus]) -> (parties: [ProjectedParty], counted: Double)? {
        let withVotes = provinces.filter { $0.hasVotes }
        guard !withVotes.isEmpty else { return nil }

        var num: [String: Double] = [:], den: [String: Double] = [:]
        for p in withVotes {
            let w = Double(p.census ?? 1) * max(p.counted, 0.1) / 100
            for x in p.parties {
                num[x.acronym, default: 0] += (x.pct - (x.previousPct ?? 0)) * w
                den[x.acronym, default: 0] += w
            }
        }

        var projected: [String: Int] = [:], current: [String: Int] = [:], previous: [String: Int] = [:]
        var colors: [String: String] = [:]
        var tables = 0.0, countedTables = 0.0
        for p in provinces {
            let c = min(max(p.counted, 0), 100) / 100
            var shares: [String: Double] = [:]
            for x in p.parties {
                if let col = x.color { colors[x.acronym] = col }
                let swing = (den[x.acronym] ?? 0) > 0 ? (num[x.acronym] ?? 0) / den[x.acronym]! : 0
                let estimate = max(0, (x.previousPct ?? 0) + swing)
                shares[x.acronym] = p.hasVotes ? c * x.pct + (1 - c) * estimate : estimate
                current[x.acronym, default: 0] += p.hasVotes ? x.seats : 0
                previous[x.acronym, default: 0] += x.previousSeats ?? 0
            }
            let seats = p.seats ?? p.parties.compactMap(\.previousSeats).reduce(0, +)
            for (k, v) in dhondt(shares, seats: seats) { projected[k, default: 0] += v }
            let t = Double(p.totalTables ?? 0)
            tables += t
            countedTables += t * c
        }
        let keys = Set(projected.keys).union(current.filter { $0.value > 0 }.keys)
        let list = keys.map {
            ProjectedParty(acronym: $0, color: colors[$0], projected: projected[$0] ?? 0,
                           current: current[$0] ?? 0, previous: previous[$0] ?? 0)
        }
        .filter { $0.projected > 0 || $0.current > 0 }
        .sorted { ($0.projected, $0.current) > ($1.projected, $1.current) }
        return (list, tables > 0 ? countedTables / tables * 100 : 0)
    }

    static func asResults(_ list: [ProjectedParty]) -> [PartyResult] {
        list.map { PartyResult(name: $0.acronym, acronym: $0.acronym, colorHex: $0.color, votes: 0, pct: 0, seats: $0.projected) }
    }
}

struct ProjectionView: View {
    @StateObject private var monitor = BattleMonitor.shared

    var body: some View {
        let result = Projection.project(monitor.provinces)
        ScrollView {
            VStack(spacing: 14) {
                if let r = result {
                    let total = r.parties.reduce(0) { $0 + $1.projected }
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Estimación al 100 %").font(.headline)
                                Spacer()
                                Text("Escrutado \(Fmt.pct(r.counted, decimals: 1))").font(.caption).foregroundStyle(.secondary)
                            }
                            HemicycleView(parties: Projection.asResults(r.parties), totalSeats: max(total, 1))
                            SeatBar(parties: Projection.asResults(r.parties), total: max(total, 1), majority: max(total, 1) / 2 + 1)
                        }
                    }
                    Card {
                        VStack(spacing: 0) {
                            HStack {
                                Text("Formación").font(.caption.bold())
                                Spacer()
                                Text("Ahora").font(.caption.bold()).frame(width: 52, alignment: .trailing)
                                Text("Estim.").font(.caption.bold()).frame(width: 52, alignment: .trailing)
                                Text("2023").font(.caption.bold()).frame(width: 44, alignment: .trailing)
                            }
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 6)
                            ForEach(r.parties) { p in
                                HStack {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(Color(hex: p.color ?? PartyColors.hex(for: p.acronym)))
                                        .frame(width: 5, height: 22)
                                    Text(p.acronym).font(.subheadline.bold()).lineLimit(1)
                                    Spacer()
                                    Text("\(p.current)").monospacedDigit().foregroundStyle(.secondary)
                                        .frame(width: 52, alignment: .trailing)
                                    Text("\(p.projected)").font(.headline).monospacedDigit()
                                        .frame(width: 52, alignment: .trailing)
                                    Text("\(p.previous)").monospacedDigit().foregroundStyle(.secondary)
                                        .frame(width: 44, alignment: .trailing)
                                }
                                .padding(.vertical, 5)
                                Divider()
                            }
                        }
                    }
                    Text("Es una estimación propia, no un dato oficial. En cada provincia combina el resultado escrutado (con más peso cuanto más avanzado va) con el de 2023 corregido por cuánto está subiendo o bajando cada formación en lo ya contado, y reparte los escaños con la ley d'Hondt y la barrera del 3 %. Al 100 % coincide con el resultado oficial.")
                        .font(.caption2).foregroundStyle(.secondary)
                } else if monitor.provinces.isEmpty && monitor.loading {
                    ProgressView("Cargando provincias…").padding(40)
                } else {
                    ContentUnavailableView("Sin votos escrutados", systemImage: "chart.line.uptrend.xyaxis",
                                           description: Text("La proyección aparece en cuanto llegan los primeros resultados, hacia las 20:30."))
                }
            }
            .padding()
        }
        .navigationTitle("Proyección de escaños")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await monitor.scan(notify: false) }
        .task {
            while !Task.isCancelled {
                await monitor.refreshIfStale(maxAge: 60)
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }
}

/// Resumen de la proyección en Resultados (España, Congreso).
struct ProjectionCard: View {
    @StateObject private var monitor = BattleMonitor.shared

    var body: some View {
        if let r = Projection.project(monitor.provinces), r.counted < 99.9 {
            NavigationLink {
                ProjectionView()
            } label: {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Proyección al 100 % (estimación)").font(.headline)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                        FlowRow(spacing: 8) {
                            ForEach(r.parties.prefix(8)) { p in
                                HStack(spacing: 5) {
                                    Circle().fill(Color(hex: p.color ?? PartyColors.hex(for: p.acronym))).frame(width: 8, height: 8)
                                    Text("\(p.acronym) \(p.projected)").font(.caption.bold()).monospacedDigit()
                                    let d = p.projected - p.current
                                    if d != 0 {
                                        Text(String(format: "%+d", d)).font(.caption2)
                                            .foregroundStyle(d > 0 ? Color.green : Color.red)
                                    }
                                }
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Color.gray.opacity(0.15), in: Capsule())
                            }
                        }
                        Text("Diferencia respecto a los escaños provisionales de ahora.").font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Bloques

enum Bloc: String, CaseIterable, Identifiable {
    case izquierda, derecha, otros
    var id: String { rawValue }
    var title: String {
        switch self {
        case .izquierda: return "Izquierda"
        case .derecha: return "Derecha"
        case .otros: return "Nacionalistas y otros"
        }
    }
    var color: Color {
        switch self {
        case .izquierda: return Color(red: 0.86, green: 0.18, blue: 0.24)
        case .derecha: return Color(red: 0.16, green: 0.42, blue: 0.86)
        case .otros: return Color.gray
        }
    }

    /// Clasificación por defecto (editable en la app).
    static func defaultBloc(for key: String) -> Bloc {
        let k = key.uppercased()
        let left = ["PSOE", "PSC", "PSDEG", "PSIB", "PSE-EE", "SUMAR", "PODEMOS", "ERC", "BILDU", "BNG", "CUP",
                    "COMPROM", "IU", "MÁS MADRID", "MÉS", "CHUNTA"]
        let right = ["VOX", "UPN", "SALF", "SE ACABÓ", "FE DE LAS JONS", "FALANGE"]
        if k == "PP" || k.hasPrefix("PP ") || k.hasPrefix("PP-") || k.hasSuffix("-PP") || k.hasSuffix(" PP") { return .derecha }
        if right.contains(where: { k.contains($0) }) { return .derecha }
        if left.contains(where: { k.contains($0) }) { return .izquierda }
        return .otros
    }
}

extension AppSettings {
    func bloc(for p: PartyResult) -> Bloc {
        if let o = blocOverrides[p.key], let b = Bloc(rawValue: o) { return b }
        return Bloc.defaultBloc(for: p.key)
    }
}

struct BlocRow: Identifiable {
    var id: Bloc { bloc }
    let bloc: Bloc
    let seats: Int
    let pct: Double
    let prev: Int
}

struct BlocsCard: View {
    let snapshot: ElectionSnapshot
    let use2023: Bool
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let now = snapshot.seatsTable(use2023: use2023)
        let prev = snapshot.seatsTable(use2023: true)
        let total = max(now.reduce(0) { $0 + $1.seats }, 1)
        let majority = (snapshot.seatsInScope ?? total) / 2 + 1
        let rows = Bloc.allCases.map { b -> BlocRow in
            let mine = now.filter { settings.bloc(for: $0) == b }
            let pct = use2023 ? mine.reduce(0) { $0 + ($1.previousPct ?? $1.pct) }
                              : snapshot.parties.filter { settings.bloc(for: $0) == b }.reduce(0) { $0 + $1.pct }
            return BlocRow(bloc: b, seats: mine.reduce(0) { $0 + $1.seats }, pct: pct,
                           prev: prev.filter { settings.bloc(for: $0) == b }.reduce(0) { $0 + $1.seats })
        }
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    HStack(spacing: 1) {
                        ForEach(rows) { r in
                            if r.seats > 0 {
                                Rectangle().fill(r.bloc.color)
                                    .frame(width: max(2, g.size.width * CGFloat(r.seats) / CGFloat(total) - 1))
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .clipShape(Capsule())
                    Rectangle().fill(Color.primary).frame(width: 2, height: 22)
                        .offset(x: g.size.width * CGFloat(majority) / CGFloat(total) - 1)
                }
            }
            .frame(height: 16)
            ForEach(rows) { r in
                HStack {
                    Circle().fill(r.bloc.color).frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.bloc.title).font(.subheadline.bold())
                        Text("\(Fmt.pct(r.pct, decimals: 1)) de los votos").font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !use2023 {
                        let d = r.seats - r.prev
                        Text(d == 0 ? "=" : String(format: "%+d", d)).font(.caption)
                            .foregroundStyle(d > 0 ? Color.green : (d < 0 ? Color.red : Color.secondary))
                    }
                    Text("\(r.seats)").font(.title3.bold()).monospacedDigit().frame(minWidth: 40, alignment: .trailing)
                }
            }
            if let top = rows.max(by: { $0.seats < $1.seats }) {
                Text(top.seats >= majority ? "\(top.bloc.title) suma mayoría absoluta (\(majority))."
                                           : "Ningún bloque llega a la mayoría absoluta (\(majority)).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct BlocEditView: View {
    let parties: [PartyResult]
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        List {
            Section {
                ForEach(parties) { p in
                    Picker(selection: Binding(
                        get: { settings.bloc(for: p) },
                        set: { b in
                            if b == Bloc.defaultBloc(for: p.key) { settings.blocOverrides[p.key] = nil }
                            else { settings.blocOverrides[p.key] = b.rawValue }
                        })) {
                        ForEach(Bloc.allCases) { Text($0.title).tag($0) }
                    } label: {
                        HStack {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color(hex: p.colorHex ?? PartyColors.hex(for: p.acronym)))
                                .frame(width: 5, height: 22)
                            Text(p.acronym)
                        }
                    }
                }
            } footer: {
                Text("La clasificación por defecto es orientativa. Cámbiala como prefieras: se guarda en el iPhone.")
            }
            if !settings.blocOverrides.isEmpty {
                Section {
                    Button("Volver a la clasificación por defecto", role: .destructive) { settings.blocOverrides = [:] }
                }
            }
        }
        .navigationTitle("Bloques")
        .navigationBarTitleDisplayMode(.inline)
    }
}
