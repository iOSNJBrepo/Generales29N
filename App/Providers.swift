import Foundation

enum ProviderError: LocalizedError {
    case missingKey, invalidKey, notFound(String), rateLimited(Int), http(Int), unexpectedFormat(String), missingURL

    var errorDescription: String? {
        switch self {
        case .missingKey: return "Falta la clave de API. Añádela en Ajustes › Fuente de datos."
        case .invalidKey: return "La clave de API no es válida o ha sido revocada."
        case .notFound(let p): return "La fuente todavía no publica este ámbito (\(p))."
        case .rateLimited(let s): return "Demasiadas peticiones. Reintentando en \(s) s."
        case .http(let c): return "Error del servidor (HTTP \(c))."
        case .unexpectedFormat(let m): return "Formato de datos inesperado: \(m)"
        case .missingURL: return "Configura la URL de datos en Ajustes."
        }
    }
}

protocol ElectionProvider {
    func fetch(chamber: Chamber, scope: Scope) async throws -> ElectionSnapshot
    func municipalities(chamber: Chamber, province: Scope) async throws -> [Scope]
}

extension ElectionProvider {
    func municipalities(chamber: Chamber, province: Scope) async throws -> [Scope] { [] }
}

enum HTTP {
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 20
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    static func json(_ url: URL, headers: [String: String] = [:]) async throws -> Any {
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200..<300: break
        case 401: throw ProviderError.missingKey
        case 403: throw ProviderError.invalidKey
        case 404: throw ProviderError.notFound(url.lastPathComponent)
        case 429:
            let retry = Int((resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 30
            throw ProviderError.rateLimited(retry)
        default: throw ProviderError.http(code)
        }
        do {
            return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw ProviderError.unexpectedFormat("no es JSON")
        }
    }
}

// MARK: - Generales29N (resultados provisionales del Ministerio del Interior, normalizados)

actor HistoryCache {
    static let shared = HistoryCache()
    private var store: [String: ElectionSnapshot] = [:]
    private var misses: Set<String> = []

    func get(_ key: String) -> ElectionSnapshot?? {
        if misses.contains(key) { return .some(nil) }
        if let s = store[key] { return .some(s) }
        return nil
    }

    func set(_ key: String, _ value: ElectionSnapshot?) {
        if let value { store[key] = value } else { misses.insert(key) }
    }
}

struct Generales29NProvider: ElectionProvider {
    let apiKey: String
    let simulacro: Bool

    static let root = URL(string: "https://api.generales29n.com/v1/")!
    static let attribution = "Fuente: Ministerio del Interior · Datos: Generales29N.com (Color Vivo)"

    struct Manifest {
        var seq: String
        var phase: String
        var embargo: Bool
        var countedPct: Double?
        var bases: [URL]
        var raw: [String: Any]
    }

    private var headers: [String: String] { ["X-Api-Key": apiKey.trimmingCharacters(in: .whitespacesAndNewlines)] }

    func electionID(_ c: Chamber) -> String { "\(c.rawValue)-\(simulacro ? "simulacro" : "2026-11")" }

    func manifest(_ chamber: Chamber) async throws -> Manifest {
        let id = electionID(chamber)
        let manifestURL = URL(string: "\(id)/manifest.json", relativeTo: Self.root)!.absoluteURL
        guard let m = try await HTTP.json(manifestURL, headers: headers) as? [String: Any] else {
            throw ProviderError.unexpectedFormat("manifest")
        }
        var bases: [URL] = []
        if var b = LJ.string(LJ.value(m, ["base", "base_path", "basePath", "prefix"])) {
            if !b.hasSuffix("/") { b += "/" }
            if let u = URL(string: b, relativeTo: Self.root)?.absoluteURL { bases.append(u) }
            let manifestDir = manifestURL.deletingLastPathComponent()
            if let u = URL(string: b, relativeTo: manifestDir)?.absoluteURL, !bases.contains(u) { bases.append(u) }
        }
        let fallback = URL(string: "\(id)/", relativeTo: Self.root)!.absoluteURL
        if !bases.contains(fallback) { bases.append(fallback) }

        return Manifest(
            seq: LJ.string(LJ.value(m, ["seq", "sequence"])) ?? UUID().uuidString,
            phase: LJ.string(LJ.value(m, ["phase", "fase"])) ?? "",
            embargo: LJ.bool(LJ.value(m, ["embargo"])) ?? false,
            countedPct: LJ.double(LJ.value(m, ["counted_pct", "countedPct"])),
            bases: bases,
            raw: m
        )
    }

    private func firstJSON(_ urls: [URL]) async throws -> Any {
        var lastError: Error = ProviderError.notFound("?")
        for u in urls {
            do { return try await HTTP.json(u, headers: headers) }
            catch ProviderError.notFound(let p) { lastError = ProviderError.notFound(p) }
        }
        throw lastError
    }

    func fetch(chamber: Chamber, scope: Scope) async throws -> ElectionSnapshot {
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ProviderError.missingKey }
        let m = try await manifest(chamber)

