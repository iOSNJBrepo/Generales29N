import SwiftUI

// MARK: - Dónde se juega el escaño cada formación (Congreso)

struct SeatStake: Identifiable, Hashable {
    var id: String { scopeId }
    let scopeId: String
    let province: String
    let scope: Scope
    let acronym: String
    let color: String?
    let seats: Int
    let counted: Double
    let validVotes: Int
    /// Votos que le faltan para ganar un escaño más y a quién se lo quitaría.
    let gainVotes: Int?
    let gainFrom: String?
    /// Votos que le faltan al rival más cercano para quitarle su último escaño.
    let loseVotes: Int?
    let loseTo: String?
    let belowThreshold: Bool
}

enum SeatMath {
    /// Reparto d'Hondt por votos con barrera del 3 % de los válidos.
    static func allocate(_ votes: [String: Double], valid: Double, seats: Int) -> [String: Int] {
        let eligible = votes.filter { $0.value > 0 && $0.value >= 0.03 * valid }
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

    /// Siglas de la formación en esta provincia (la propia o una de su misma agrupación).
    static func match(_ x: ProvinceParty, acronym: String, group: String?) -> Bool {
        x.acronym.uppercased() == acronym.uppercased() || (group != nil && x.group == group)
    }

    static func stake(in p: ProvinceStatus, acronym: String, group: String?) -> SeatStake? {
        guard p.hasVotes, let seats = p.seats, seats > 0,
              let target = p.parties.first(where: { match($0, acronym: acronym, group: group) }),
              target.votes > 0 else { return nil }
        // Votos válidos estimados a partir de votos y porcentaje (el porcentaje es sobre válidos)
        let valid = p.parties.filter { $0.pct > 0 && $0.votes > 0 }
            .map { Double($0.votes) * 100 / $0.pct }.max() ?? Double(p.parties.reduce(0) { $0 + $1.votes })
        var votes: [String: Double] = [:]
        for x in p.parties { votes[x.acronym, default: 0] += Double(x.votes) }
        let alloc = allocate(votes, valid: valid, seats: seats)
        let t = target.acronym
        let vT = votes[t] ?? 0
        let a = alloc[t] ?? 0
        let threshold = 0.03 * valid

        // Ganar uno más: superar el escaño más débil de otra formación
        var gain: Int?
        var gainFrom: String?
        let weakest = alloc.filter { $0.key != t && $0.value > 0 }
            .map { (key: $0.key, q: (votes[$0.key] ?? 0) / Double($0.value)) }
            .min { $0.q < $1.q }
        if let w = weakest {
            var need = Double(a + 1) * w.q - vT + 1
            if vT < threshold { need = max(need, threshold - vT + 1) }
            gain = max(1, Int(need.rounded(.up)))
            gainFrom = w.key
        }

        // Perder su último escaño: lo que le falta al rival mejor colocado
        var lose: Int?
        var loseTo: String?
        if a > 0 {
            let lastQ = vT / Double(a)
            let rivals = votes.filter { $0.key != t && $0.value >= threshold }
                .map { (key: $0.key, need: Double((alloc[$0.key] ?? 0) + 1) * lastQ - $0.value + 1) }
                .min { $0.need < $1.need }
            if let r = rivals {
                lose = max(1, Int(r.need.rounded(.up)))
                loseTo = r.key
            }
        }

        return SeatStake(scopeId: p.scopeId, province: p.name, scope: p.scope, acronym: t,
                         color: target.color, seats: a, counted: p.counted, validVotes: Int(valid),
                         gainVotes: gain, gainFrom: gainFrom, loseVotes: lose, loseTo: loseTo,
                         belowThreshold: vT < threshold)
    }

    /// Formaciones con escaño o con al menos un 3 % en alguna provincia, de más a menos escaños.
    static func parties(_ provinces: [ProvinceStatus]) -> [PartyOption] {
        var acc: [String: PartyOption] = [:]
        for p in provinces where p.hasVotes {
            for x in p.parties where x.seats > 0 || x.pct >= 3 {
                let old = acc[x.acronym]
                acc[x.acronym] = PartyOption(acronym: x.acronym, color: old?.color ?? x.color,
                                             group: old?.group ?? x.group, seats: (old?.seats ?? 0) + x.seats)
            }
        }
        return acc.values.sorted { ($0.seats, $1.acronym) > ($1.seats, $0.acronym) }
    }
}

struct PartyOption: Identifiable, Hashable {
    var id: String { acronym }
    let acronym: String
    let color: String?
    let group: String?
    let seats: Int
}

struct SeatStakesView: View {
    @EnvironmentObject var settings: AppSettings
    @StateObject private var monitor = BattleMonitor.shared
    @State private var selected: String?

    private var options: [PartyOption] {
        SeatMath.parties(monitor.provinces)
    }

    private var current: PartyOption? {
        let opts = options
        if let s = selected, let o = opts.first(where: { $0.acronym == s }) { return o }
        return opts.first { settings.favorites.contains($0.acronym.uppercased()) } ?? opts.first
    }

