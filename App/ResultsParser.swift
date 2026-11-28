import Foundation

/// Lectura tolerante de JSON: acepta nombres de campo en inglés o español,
/// con o sin guiones bajos, para no romperse si la fuente cambia ligeramente el formato.
enum LJ {
    static func norm(_ k: String) -> String {
        k.lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    static func value(_ d: [String: Any], _ keys: [String]) -> Any? {
        // Respeta el orden de preferencia de `keys`
        var index: [String: Any] = [:]
        for (k, v) in d where !(v is NSNull) { index[norm(k)] = v }
        for k in keys { if let v = index[norm(k)] { return v } }
        return nil
    }

    /// Búsqueda en anchura por objetos anidados (no entra en arrays).
    static func find(_ any: Any?, _ keys: [String], depth: Int = 3) -> Any? {
        var level: [[String: Any]] = []
        if let d = any as? [String: Any] { level = [d] }
        var remaining = depth
        while !level.isEmpty {
            for d in level { if let v = value(d, keys) { return v } }
            guard remaining > 0 else { return nil }
            remaining -= 1
            level = level.flatMap { $0.values.compactMap { $0 as? [String: Any] } }
        }
        return nil
    }

    static func double(_ any: Any?) -> Double? {
        switch any {
        case let n as NSNumber:
            return n.doubleValue
        case let s as String:
            var t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: "")
            t = t.trimmingCharacters(in: .whitespaces)
            if t.contains(",") {
                t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            }
            return Double(t)
        case let d as [String: Any]:
            return double(value(d, ["pct", "percentage", "porcentaje", "value", "valor"]))
        default:
            return nil
        }
    }

    static func int(_ any: Any?) -> Int? {
        if let s = any as? String {
            let digits = s.filter { $0.isNumber }
            if !digits.isEmpty, !s.contains(","), s.filter({ $0 == "." }).count >= 1, Double(s) == nil {
                return Int(digits)
            }
        }
        return double(any).map { Int($0.rounded()) }
    }

    static func string(_ any: Any?) -> String? {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return nil
    }

    static func bool(_ any: Any?) -> Bool? {
        if let b = any as? Bool { return b }
        if let n = any as? NSNumber { return n.boolValue }
        if let s = any as? String { return ["true", "1", "si", "sí", "yes"].contains(s.lowercased()) }
        return nil
    }

    static func date(_ any: Any?) -> Date? {
        if let n = double(any), !(any is String) {
            return Date(timeIntervalSince1970: n > 10_000_000_000 ? n / 1000 : n)
        }
        guard let s = string(any) else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: s) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: s) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_ES")
        f.timeZone = TimeZone(identifier: "Europe/Madrid")
        for fmt in ["dd/MM/yyyy HH:mm:ss", "dd/MM/yyyy HH:mm", "yyyy-MM-dd HH:mm:ss", "HH:mm:ss dd/MM/yyyy", "HH:mm dd/MM/yyyy"] {
            f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    static func array(_ any: Any?) -> [[String: Any]]? {
        if let a = any as? [[String: Any]] { return a }
        if let a = any as? [Any] {
            let objs = a.compactMap { $0 as? [String: Any] }
            return objs.isEmpty ? nil : objs
        }
        // Algunos formatos usan un objeto indexado por siglas/código
        if let d = any as? [String: Any] {
            let objs: [[String: Any]] = d.compactMap { key, v in
                guard var o = v as? [String: Any] else { return nil }
                if o["acronym"] == nil && o["siglas"] == nil { o["siglas"] = key }
                return o
            }
            return objs.count == d.count && !objs.isEmpty ? objs : nil
        }
        return nil
    }
}

enum ResultsParser {
    static let partyListKeys = ["results", "resultados", "parties", "partidos", "candidaturas", "candidacies", "candidatos", "candidates"]
    static let nameKeys = ["name", "nombre", "denominacion", "candidacy_name", "candidatura", "candidacy", "party", "partido", "fullname"]
    static let acronymKeys = ["acronym", "siglas", "short", "shortname", "abbr", "abreviatura", "code"]
    static let votesKeys = ["votes", "votos", "nvotos", "num_votes"]
    static let pctKeys = ["pct", "percentage", "porcentaje", "percent", "pvotos", "share", "pct_votes"]
    static let seatsKeys = ["seats", "escanos", "escaños", "electos", "diputados", "senadores", "elected", "elegido", "electo"]
    static let colorKeys = ["color", "colour", "hex", "colorhex"]