        if m.embargo || ["pre"].contains(m.phase.lowercased()) && m.countedPct == nil {
            return ElectionSnapshot(chamber: chamber, scopeName: scope.name, seq: m.seq,
                                    phase: m.embargo ? "embargo" : m.phase, countedPct: 0,
                                    countedTables: nil, totalTables: nil, census: nil, voters: nil,
                                    turnoutPct: nil, previousTurnoutPct: nil, validVotes: nil, candidacyVotes: nil,
                                    blankVotes: nil, nullVotes: nil, seatsInScope: nil, seatsOfficial: false,
                                    seatsNote: nil, turnoutProgress: [], parties: [], updatedAt: Date(),
                                    fetchedAt: Date(), source: Self.attribution, isSimulation: simulacro)
        }

        let json = try await firstJSON(m.bases.map { URL(string: scope.path, relativeTo: $0)!.absoluteURL })
        var snap = try ResultsParser.parse(json, chamber: chamber, scopeName: scope.name,
                                           source: Self.attribution, isSimulation: simulacro)
        snap.seq = m.seq + "|" + snap.seq
        if snap.phase.isEmpty { snap.phase = m.phase }
        if snap.countedPct == 0, scope.kind == .nacional, let c = m.countedPct { snap.countedPct = c }

        if let prev = await history(chamber: chamber, scope: scope) { snap.merge(previous: prev) }
        return snap
    }

    /// Resultados de julio de 2023 para comparar.
    func history(chamber: Chamber, scope: Scope) async -> ElectionSnapshot? {
        let key = "\(chamber.rawValue)|\(scope.id)"
        if let cached = await HistoryCache.shared.get(key) { return cached }
        let url = URL(string: "hist/\(chamber.rawValue)-2023-07/\(scope.path)", relativeTo: Self.root)!.absoluteURL
        var result: ElectionSnapshot? = nil
        if let json = try? await HTTP.json(url, headers: headers) {
            result = try? ResultsParser.parse(json, chamber: chamber, scopeName: scope.name, source: "", isSimulation: false)
        }
        await HistoryCache.shared.set(key, result)
        return result
    }

    func municipalities(chamber: Chamber, province: Scope) async throws -> [Scope] {
        let m = try await manifest(chamber)
        let json = try await firstJSON(m.bases.map { URL(string: "_idx/mun/\(province.code).json", relativeTo: $0)!.absoluteURL })
        return MunicipalityIndex.parse(json, provinceCode: province.code)
    }
}

enum MunicipalityIndex {
    static func parse(_ json: Any, provinceCode: String) -> [Scope] {
        var out: [Scope] = []
        func add(_ d: [String: Any], fallbackName: String? = nil) {
            let name = LJ.string(LJ.value(d, ["name", "nombre", "municipio", "label"])) ?? fallbackName ?? "?"
            let code = LJ.string(LJ.value(d, ["code", "codigo", "ine", "id", "cod"])) ?? name
            let path = LJ.string(LJ.value(d, ["path", "file", "url", "href", "ruta"]))
            out.append(Scope(kind: .municipio, code: code, name: name, customPath: path ?? "mun/\(provinceCode)/\(code).json"))
        }
        if let arr = LJ.array(json) {
            arr.forEach { add($0) }
        } else if let d = json as? [String: Any] {
            if let inner = LJ.array(LJ.value(d, ["municipios", "municipalities", "items", "data", "mun"])) {
                inner.forEach { add($0) }
            } else {
                for (k, v) in d {
                    if let s = v as? String {
                        if s.hasSuffix(".json") {
                            out.append(Scope(kind: .municipio, code: k, name: k, customPath: s))
                        } else {
                            out.append(Scope(kind: .municipio, code: k, name: s, customPath: nil))
                        }
                    } else if let o = v as? [String: Any] {
                        add(o, fallbackName: k)
                    }
                }
            }
        }
        return out.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }
}

// MARK: - URL configurable (por ejemplo, ficheros JSON de la web oficial de resultados)

struct TemplateProvider: ElectionProvider {
    /// Ejemplo: https://ejemplo.es/{camara}/{ambito}
    /// {camara} → congreso|senado · {ambito} → es.json, prov/28.json, ccaa/13.json…
    /// {codigo} → código INE del ámbito · {tipo} → nacional|ccaa|provincia|cera|municipio
    let template: String

    func fetch(chamber: Chamber, scope: Scope) async throws -> ElectionSnapshot {
        let t = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw ProviderError.missingURL }
        let s = t.replacingOccurrences(of: "{camara}", with: chamber.rawValue)
            .replacingOccurrences(of: "{ambito}", with: scope.path)
            .replacingOccurrences(of: "{codigo}", with: scope.code)
            .replacingOccurrences(of: "{tipo}", with: scope.kind.rawValue)
        guard let url = URL(string: s) else { throw ProviderError.missingURL }
        var headers: [String: String] = [:]
        if let host = url.host, host.contains("29neleccionesgenerales") {
            // La web oficial puede exigir las mismas cabeceras que manda el navegador
            let origin = "https://\(host)"
            headers["Referer"] = origin + "/"
            headers["Origin"] = origin
            headers["User-Agent"] = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        }
        let json = try await HTTP.json(url, headers: headers)
        let official = url.host?.contains("29neleccionesgenerales") ?? false
        return try ResultsParser.parse(json, chamber: chamber, scopeName: scope.name,
                                       source: official ? "Fuente: Ministerio del Interior (\(url.host ?? ""))" : "Fuente: \(url.host ?? "URL configurada")",
                                       isSimulation: false)
    }
}

