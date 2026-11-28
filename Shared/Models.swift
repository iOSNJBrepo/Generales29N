import Foundation

enum Chamber: String, Codable, CaseIterable, Identifiable {
    case congreso, senado

    var id: String { rawValue }
    var title: String { self == .congreso ? "Congreso" : "Senado" }
    /// Escaños que se eligen en toda España (el Senado tiene además senadores autonómicos que no salen de las urnas).
    var totalSeats: Int { self == .congreso ? 350 : 208 }
}

struct PartyResult: Codable, Hashable, Identifiable {
    var id: String { acronym + "|" + name }
    var name: String
    var acronym: String
    var colorHex: String?
    var votes: Int
    var pct: Double
    var seats: Int
    var previousPct: Double? = nil
    var previousSeats: Int? = nil
    /// Agrupación (p. ej. PSC y PSdeG se agrupan con PSOE).
    var group: String? = nil

    var key: String { acronym.uppercased() }
}

struct CandidateResult: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var party: String
    var colorHex: String?
    var votes: Int
    var pct: Double
    var elected: Bool
    var order: Int
}

struct VoteTotals: Codable, Hashable {
    var turnoutPct: Double?
    var abstention: Int?
    var abstentionPct: Double?
    var blank: Int?
    var blankPct: Double?
    var null: Int?
    var nullPct: Double?
    var voters: Int?
}

struct TurnoutPoint: Codable, Hashable, Identifiable {
    var id: String { label }
    var label: String
    var pct: Double
    var previousPct: Double?
}

struct ElectionSnapshot: Codable, Equatable {
    var chamber: Chamber
    var scopeName: String
    var seq: String
    var phase: String
    var countedPct: Double
    var countedTables: Int?
    var totalTables: Int?
    var census: Int?
    var voters: Int?
    var turnoutPct: Double?
    var previousTurnoutPct: Double?
    var validVotes: Int?
    var candidacyVotes: Int?
    var blankVotes: Int?
    var nullVotes: Int?
    var seatsInScope: Int?
    var seatsOfficial: Bool
    var seatsNote: String?
    var turnoutProgress: [TurnoutPoint]
    var parties: [PartyResult]
    var updatedAt: Date
    var fetchedAt: Date
    var source: String
    var isSimulation: Bool
    /// Formaciones que concurrieron en 2023 y no se presentan ahora (solo datos de 2023).
    var previousOnly: [PartyResult] = []
    /// Candidatos (Senado: voto a personas).
    var candidates: [CandidateResult] = []
    /// Abstención y porcentajes oficiales (blancos sobre válidos, nulos sobre votantes).
    var abstention: Int? = nil
    var abstentionPct: Double? = nil
    var blankPct: Double? = nil
    var nullPct: Double? = nil
    /// Mismos datos de las generales de 2023 en este ámbito.
    var prev: VoteTotals? = nil

    /// Abstención calculada si la fuente no la trae.
    var abstentionValue: Int? {
        if let a = abstention { return a }
        if let c = census, let v = voters, c > 0, v > 0 { return max(0, c - v) }
        return nil
    }
    var abstentionPctValue: Double? {
        if let p = abstentionPct, p > 0 { return p }
        if let a = abstentionValue, let c = census, c > 0, (voters ?? 0) > 0 { return Double(a) / Double(c) * 100 }
        return nil
    }
    var blankPctValue: Double? {
        if let p = blankPct, p > 0 { return p }
        if let b = blankVotes, let v = validVotes, v > 0 { return Double(b) / Double(v) * 100 }
        return nil
    }
    var nullPctValue: Double? {
        if let p = nullPct, p > 0 { return p }
        if let n = nullVotes, let v = voters, v > 0 { return Double(n) / Double(v) * 100 }
        return nil
    }

    var sortedParties: [PartyResult] {
        parties.sorted {
            ($0.seats, $0.votes, $0.pct, $0.previousSeats ?? 0, $0.previousPct ?? 0) >
            ($1.seats, $1.votes, $1.pct, $1.previousSeats ?? 0, $1.previousPct ?? 0)
        }
    }

    /// Todavía no hay votos escrutados.
    var isPreResults: Bool { !parties.contains { $0.votes > 0 || $0.seats > 0 } }

    /// Formaciones con escaño, actuales o de 2023.
    func seatsTable(use2023: Bool) -> [PartyResult] {
        let list: [PartyResult]
        if use2023 {
            list = (parties + previousOnly).compactMap { p in
                guard let s = p.previousSeats, s > 0 else { return nil }
                var q = p
                q.seats = s
                q.pct = p.previousPct ?? 0
                return q
            }
        } else {
            list = parties.filter { $0.seats > 0 }
        }
        return list.sorted { ($0.seats, $0.pct) > ($1.seats, $1.pct) }
    }

    var totalSeatsForDisplay: Int {
        if let s = seatsInScope, s > 0 { return s }
        let sum = parties.reduce(0) { $0 + $1.seats }
        return sum > 0 ? sum : chamber.totalSeats
    }

    var majority: Int { totalSeatsForDisplay / 2 + 1 }

    /// Línea corta para notificaciones: "Escrutado 54,32 % · PP 140 · PSOE 118 …"
    func summaryLine(maxParties: Int = 5) -> String {
        var parts = ["Escrutado \(Fmt.pct(countedPct))"]
        let top = sortedParties.prefix(maxParties)
        let anySeats = top.contains { $0.seats > 0 }
        for p in top {
            parts.append(anySeats ? "\(p.acronym) \(p.seats)" : "\(p.acronym) \(Fmt.pct(p.pct, decimals: 1))")
        }
        return parts.joined(separator: " · ")
    }
}

enum Fmt {
    static func pct(_ v: Double, decimals: Int = 2) -> String {
        let s = String(format: "%.\(decimals)f", v).replacingOccurrences(of: ".", with: ",")
        return s + " %"
    }

    static func int(_ v: Int?) -> String {
        guard let v else { return "—" }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "es_ES")
        f.usesGroupingSeparator = true
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }

    static func signed(_ v: Double, decimals: Int = 1) -> String {
        let s = String(format: "%+.\(decimals)f", v).replacingOccurrences(of: ".", with: ",")
        return s
    }
}

/// Colores de respaldo cuando la fuente no trae color de la candidatura.
enum PartyColors {
    static let known: [String: String] = [
        "PP": "#1D84CE", "PSOE": "#E30613", "PSC": "#E30613", "VOX": "#63BE21",
        "SUMAR": "#E51C55", "ERC": "#FFB232", "JUNTS": "#20C0B2", "EH BILDU": "#00D0B6",
        "BILDU": "#00D0B6", "EAJ-PNV": "#2C8E33", "PNV": "#2C8E33", "BNG": "#76B3DD",
        "CCA": "#FFD700", "CC": "#FFD700", "UPN": "#2A52BE", "PODEMOS": "#6B2E68",
        "SALF": "#6E6E6E", "SE ACABÓ LA FIESTA": "#6E6E6E", "PACMA": "#9ACD32", "CUP": "#FFED00",
    ]

    static func hex(for acronym: String) -> String {
        let key = acronym.uppercased().trimmingCharacters(in: .whitespaces)
        if let c = known[key] { return c }
        // Color estable derivado del nombre
        var h: UInt32 = 5381
        for u in key.unicodeScalars { h = (h &* 33) &+ u.value }
        let palette = ["#8C959F", "#A371F7", "#DB6D28", "#3FB950", "#58A6FF", "#D29922", "#F778BA", "#79C0FF"]
        return palette[Int(h % UInt32(palette.count))]
    }
}
