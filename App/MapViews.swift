import SwiftUI
import UIKit

// MARK: - Geometría de las provincias (App/provincias.json, código INE → polígonos)

struct SpainGeo {
    let width: CGFloat
    let height: CGFloat
    let paths: [String: Path]
    let dots: [String: CGPoint]
    let canariasBox: CGRect

    static let shared: SpainGeo = load()

    private static func load() -> SpainGeo {
        guard let url = Bundle.main.url(forResource: "provincias", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return SpainGeo(width: 1000, height: 826, paths: [:], dots: [:], canariasBox: .zero)
        }
        func d(_ a: Any?) -> CGFloat { CGFloat((a as? NSNumber)?.doubleValue ?? 0) }
        var paths: [String: Path] = [:]
        for (code, rings) in j["p"] as? [String: Any] ?? [:] {
            var path = Path()
            for ring in rings as? [[Any]] ?? [] {
                let v = ring.map { d($0) }
                guard v.count >= 6 else { continue }
                path.move(to: CGPoint(x: v[0], y: v[1]))
                var i = 2
                while i + 1 < v.count {
                    path.addLine(to: CGPoint(x: v[i], y: v[i + 1]))
                    i += 2
                }
                path.closeSubpath()
            }
            paths[code] = path
        }
        var dots: [String: CGPoint] = [:]
        for (code, p) in j["dots"] as? [String: Any] ?? [:] {
            if let a = p as? [Any], a.count == 2 { dots[code] = CGPoint(x: d(a[0]), y: d(a[1])) }
        }
        let b = (j["cbox"] as? [Any])?.map { d($0) } ?? [0, 0, 0, 0]
        return SpainGeo(width: d(j["w"]), height: d(j["h"]), paths: paths, dots: dots,
                        canariasBox: CGRect(x: b[0], y: b[1], width: b[2] - b[0], height: b[3] - b[1]))
    }

    /// Provincia en un punto (coordenadas del mapa).
    func hit(_ p: CGPoint) -> String? {
        for (code, c) in dots where hypot(c.x - p.x, c.y - p.y) < 22 { return code }
        return paths.first { $0.value.contains(p) }?.key
    }
}

enum MapMode: String, CaseIterable, Identifiable {
    case now, y2023
    var id: String { rawValue }
    var title: String { self == .now ? "29N" : "2023" }
}

extension ProvinceStatus {
    func leader(_ mode: MapMode) -> ProvinceParty? { mode == .now ? winner : winner2023 }
}

// MARK: - Dibujo del mapa

struct SpainMapCanvas: View {
    let provinces: [ProvinceStatus]
    let mode: MapMode
    var selected: String? = nil

    var body: some View {
        let geo = SpainGeo.shared
        let byCode = Dictionary(provinces.map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })
        Canvas { ctx, size in
            let k = size.width / max(geo.width, 1)
            ctx.scaleBy(x: k, y: k)
            ctx.stroke(Path(roundedRect: geo.canariasBox, cornerRadius: 14),
                       with: .color(.secondary.opacity(0.5)), lineWidth: 1.2 / k)
            for (code, path) in geo.paths {
                ctx.fill(path, with: .color(Self.fill(byCode[code], mode: mode)))
                ctx.stroke(path, with: .color(Color(.systemBackground).opacity(0.9)), lineWidth: 0.9 / k)
            }
            for (code, c) in geo.dots {
                let r: CGFloat = 11
                let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: rect), with: .color(Self.fill(byCode[code], mode: mode)))
                ctx.stroke(Path(ellipseIn: rect), with: .color(Color(.systemBackground)), lineWidth: 1 / k)
            }
            if let sel = selected {
                if let p = geo.paths[sel] {
                    ctx.stroke(p, with: .color(.primary), lineWidth: 3 / k)
                } else if let c = geo.dots[sel] {
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 13, y: c.y - 13, width: 26, height: 26)),
                               with: .color(.primary), lineWidth: 3 / k)
                }
            }
        }
        .aspectRatio(geo.width / max(geo.height, 1), contentMode: .fit)
        .accessibilityLabel("Mapa de España por provincias")
    }

    static func fill(_ p: ProvinceStatus?, mode: MapMode) -> Color {
        guard let p, let lead = p.leader(mode) else { return Color.gray.opacity(0.22) }
        let c = Color(hex: lead.color ?? PartyColors.hex(for: lead.acronym))
        if mode == .y2023 { return c }
        // Más intenso cuanto más avanzado va el escrutinio
        return c.opacity(0.45 + 0.55 * min(max(p.counted, 0), 100) / 100)
    }
}

