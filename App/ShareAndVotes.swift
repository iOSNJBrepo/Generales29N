import SwiftUI
import UIKit

// MARK: - Abstención, voto en blanco y nulo

struct VotesCard: View {
    let s: ElectionSnapshot

    var body: some View {
        let p = s.prev
        let hasNow = (s.voters ?? 0) > 0
        if hasNow || p != nil {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Abstención, blanco y nulo").font(.headline)
                    if hasNow { CensusBar(s: s) }
                    VoteRow(title: "Abstención", icon: "person.fill.xmark", detail: "sobre el censo",
                            count: hasNow ? s.abstentionValue : nil,
                            pct: hasNow ? s.abstentionPctValue : nil, prev: p?.abstentionPct)
                    Divider()
                    VoteRow(title: "En blanco", icon: "doc", detail: "sobre los votos válidos",
                            count: (s.blankVotes ?? 0) > 0 ? s.blankVotes : nil,
                            pct: (s.blankVotes ?? 0) > 0 ? s.blankPctValue : nil, prev: p?.blankPct)
                    Divider()
                    VoteRow(title: "Nulos", icon: "xmark.square", detail: "sobre los votantes",
                            count: (s.nullVotes ?? 0) > 0 ? s.nullVotes : nil,
                            pct: (s.nullVotes ?? 0) > 0 ? s.nullPctValue : nil, prev: p?.nullPct)
                    if hasNow, let v = s.validVotes {
                        Text("Votos válidos: \(Fmt.int(v))" + (s.candidacyVotes.map { " · a candidaturas: \(Fmt.int($0))" } ?? ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !hasNow {
                        Text("Se muestran los datos de 2023 como referencia hasta que empiece el escrutinio.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct VoteRow: View {
    let title: String
    let icon: String
    let detail: String
    let count: Int?
    let pct: Double?
    let prev: Double?

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.bold())
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let pct {
                    Text(Fmt.pct(pct)).font(.subheadline.bold()).monospacedDigit()
                    if let count { Text(Fmt.int(count)).font(.caption2).foregroundStyle(.secondary).monospacedDigit() }
                    if let prev {
                        Text("\(Fmt.signed(pct - prev, decimals: 2)) pts vs 2023 (\(Fmt.pct(prev)))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                } else if let prev {
                    Text("2023: \(Fmt.pct(prev))").font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                } else {
                    Text("—").foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct CensusPart: Identifiable {
    var id: String { name }
    let name: String
    let value: Int
    let color: Color
}

/// Reparto del censo: candidaturas, blanco, nulo y abstención.
private struct CensusBar: View {
    let s: ElectionSnapshot

    var body: some View {
        let blank = s.blankVotes ?? 0
        let null = s.nullVotes ?? 0
        let abst = s.abstentionValue ?? 0
        let cand = s.candidacyVotes ?? max(0, (s.validVotes ?? 0) - blank)
        let parts: [CensusPart] = [
            CensusPart(name: "Candidaturas", value: cand, color: .accentColor),
            CensusPart(name: "Blanco", value: blank, color: Color(white: 0.85)),
            CensusPart(name: "Nulo", value: null, color: .orange),
            CensusPart(name: "Abstención", value: abst, color: Color.gray.opacity(0.35)),
        ]
        let total = max(parts.reduce(0) { $0 + $1.value }, 1)
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                HStack(spacing: 1) {
                    ForEach(parts) { part in
                        if part.value > 0 {
                            Rectangle().fill(part.color)
                                .frame(width: max(2, g.size.width * CGFloat(part.value) / CGFloat(total) - 1))
                        }
                    }
                    Spacer(minLength: 0)
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .frame(height: 14)
            HStack(spacing: 10) {
                ForEach(parts) { part in
                    HStack(spacing: 4) {
                        Circle().fill(part.color).frame(width: 7, height: 7)
                        Text(part.name).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - Tarjeta para compartir

struct ShareResultsSheet: View {
    let snapshot: ElectionSnapshot
    let favorites: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 22))
                        .shadow(radius: 12, y: 6)
                        .padding(.horizontal, 24)
                    ShareLink(item: Image(uiImage: image),
                              preview: SharePreview("Elecciones 29N · \(snapshot.scopeName)", image: Image(uiImage: image))) {
                        Label("Compartir imagen", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .prominentGlassButton(tint: .accentColor)
                    .padding(.horizontal, 24)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Compartir")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Cerrar") { dismiss() } }
            }
            .onAppear { render() }
        }
        .presentationDetents([.large])
    }

    @MainActor private func render() {
        let r = ImageRenderer(content: ShareCardView(s: snapshot, favorites: Set(favorites)))
        r.scale = 2.7
        image = r.uiImage
    }
}

/// Imagen de 1080 × 1350 (400 × 500 puntos a escala 2,7) (formato 4:5, buena para redes y WhatsApp).
struct ShareCardView: View {
    let s: ElectionSnapshot
    let favorites: Set<String>

    static func dateText(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_ES")
        f.dateFormat = "d 'de' MMMM, HH:mm"
        return f.string(from: d)
    }

    private static let bgTop = Color(red: 0.16, green: 0.12, blue: 0.42)
    private static let bgBottom = Color(red: 0.05, green: 0.04, blue: 0.14)

    var body: some View {
        let pre = s.isPreResults
        let table = s.seatsTable(use2023: pre)
        let total = pre ? max(table.reduce(0) { $0 + $1.seats }, 1) : s.totalSeatsForDisplay
        let rows: [PartyResult] = pre ? Array(table.prefix(6)) : Array(s.sortedParties.prefix(6))

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("ELECCIONES GENERALES · 29N")
                        .font(.system(size: 10, weight: .bold)).tracking(1.2)
                        .foregroundStyle(Color.white.opacity(0.6))
                    Text("\(s.chamber.title) · \(s.scopeName)")
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white).lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text(pre ? "2023" : Fmt.pct(s.countedPct, decimals: 2))
                        .font(.system(size: 22, weight: .heavy, design: .rounded)).monospacedDigit()
                        .foregroundStyle(Color.white)
                    Text(pre ? "referencia" : "escrutado")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.white.opacity(0.6))
                }
            }

            if total >= 20 && !table.isEmpty {
                VStack(spacing: 4) {
                    HemicycleView(parties: table, totalSeats: total)
                        .frame(height: 140)
                    Text("Mayoría absoluta: \(total / 2 + 1)")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.white.opacity(0.6))
                }
            }

            VStack(spacing: 5) {
                ForEach(rows) { p in
                    let color = Color(hex: p.colorHex ?? PartyColors.hex(for: p.acronym))
                    let pct = pre ? (p.previousPct ?? p.pct) : p.pct
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 5, height: 20)
                        if favorites.contains(p.key) {
                            Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(.yellow)
                        }
                        Text(p.acronym).font(.system(size: 14, weight: .bold)).foregroundStyle(Color.white).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(Fmt.pct(pct)).font(.system(size: 13)).monospacedDigit().foregroundStyle(Color.white.opacity(0.85))
                        if !pre, let ps = p.previousSeats {
                            let d = p.seats - ps
                            Text(d == 0 ? "=" : String(format: "%+d", d))
                                .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(d > 0 ? Color.green : (d < 0 ? Color.red : Color.white.opacity(0.5)))
                                .frame(width: 26, alignment: .trailing)
                        }
                        Text("\(p.seats)")
                            .font(.system(size: 17, weight: .heavy, design: .rounded)).monospacedDigit()
                            .foregroundStyle(Color.white)
                            .frame(minWidth: 34, alignment: .trailing)
                    }
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))

            Spacer(minLength: 0)

            HStack {
                if let t = s.turnoutPct {
                    Text("Participación \(Fmt.pct(t))")
                }
                Spacer()
                Text(Self.dateText(s.updatedAt))
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.7))
            Text("Fuente: Ministerio del Interior · resultados provisionales · Elecciones 29N")
                .font(.system(size: 8)).foregroundStyle(Color.white.opacity(0.45))
        }
        .padding(22)
        .frame(width: 400, height: 500, alignment: .top)
        .clipped()
        .background(LinearGradient(colors: [Self.bgTop, Self.bgBottom], startPoint: .top, endPoint: .bottom))
        .environment(\.colorScheme, .dark)
    }
}