    var body: some View {
        let opts = options
        let party = current
        let stakes = party.map { o in
            monitor.provinces.compactMap { SeatMath.stake(in: $0, acronym: o.acronym, group: o.group) }
        } ?? []
        let gains = stakes.filter { $0.gainVotes != nil }.sorted { ($0.gainVotes ?? .max) < ($1.gainVotes ?? .max) }
        let losses = stakes.filter { $0.loseVotes != nil }.sorted { ($0.loseVotes ?? .max) < ($1.loseVotes ?? .max) }

        List {
            if !opts.isEmpty {
                Section {
                    Picker("Formación", selection: Binding(get: { party?.acronym ?? "" }, set: { selected = $0 })) {
                        ForEach(opts) { o in
                            Text(settings.favorites.contains(o.acronym.uppercased()) ? "★ \(o.acronym)" : o.acronym).tag(o.acronym)
                        }
                    }
                    if let party {
                        let total = stakes.reduce(0) { $0 + $1.seats }
                        let close = gains.filter { Double($0.gainVotes ?? .max) < 0.01 * Double(max($0.validVotes, 1)) }.count
                        let risk = losses.filter { Double($0.loseVotes ?? .max) < 0.01 * Double(max($0.validVotes, 1)) }.count
                        HStack {
                            Metric(title: "Escaños ahora", value: "\(total)")
                            Metric(title: "Cerca de ganar", value: "\(close)")
                            Metric(title: "En riesgo", value: "\(risk)")
                        }
                        .accessibilityLabel("\(party.acronym): \(total) escaños")
                    }
                } footer: {
                    Text("«Cerca» y «en riesgo»: a menos del 1 % de los votos válidos de la provincia. Los votos son los escrutados hasta ahora.")
                }
            }

            if let e = monitor.error, monitor.provinces.isEmpty { Section { Text(e).foregroundStyle(.secondary) } }

            if party == nil && !monitor.loading {
                Section {
                    Text("Disponible en cuanto haya votos escrutados, hacia las 20:30. Para cada formación verás en qué provincias está más cerca de ganar otro escaño y dónde puede perder uno.")
                        .foregroundStyle(.secondary)
                }
            }

            if !gains.isEmpty {
                Section("Dónde puede ganar un escaño") {
                    ForEach(gains.prefix(15)) { st in
                        NavigationLink { ScopeDetailView(scope: st.scope) } label: { StakeRow(st: st, gain: true) }
                    }
                }
            }
            if !losses.isEmpty {
                Section("Dónde puede perder un escaño") {
                    ForEach(losses.prefix(15)) { st in
                        NavigationLink { ScopeDetailView(scope: st.scope) } label: { StakeRow(st: st, gain: false) }
                    }
                }
            }
        }
        .navigationTitle("Dónde se juega el escaño")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if monitor.provinces.isEmpty && monitor.loading { ProgressView("Cargando provincias…") } }
        .refreshable { await monitor.scan(notify: false) }
        .task {
            while !Task.isCancelled {
                await monitor.refreshIfStale(maxAge: 60)
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }
}

struct StakeRow: View {
    let st: SeatStake
    let gain: Bool

    var body: some View {
        let votes = (gain ? st.gainVotes : st.loseVotes) ?? 0
        let pctOfValid = Double(votes) / Double(max(st.validVotes, 1)) * 100
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(st.province).font(.subheadline.bold())
                Text(st.acronym).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text("\(st.seats) esc. · \(Fmt.pct(st.counted, decimals: 0))").font(.caption).foregroundStyle(.secondary)
            }
            if gain {
                Text(st.belowThreshold
                     ? "Le faltan \(Fmt.int(votes)) votos para pasar la barrera del 3 % y entrar"
                     : "+1 escaño a \(Fmt.int(votes)) votos" + (st.gainFrom.map { ", se lo quitaría a \($0)" } ?? ""))
                    .font(.caption.bold())
                    .foregroundStyle(pctOfValid < 1 ? Color.green : Color.primary)
            } else {
                Text("\(st.loseTo ?? "Otra formación") se queda a \(Fmt.int(votes)) votos de quitarle un escaño")
                    .font(.caption.bold())
                    .foregroundStyle(pctOfValid < 1 ? Color.red : Color.primary)
            }
            Text("\(Fmt.pct(pctOfValid)) de los votos válidos").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

/// Resumen en Resultados para la primera formación favorita.
struct SeatStakesCard: View {
    @EnvironmentObject var settings: AppSettings
    @StateObject private var monitor = BattleMonitor.shared

    var body: some View {
        let opts = SeatMath.parties(monitor.provinces)
        if let fav = opts.first(where: { settings.favorites.contains($0.acronym.uppercased()) }) {
            let stakes = monitor.provinces.compactMap { SeatMath.stake(in: $0, acronym: fav.acronym, group: fav.group) }
            let gain = stakes.filter { $0.gainVotes != nil && !$0.belowThreshold }.min { ($0.gainVotes ?? .max) < ($1.gainVotes ?? .max) }
            let lose = stakes.filter { $0.loseVotes != nil }.min { ($0.loseVotes ?? .max) < ($1.loseVotes ?? .max) }
            if gain != nil || lose != nil {
                NavigationLink {
                    SeatStakesView()
                } label: {
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("Dónde se juega el escaño \(fav.acronym)").font(.headline)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }
                            if let g = gain {
                                Label("Más cerca de ganar uno: \(g.province), a \(Fmt.int(g.gainVotes)) votos",
                                      systemImage: "arrow.up.circle.fill")
                                    .font(.subheadline).foregroundStyle(Color.green)
                            }
                            if let l = lose {
                                Label("Más cerca de perder uno: \(l.province), \(l.loseTo ?? "otra") a \(Fmt.int(l.loseVotes)) votos",
                                      systemImage: "arrow.down.circle.fill")
                                    .font(.subheadline).foregroundStyle(Color.red)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}