// MARK: - Simulación local (para probar Live Activity y notificaciones sin conexión ni clave)

struct SimulationProvider: ElectionProvider {
    let start: Double
    /// Minutos que tarda la simulación en llegar al 100 %.
    var duration: Double = 25

    private static let base: [(String, String, String, Double)] = [
        ("Partido Azul", "AZUL", "#1F6FD1", 32), ("Partido Rojo", "ROJO", "#E0312E", 29),
        ("Partido Verde", "VERDE", "#2DA44E", 13), ("Partido Morado", "MORADO", "#8250DF", 11),
        ("Partido Naranja", "NARANJA", "#F08A24", 5), ("Partido Amarillo", "AMARILLO", "#D4A72C", 4),
        ("Otras candidaturas", "OTROS", "#8C959F", 6),
    ]

    func fetch(chamber: Chamber, scope: Scope) async throws -> ElectionSnapshot {
        let elapsed = max(0, Date().timeIntervalSince1970 - start)
        let counted = min(100, elapsed / 60 / duration * 100)
        var seed: UInt32 = 7
        for u in (scope.id + chamber.rawValue).unicodeScalars { seed = seed &* 31 &+ u.value }

        let progress = counted / 100
        var shares: [Double] = Self.base.enumerated().map { i, p in
            let wobble = sin(Double(seed % 97) + Double(i) * 1.7) * 3.5 * (1 - progress)
            let local = sin(Double(seed % 13) + Double(i)) * 2.0
            return max(0.5, p.3 + wobble + (scope.kind == .nacional ? 0 : local))
        }
        let total = shares.reduce(0, +)
        shares = shares.map { $0 / total * 96 } // 4 % en blanco aprox.

        let census = scope.kind == .nacional ? 37_400_000 : 1_200_000 + Int(seed % 900_000)
        let turnout = 68.0 + Double(seed % 50) / 10
        let voters = Int(Double(census) * turnout / 100)
        let counting = Int(Double(voters) * progress)
        let blank = Int(Double(counting) * 0.009)
        let null = Int(Double(counting) * 0.011)
        let valid = counting - null
        let seatsInPlay = scope.kind == .nacional ? chamber.totalSeats : (chamber == .senado ? 4 : 5 + Int(seed % 30))

        var parties = Self.base.enumerated().map { i, p in
            PartyResult(name: p.0, acronym: p.1, colorHex: p.2,
                        votes: Int(Double(valid) * shares[i] / 100), pct: shares[i], seats: 0)
        }
        if counting > 0 {
            let seats = Self.dhondt(votes: parties.map { $0.acronym == "OTROS" ? 0 : $0.votes },
                                    seats: seatsInPlay, threshold: 0.03, validVotes: valid)
            for i in parties.indices { parties[i].seats = seats[i] }
        }

        return ElectionSnapshot(
            chamber: chamber, scopeName: scope.name, seq: String(Int(counted * 100)),
            phase: counted >= 100 ? "provisional_final" : (counted > 0 ? "results" : "turnout"),
            countedPct: counted, countedTables: Int(60_000 * progress), totalTables: 60_000,
            census: census, voters: voters, turnoutPct: turnout, previousTurnoutPct: 66.6,
            validVotes: valid, candidacyVotes: valid - blank, blankVotes: blank, nullVotes: null,
            seatsInScope: seatsInPlay, seatsOfficial: false, seatsNote: "Datos ficticios de simulación",
            turnoutProgress: [
                TurnoutPoint(label: "14:00", pct: turnout * 0.55, previousPct: 40.4),
                TurnoutPoint(label: "18:00", pct: turnout * 0.82, previousPct: 53.1),
            ],
            parties: parties, updatedAt: Date(), fetchedAt: Date(),
            source: "SIMULACIÓN · datos inventados para pruebas", isSimulation: true
        )
    }

    static func dhondt(votes: [Int], seats: Int, threshold: Double, validVotes: Int) -> [Int] {
        var result = Array(repeating: 0, count: votes.count)
        let minVotes = Double(validVotes) * threshold
        let eligible = votes.enumerated().filter { Double($0.element) >= minVotes && $0.element > 0 }.map { $0.offset }
        guard !eligible.isEmpty else { return result }
        for _ in 0..<seats {
            var best = eligible[0]
            var bestQ = -1.0
            for i in eligible {
                let q = Double(votes[i]) / Double(result[i] + 1)
                if q > bestQ { bestQ = q; best = i }
            }
            result[best] += 1
        }
        return result
    }
}
