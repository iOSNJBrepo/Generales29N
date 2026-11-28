import SwiftUI

/// Simulador de pactos: suma los escaños de las formaciones elegidas frente a la mayoría absoluta.
struct PactsView: View {
    @EnvironmentObject var store: ElectionStore
    @EnvironmentObject var settings: AppSettings
    @State private var use2023 = false

    private var snapshot: ElectionSnapshot? { store.snapshot }
    private var forced2023: Bool { snapshot?.isPreResults ?? false }
    private var table: [PartyResult] { snapshot?.seatsTable(use2023: use2023 || forced2023) ?? [] }

    private var total: Int {
        if !(use2023 || forced2023), let s = snapshot, let t = s.seatsInScope, t > 0 { return t }
        return max(table.reduce(0) { $0 + $1.seats }, 1)
    }
    private var majority: Int { total / 2 + 1 }
    private var selected: [PartyResult] { table.filter { settings.pactKeys.contains($0.key) } }
    private var sum: Int { selected.reduce(0) { $0 + $1.seats } }
    /// Formaciones con escaño ahora o en 2023 (para editar los bloques).
    private var blocParties: [PartyResult] {
        guard let s = snapshot else { return [] }
        var seen = Set<String>()
        return (s.seatsTable(use2023: false) + s.seatsTable(use2023: true)).filter { seen.insert($0.key).inserted }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ChamberPicker()
                    Toggle("Usar escaños de 2023", isOn: Binding(get: { use2023 || forced2023 }, set: { use2023 = $0 }))
                        .disabled(forced2023)
                } footer: {
                    if forced2023 {
                        Text("Todavía no hay votos escrutados: se usan los escaños de julio de 2023.")
                    } else if let s = snapshot {
                        Text("Escaños de \(s.chamber.title) · \(s.scopeName) con el \(Fmt.pct(s.countedPct)) escrutado. Para el Congreso completo, elige España en Resultados.")
                    }
                }

                Section {
                    PactSummary(sum: sum, majority: majority, total: total, parties: selected)
                }

                if let s = snapshot, !table.isEmpty {
                    Section {
                        BlocsCard(snapshot: s, use2023: use2023 || forced2023)
                        NavigationLink("Cambiar qué formación va en cada bloque") {
                            BlocEditView(parties: blocParties)
                        }
                    } header: {
                        Text("Bloques")
                    }
                }

                Section("Formaciones con escaño") {
                    if table.isEmpty {
                        Text("Sin escaños asignados todavía.").foregroundStyle(.secondary)
                    }
                    ForEach(table) { p in
                        Button {
                            if let i = settings.pactKeys.firstIndex(of: p.key) {
                                settings.pactKeys.remove(at: i)
                            } else {
                                settings.pactKeys.append(p.key)
                            }
                        } label: {
                            HStack {
                                Image(systemName: settings.pactKeys.contains(p.key) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(settings.pactKeys.contains(p.key) ? Color.accentColor : Color.secondary)
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(Color(hex: p.colorHex ?? PartyColors.hex(for: p.acronym)))
                                    .frame(width: 5, height: 26)
                                VStack(alignment: .leading) {
                                    HStack(spacing: 4) {
                                        if settings.isFavorite(p) { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow) }
                                        Text(p.acronym).font(.subheadline.bold()).foregroundStyle(.primary)
                                    }
                                    Text(Fmt.pct(p.pct)).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(p.seats)").font(.title3.bold()).monospacedDigit().foregroundStyle(.primary)
                            }
                        }
                    }
                }

                if !settings.pactKeys.isEmpty {
                    Section {
                        Button("Quitar todas", role: .destructive) { settings.pactKeys = [] }
                    }
                }
            }
            .navigationTitle("Pactos")
        }
    }
}

struct PactSummary: View {
    let sum: Int
    let majority: Int
    let total: Int
    let parties: [PartyResult]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(sum)").font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                Text("de \(total) escaños").foregroundStyle(.secondary)
                Spacer()
                if sum >= majority {
                    Label("Mayoría absoluta", systemImage: "checkmark.seal.fill").font(.subheadline.bold()).foregroundStyle(.green)
                } else {
                    Text("Faltan \(majority - sum)").font(.subheadline.bold()).foregroundStyle(.orange)
                }
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.gray.opacity(0.2))
                    HStack(spacing: 0) {
                        ForEach(parties) { p in
                            Rectangle()
                                .fill(Color(hex: p.colorHex ?? PartyColors.hex(for: p.acronym)))
                                .frame(width: g.size.width * CGFloat(p.seats) / CGFloat(max(total, 1)))
                        }
                    }
                    .clipShape(Capsule())
                    Rectangle().fill(Color.primary).frame(width: 2, height: 22)
                        .offset(x: g.size.width * CGFloat(majority) / CGFloat(max(total, 1)) - 1)
                }
            }
            .frame(height: 16)
            Text("Mayoría absoluta: \(majority)").font(.caption).foregroundStyle(.secondary)
            if !parties.isEmpty {
                Text(parties.map { "\($0.acronym) \($0.seats)" }.joined(separator: " + "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