struct LegendItem: Hashable {
    let acronym: String
    let color: String?
    let count: Int
}

/// Recuento de provincias ganadas por cada formación.
struct MapLegend: View {
    let provinces: [ProvinceStatus]
    let mode: MapMode
    var chamber: Chamber = .congreso

    private var groups: [LegendItem] {
        if chamber == .senado {
            // Senadores por formación
            var acc: [String: LegendItem] = [:]
            for p in provinces {
                for x in p.parties {
                    let n = mode == .now ? (p.hasVotes ? x.seats : 0) : (x.previousSeats ?? 0)
                    guard n > 0 else { continue }
                    let old = acc[x.acronym]?.count ?? 0
                    acc[x.acronym] = LegendItem(acronym: x.acronym, color: x.color, count: old + n)
                }
            }
            return acc.values.sorted { ($0.count, $1.acronym) > ($1.count, $0.acronym) }
        }
        return Dictionary(grouping: provinces.compactMap { $0.leader(mode) }, by: { $0.acronym })
            .map { LegendItem(acronym: $0.key, color: $0.value.first?.color, count: $0.value.count) }
            .sorted { ($0.count, $1.acronym) > ($1.count, $0.acronym) }
    }

    var body: some View {
        let groups = self.groups
        if !groups.isEmpty {
            FlowRow(spacing: 8) {
                ForEach(groups, id: \.acronym) { g in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color(hex: g.color ?? PartyColors.hex(for: g.acronym)))
                            .frame(width: 12, height: 12)
                        Text("\(g.acronym) \(g.count)").font(.caption.bold()).monospacedDigit()
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.gray.opacity(0.15), in: Capsule())
                }
            }
        }
    }
}

/// Fila que salta de línea cuando no cabe.
struct FlowRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, w: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            w = max(w, x - spacing)
        }
        return CGSize(width: min(w, maxW), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}

// MARK: - Pantalla del mapa

struct SpainMapView: View {
    var chamber: Chamber = .congreso
    @StateObject private var monitor = BattleMonitor.shared
    @State private var mode: MapMode = .now
    @State private var selected: String?
    @State private var autoMode = true

    private var provs: [ProvinceStatus] { chamber == .senado ? monitor.senate : monitor.provinces }
    private var loading: Bool { chamber == .senado ? monitor.senateLoading : monitor.loading }
    private var updated: Date? { chamber == .senado ? monitor.senateUpdated : monitor.updated }
    private var errorText: String? { chamber == .senado ? monitor.senateError : monitor.error }

    private func reload(force: Bool) async {
        if chamber == .senado {
            if force { await monitor.scanSenate() } else { await monitor.refreshSenateIfStale(maxAge: 60) }
        } else {
            if force { await monitor.scan(notify: false) } else { await monitor.refreshIfStale(maxAge: 60) }
        }
    }