    static func parse(_ json: Any, chamber: Chamber, scopeName: String, source: String, isSimulation: Bool) throws -> ElectionSnapshot {
        guard let root = json as? [String: Any] else { throw ProviderError.unexpectedFormat("La raíz no es un objeto JSON") }

        // --- Candidaturas
        let rawList = LJ.array(LJ.value(root, partyListKeys)) ?? LJ.array(LJ.find(root, partyListKeys))
        var parties: [PartyResult] = []
        for e in rawList ?? [] {
            var entry = e
            // La candidatura puede venir anidada: { "candidacy": { "name":…, "acronym":… }, "votes": … }
            for k in ["candidacy", "candidatura", "party", "partido"] {
                if let inner = LJ.value(e, [k]) as? [String: Any] {
                    for (ik, iv) in inner where entry[ik] == nil || entry[ik] is [String: Any] { entry[ik] = iv }
                    entry.removeValue(forKey: k)
                }
            }
            let name = LJ.string(LJ.value(entry, nameKeys)) ?? LJ.string(LJ.value(entry, acronymKeys)) ?? "?"
            let acronym = LJ.string(LJ.value(entry, acronymKeys)) ?? name
            let seatsAny = LJ.value(entry, seatsKeys)
            let seats: Int
            if let arr = seatsAny as? [Any] { seats = arr.count } else { seats = LJ.int(seatsAny) ?? 0 }
            parties.append(PartyResult(
                name: name,
                acronym: acronym,
                colorHex: LJ.string(LJ.value(entry, colorKeys)),
                votes: LJ.int(LJ.value(entry, votesKeys)) ?? 0,
                pct: LJ.double(LJ.value(entry, pctKeys)) ?? 0,
                seats: max(0, seats)
            ))
        }

        // --- Escrutinio
        var countedPct: Double? = nil
        var countedTables: Int? = nil
        var totalTables: Int? = nil
        let countedNode = LJ.value(root, ["counted", "escrutinio", "escrutado", "mesas"])
        if let cd = countedNode as? [String: Any] {
            countedPct = LJ.double(LJ.value(cd, ["pct", "percentage", "porcentaje", "counted_pct", "pct_counted"]))
            countedTables = LJ.int(LJ.value(cd, ["counted", "counted_tables", "tables_counted", "stations_counted", "escrutadas", "mesas_escrutadas", "count"]))
            totalTables = LJ.int(LJ.value(cd, ["total", "total_tables", "tables", "stations", "stations_total", "mesas", "mesas_totales"]))
        } else if let n = LJ.double(countedNode) {
            countedPct = n
        }
        if countedPct == nil {
            countedPct = LJ.double(LJ.find(root, ["counted_pct", "pct_counted", "escrutado_pct", "pct_escrutado", "porcentaje_escrutado", "mesas_escrutadas_pct"]))
        }
        if countedPct == nil, let c = countedTables, let t = totalTables, t > 0 {
            countedPct = Double(c) / Double(t) * 100
        }

        // --- Participación
        var census: Int? = nil, voters: Int? = nil, turnoutPct: Double? = nil, prevTurnout: Double? = nil
        var progress: [TurnoutPoint] = []
        let turnoutNode = LJ.value(root, ["turnout", "participacion", "participation"])
        if let td = turnoutNode as? [String: Any] {
            census = LJ.int(LJ.value(td, ["census", "censo", "electores", "electors"]))
            voters = LJ.int(LJ.value(td, ["voters", "votantes", "votes", "votos"]))
            turnoutPct = LJ.double(LJ.value(td, ["pct", "percentage", "porcentaje", "turnout_pct"]))
            prevTurnout = LJ.double(LJ.value(td, ["previous", "previous_pct", "prev", "anterior", "pct_prev"]))
            for p in LJ.array(LJ.value(td, ["progress", "avances", "history", "historico", "steps"])) ?? [] {
                guard let pct = LJ.double(LJ.value(p, ["pct", "percentage", "porcentaje", "value"])) else { continue }
                let label = LJ.string(LJ.value(p, ["label", "time", "hora", "name", "avance", "at"])) ?? "Avance \(progress.count + 1)"
                progress.append(TurnoutPoint(label: label, pct: pct,
                                             previousPct: LJ.double(LJ.value(p, ["previous", "previous_pct", "prev", "anterior", "pct_prev"]))))
            }
        } else if let n = LJ.double(turnoutNode) {
            turnoutPct = n
        }
        census = census ?? LJ.int(LJ.find(root, ["census", "censo", "electores"]))
        voters = voters ?? LJ.int(LJ.find(root, ["voters", "votantes"]))
        if turnoutPct == nil, let c = census, let v = voters, c > 0 { turnoutPct = Double(v) / Double(c) * 100 }

        // --- Totales
        let totalsNode = (LJ.value(root, ["totals", "totales"]) as? [String: Any]) ?? root
        let valid = LJ.int(LJ.value(totalsNode, ["valid", "validos", "votos_validos", "valid_votes"]))
        let blank = LJ.int(LJ.value(totalsNode, ["blank", "blancos", "en_blanco", "votos_blancos", "blank_votes"]))
        let null = LJ.int(LJ.value(totalsNode, ["null", "nulls", "nulos", "votos_nulos", "invalid", "null_votes"]))
        let candidacy = LJ.int(LJ.value(totalsNode, ["candidacies", "candidaturas", "a_candidaturas", "candidacy_votes"]))

        // Si la fuente no trae % por candidatura, se calcula sobre votos válidos
        if parties.allSatisfy({ $0.pct == 0 }) {
            let base = Double(valid ?? parties.reduce(0) { $0 + $1.votes })
            if base > 0 { for i in parties.indices { parties[i].pct = Double(parties[i].votes) / base * 100 } }
        }

        // --- Metadatos de escaños
        let seatsLabel = LJ.string(LJ.find(root, ["seats_label"]))
        let seatsSource = LJ.string(LJ.find(root, ["seats_source"]))
        let seatsTotal = LJ.int(LJ.find(root, ["seats_total", "total_seats", "escanos_totales", "seats_in_play", "a_elegir"]))

        let updated = LJ.date(LJ.find(root, ["updated_at", "updatedAt", "fecha_actualizacion", "actualizacion", "timestamp", "hora", "last_update"])) ?? Date()
        let phase = LJ.string(LJ.find(root, ["phase", "fase", "status", "estado"])) ?? ""
        let counted = min(100, max(0, countedPct ?? 0))
        let seq = LJ.string(LJ.find(root, ["seq", "sequence", "version"])) ?? "\(Int(counted * 1000))-\(Int(updated.timeIntervalSince1970))"

        var seatsNote: String? = nil
        if let l = seatsLabel, !l.isEmpty { seatsNote = l.count < 4 ? "Cálculo propio de Generales29N.com" : l }

        return ElectionSnapshot(
            chamber: chamber,
            scopeName: scopeName,
            seq: seq,
            phase: phase,
            countedPct: counted,
            countedTables: countedTables,
            totalTables: totalTables,
            census: census,
            voters: voters,
            turnoutPct: turnoutPct,
            previousTurnoutPct: prevTurnout,
            validVotes: valid,
            candidacyVotes: candidacy,
            blankVotes: blank,
            nullVotes: null,
            seatsInScope: seatsTotal,
            seatsOfficial: seatsSource?.lowercased() == "official",
            seatsNote: seatsNote,
            turnoutProgress: progress,
            parties: parties.filter { $0.votes > 0 || $0.seats > 0 || $0.pct > 0 || parties.count <= 30 },
            updatedAt: updated,
            fetchedAt: Date(),
            source: source,
            isSimulation: isSimulation
        )
    }
}

extension ElectionSnapshot {
    /// Añade los datos de la elección anterior (para comparar) emparejando por siglas.
    mutating func merge(previous: ElectionSnapshot) {
        var map: [String: PartyResult] = [:]
        for p in previous.parties { map[LJ.norm(p.acronym)] = p }
        for i in parties.indices {
            if let prev = map[LJ.norm(parties[i].acronym)] {
                parties[i].previousPct = prev.pct
                parties[i].previousSeats = prev.seats
            }
        }
        if previousTurnoutPct == nil { previousTurnoutPct = previous.turnoutPct }
    }
}
