import SwiftUI

// Vistas de la Dynamic Island y la pantalla de bloqueo, compartidas con la app (para la vista previa).

func pctShort(_ v: Double) -> String {
    String(format: "%.1f %%", v).replacingOccurrences(of: ".", with: ",")
}

/// "33,1%" sin espacio, para la isla compacta.
func pctTight(_ v: Double) -> String {
    String(format: "%.1f%%", v).replacingOccurrences(of: ".", with: ",")
}

enum IslandMetric: String, CaseIterable, Identifiable {
    case auto, seats, pct, both
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Automático"
        case .seats: return "Escaños"
        case .pct: return "Porcentaje de voto"
        case .both: return "Escaños y porcentaje"
        }
    }
}

enum IslandTrailing: String, CaseIterable, Identifiable {
    case counted, turnout, rival
    var id: String { rawValue }
    var title: String {
        switch self {
        case .counted: return "% escrutado"
        case .turnout: return "Participación"
        case .rival: return "Siguiente formación"
        }
    }
}

extension ElectionActivityAttributes.ContentState {
    var hasSeats: Bool { parties.contains { $0.s > 0 } }

    /// Qué se muestra realmente: sin escaños asignados todavía, siempre porcentaje.
    var metric: IslandMetric {
        let m = IslandMetric(rawValue: self.m ?? "") ?? .auto
        if !hasSeats { return .pct }
        return m == .auto ? .seats : m
    }

    var trailingKind: IslandTrailing { IslandTrailing(rawValue: t ?? "") ?? .counted }

    var focusParty: CompactParty? {
        if let f, let p = parties.first(where: { $0.a.uppercased() == f.uppercased() }) { return p }
        return parties.first
    }

    var rivalParty: CompactParty? {
        let focus = focusParty?.a
        return parties.first { $0.a != focus }
    }

    func value(_ p: CompactParty) -> String {
        switch metric {
        case .pct: return pctTight(p.p)
        default: return "\(p.s)"
        }
    }
}

struct IslandCompactLeading: View {
    let st: ElectionActivityAttributes.ContentState
    var body: some View {
        if let p = st.focusParty {
            HStack(spacing: 4) {
                Circle().fill(Color(hex: p.c)).frame(width: 8, height: 8)
                Text("\(p.a) \(st.value(p))")
                    .font(.caption2.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
        } else {
            Image(systemName: "checkmark.seal")
        }
    }
}

struct IslandCompactTrailing: View {
    let st: ElectionActivityAttributes.ContentState
    var body: some View {
        if st.metric == .both, let p = st.focusParty {
            Text(pctTight(p.p)).font(.caption2.bold()).monospacedDigit()
                .foregroundStyle(Color(hex: p.c))
        } else {
            switch st.trailingKind {
            case .counted:
                Text("\(Int(st.counted))%").font(.caption2.bold()).monospacedDigit()
            case .turnout:
                HStack(spacing: 2) {
                    Image(systemName: "person.2.fill").font(.system(size: 8))
                    Text(st.turnout.map { "\(Int($0.rounded()))%" } ?? "–").font(.caption2.bold()).monospacedDigit()
                }
            case .rival:
                if let r = st.rivalParty {
                    HStack(spacing: 3) {
                        Circle().fill(Color(hex: r.c)).frame(width: 7, height: 7)
                        Text(st.value(r)).font(.caption2.bold()).monospacedDigit()
                    }
                } else {
                    Text("\(Int(st.counted))%").font(.caption2.bold()).monospacedDigit()
                }
            }
        }
    }
}

struct IslandMinimal: View {
    let st: ElectionActivityAttributes.ContentState
    var body: some View {
        if let p = st.focusParty {
            Text(st.metric == .pct ? "\(Int(p.p.rounded()))" : "\(p.s)")
                .font(.caption2.bold()).monospacedDigit()
                .foregroundStyle(Color(hex: p.c))
        } else {
            Text("\(Int(st.counted))").font(.caption2.bold())
        }
    }
}

/// Formación destacada en la isla expandida.
struct IslandFocusView: View {
    let st: ElectionActivityAttributes.ContentState
    var body: some View {
        if let p = st.focusParty {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Circle().fill(Color(hex: p.c)).frame(width: 7, height: 7)
                    Text(p.a).font(.caption2.bold()).lineLimit(1)
                }
                switch st.metric {
                case .pct:
                    Text(pctShort(p.p)).font(.title3.bold()).monospacedDigit()
                    if let dp = p.dp {
                        Text(String(format: "%+.1f pts", dp).replacingOccurrences(of: ".", with: ","))
                            .font(.caption2).foregroundStyle(dp >= 0 ? Color.green : Color.red)
                    }
                default:
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(p.s)").font(.title3.bold()).monospacedDigit()
                        if let d = p.d, d != 0 {
                            Text(String(format: "%+d", d)).font(.caption2.bold())
                                .foregroundStyle(d > 0 ? Color.green : Color.red)
                        }
                    }
                    Text(pctShort(p.p)).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
    }
}

struct PartiesRow: View {
    let parties: [CompactParty]
    var metric: IslandMetric = .auto
    var focus: String? = nil

    var body: some View {
        let showSeats = metric == .auto ? parties.contains { $0.s > 0 } : metric != .pct
        HStack(spacing: 6) {
            ForEach(parties, id: \.a) { p in
                VStack(spacing: 1) {
                    RoundedRectangle(cornerRadius: 2).fill(Color(hex: p.c)).frame(height: p.a == focus ? 5 : 3)
                    Text(p.a).font(.system(size: 10, weight: p.a == focus ? .heavy : .semibold))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(Color.white.opacity(0.85))
                    Text(showSeats ? "\(p.s)" : pctShort(p.p))
                        .font(.system(size: showSeats ? 17 : 12, weight: .bold, design: .rounded))
                        .monospacedDigit().foregroundStyle(Color.white)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    if metric == .both {
                        Text(pctShort(p.p)).font(.system(size: 9)).monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.7)).lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