    var body: some View {
        let provs = self.provs
        let anyVotes = provs.contains { $0.hasVotes }
        ScrollView {
            VStack(spacing: 14) {
                Picker("Elecciones", selection: Binding(get: { mode }, set: { mode = $0; autoMode = false })) {
                    ForEach(MapMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(chamber == .senado
                                 ? (mode == .now ? "Más senadores por provincia" : "Más senadores en 2023")
                                 : (mode == .now ? "Ganador por provincia" : "Ganador en 2023")).font(.headline)
                            Spacer()
                            if loading { ProgressView() }
                        }
                        GeometryReader { g in
                            SpainMapCanvas(provinces: provs, mode: mode, selected: selected)
                                .contentShape(Rectangle())
                                .onTapGesture { loc in
                                    let k = g.size.width / max(SpainGeo.shared.width, 1)
                                    let code = SpainGeo.shared.hit(CGPoint(x: loc.x / k, y: loc.y / k))
                                    withAnimation(.snappy) { selected = code == selected ? nil : code }
                                }
                        }
                        .aspectRatio(SpainGeo.shared.width / max(SpainGeo.shared.height, 1), contentMode: .fit)

                        MapLegend(provinces: provs, mode: mode, chamber: chamber)
                        if chamber == .senado {
                            Text("La leyenda suma senadores electos por formación (208 de elección directa). En Baleares y Canarias se agrupan las islas.")
                                .font(.caption2).foregroundStyle(.secondary)
                        }

                        if mode == .now && !anyVotes {
                            Text("Todavía no hay votos escrutados. Cambia a 2023 para ver quién ganó cada provincia.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else if mode == .now {
                            Text("Cuanto más intenso el color, más avanzado va el escrutinio en esa provincia. Toca una provincia para ver el detalle.")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }

                if let code = selected, let p = provs.first(where: { $0.code == code }) {
                    ProvinceCard(p: p, mode: mode)
                }

                if let e = errorText, provs.isEmpty {
                    Label(e, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
                }
                if let u = updated {
                    Text("\(chamber.title) · actualizado \(u.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .navigationTitle(chamber == .senado ? "Mapa del Senado" : "Mapa de España")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if provs.isEmpty && loading { ProgressView("Cargando provincias…") } }
        .refreshable { await reload(force: true) }
        .task {
            while !Task.isCancelled {
                await reload(force: false)
                if autoMode { mode = self.provs.contains { $0.hasVotes } ? .now : .y2023 }
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }
}

struct ProvinceCard: View {
    let p: ProvinceStatus
    let mode: MapMode

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(p.name).font(.headline)
                    Spacer()
                    if let s = p.seats {
                        Text("\(s) \(p.chamber == .senado ? "senadores" : "escaños")").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if mode == .now {
                    ProgressView(value: min(100, p.counted), total: 100)
                    Text("\(Fmt.pct(p.counted)) escrutado").font(.caption).foregroundStyle(.secondary)
                }
                let rows = mode == .now && p.hasVotes
                    ? Array(p.parties.prefix(6))
                    : Array(p.parties.filter { ($0.previousPct ?? 0) > 0 }
                        .sorted { ($0.previousPct ?? 0) > ($1.previousPct ?? 0) }.prefix(6))
                ForEach(rows, id: \.acronym) { x in
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color(hex: x.color ?? PartyColors.hex(for: x.acronym)))
                            .frame(width: 5, height: 20)
                        Text(x.acronym).font(.subheadline.bold()).lineLimit(1)
                        Spacer()
                        let pct = mode == .now && p.hasVotes ? x.pct : (x.previousPct ?? 0)
                        let seats = mode == .now && p.hasVotes ? x.seats : (x.previousSeats ?? 0)
                        Text(Fmt.pct(pct)).font(.subheadline).monospacedDigit()
                        Text("\(seats)").font(.subheadline.bold()).monospacedDigit().frame(minWidth: 28, alignment: .trailing)
                    }
                }
                if mode == .now && !p.elected.isEmpty {
                    Divider()
                    Text("Elegidos").font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(p.elected, id: \.self) { Text($0).font(.caption) }
                }
                NavigationLink {
                    ScopeDetailView(scope: p.scope)
                } label: {
                    Label("Ver resultados y municipios", systemImage: "chevron.right.circle")
                        .font(.subheadline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Mapa pequeño en Resultados (España, Congreso).
struct MapPreviewCard: View {
    @StateObject private var monitor = BattleMonitor.shared

    var body: some View {
        let provs = monitor.provinces
        let mode: MapMode = provs.contains { $0.hasVotes } ? .now : .y2023
        NavigationLink {
            SpainMapView()
        } label: {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(mode == .now ? "Mapa por provincias" : "Mapa por provincias (2023)").font(.headline)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                    SpainMapCanvas(provinces: provs, mode: mode)
                    MapLegend(provinces: provs, mode: mode)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .task { await monitor.refreshIfStale(maxAge: 120) }
    }
}

// MARK: - Qué falta por escrutar

struct PendingView: View {
    @StateObject private var monitor = BattleMonitor.shared

    var body: some View {
        let provs = monitor.provinces
        let totalTables = provs.compactMap(\.totalTables).reduce(0, +)
        let pendingTables = provs.compactMap(\.pendingTables).reduce(0, +)
        let done = provs.filter { $0.counted >= 99.995 }
        let open = provs.filter { $0.counted < 99.995 }
        let seatsDone = done.compactMap(\.seats).reduce(0, +)
        let seatsOpen = open.compactMap(\.seats).reduce(0, +)
        let sorted = open.sorted { ($0.counted, -($0.seats ?? 0)) < ($1.counted, -($1.seats ?? 0)) }

        List {
            if !provs.isEmpty {
                Section {
                    HStack {
                        Metric(title: "Mesas por escrutar", value: Fmt.int(pendingTables))
                        Metric(title: "de", value: Fmt.int(totalTables))
                    }
                    HStack {
                        Metric(title: "Provincias cerradas", value: "\(done.count) de \(provs.count)")
                        Metric(title: "Escaños aún en juego", value: "\(seatsOpen)")
                    }
                    if seatsDone > 0 {
                        Text("\(seatsDone) escaños ya están en provincias escrutadas al 100 %.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Circunscripciones del Congreso ordenadas de menos a más escrutadas. Un escaño está «en juego» mientras su provincia no haya llegado al 100 %.")
                }
            }
            if let e = monitor.error, provs.isEmpty { Section { Text(e).foregroundStyle(.secondary) } }

            if !sorted.isEmpty {
                Section("Pendientes (\(sorted.count))") {
                    ForEach(sorted) { p in
                        NavigationLink { ScopeDetailView(scope: p.scope) } label: { PendingRow(p: p) }
                    }
                }
            }
            if !done.isEmpty {
                Section("Escrutadas al 100 % (\(done.count))") {
                    ForEach(done) { p in
                        NavigationLink { ScopeDetailView(scope: p.scope) } label: { PendingRow(p: p) }
                    }
                }
            }
        }
        .navigationTitle("Qué falta por escrutar")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if provs.isEmpty && monitor.loading { ProgressView("Cargando provincias…") } }
        .refreshable { await monitor.scan(notify: false) }
        .task {
            while !Task.isCancelled {
                await monitor.refreshIfStale(maxAge: 60)
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }
}

struct PendingRow: View {
    let p: ProvinceStatus
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(p.name).font(.subheadline.bold())
                if let s = p.seats { Text("\(s) esc.").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Text(Fmt.pct(p.counted, decimals: 1)).font(.subheadline).monospacedDigit()
            }
            ProgressView(value: min(100, p.counted), total: 100)
                .tint(p.counted >= 99.995 ? .green : .accentColor)
            HStack(spacing: 6) {
                if let w = p.winner {
                    Circle().fill(Color(hex: w.color ?? PartyColors.hex(for: w.acronym))).frame(width: 8, height: 8)
                    Text("Gana \(w.acronym)").font(.caption)
                }
                Spacer()
                if let n = p.pendingTables, n > 0 {
                    Text("\(Fmt.int(n)) mesas por escrutar").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
