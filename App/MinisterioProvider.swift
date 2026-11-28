import Foundation

// MARK: - Fuente oficial: backend-difu de resultados.29neleccionesgenerales.com
//
// getConfig            → versión, fase (0 mesas, 1 participación, 2 escrutinio), avance, polling
// getNomenclator       → ámbitos por elección (elec 2 Congreso, 3 Senado) con id hexadecimal "c"
// getPartidosColorAgrup→ catálogo de candidaturas (siglas, color, agrupación) por convocatoria
// getScopeData/{c}/{order}/{elec}/{momento}/0 → datos de un ámbito (momento 0 día, 1 noche)
// getHome/{elec}       → resumen nacional
// Las cifras vienen como {"pro": valor, "def": valor}.

struct DifuScope: Codable, Hashable {
    var i: Int
    var c: String
    var co: String
    var n: String
    var l: Int
    var children: [Int: [Int]]
    var parents: [Int: [Int]]
}

struct DifuElection: Codable {
    var elec: Int
    var ord: Int
    var name: String
    var levelOrder: [Int]
    var scopes: [DifuScope]

    var root: DifuScope? { scopes.first { $0.l == 1 } ?? scopes.first }
}

struct DifuNomenclator: Codable {
    var version: Int
    var levels: [Int: String]
    var elections: [Int: DifuElection]
}

struct DifuParty {
    var siglas: String
    var nombre: String
    var color: String?
    var agrupacion: String?
}

enum DifuError: LocalizedError {
    case http(Int), format(String), noElection
    var errorDescription: String? {
        switch self {
        case .http(let c): return c == 403 ? "La web oficial todavía no publica estos datos." : "Error de la web oficial (HTTP \(c))."
        case .format(let m): return "Formato inesperado de la web oficial: \(m)"
        case .noElection: return "La web oficial no tiene esta elección en su nomenclátor."
        }
    }
}

actor DifuStore {
    static let shared = DifuStore()

    static let hosts = ["https://resultados.29neleccionesgenerales.com", "https://resultados.29neleccionesgenerales.es"]
    private var host = hosts[0]

    private var config: (at: Date, json: [String: Any])?
    private var nomen: DifuNomenclator?
    private var catalog: (version: Int, map: [String: DifuParty])?
    private var workingOrder: [Int: Int] = [:]

    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 25
        c.timeoutIntervalForResource = 180
        return URLSession(configuration: c)
    }()

    func get(_ path: String) async throws -> Any {
        var lastError: Error = DifuError.http(0)
        for h in [host] + Self.hosts.filter({ $0 != host }) {
            guard let url = URL(string: h + "/backend-difu/" + path) else { continue }
            var req = URLRequest(url: url)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue(h + "/", forHTTPHeaderField: "Referer")
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
            do {
                let (data, resp) = try await Self.session.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(code) else {
                    lastError = DifuError.http(code)
                    if code == 403 || code == 404 { throw lastError } // mismo resultado en el otro dominio
                    continue
                }
                host = h
                return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            } catch let e as DifuError {
                throw e
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    // MARK: Config

    func getConfig(maxAge: TimeInterval = 10) async throws -> [String: Any] {
        if let c = config, Date().timeIntervalSince(c.at) < maxAge { return c.json }
        guard let j = try await get("web/getConfig") as? [String: Any] else { throw DifuError.format("getConfig") }
        config = (Date(), j)
        return j
    }

    // MARK: Nomenclátor (15 MB: se cachea en disco por versión)

    private var nomenURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("difu-nomenclator.json")
    }

    func nomenclator(version: Int) async throws -> DifuNomenclator {
        if let n = nomen, n.version == version || version == 0 { return n }
        if let data = try? Data(contentsOf: nomenURL),
           let n = try? JSONDecoder().decode(DifuNomenclator.self, from: data),
           n.version == version || version == 0 {
            nomen = n
            return n
        }
        let raw = try await get("nomenclator/getNomenclator")
        let n = try Self.parseNomenclator(raw)
        nomen = n
        if let data = try? JSONEncoder().encode(n) { try? data.write(to: nomenURL, options: .atomic) }
        return n
    }

    static func parseNomenclator(_ raw: Any) throws -> DifuNomenclator {
        guard let root = raw as? [String: Any] else { throw DifuError.format("nomenclátor") }
        var levels: [Int: String] = [:]
        for l in root["levels"] as? [[String: Any]] ?? [] {
            if let v = LJ.int(l["l"]), let n = l["n"] as? String { levels[v] = n }
        }
        var meta: [Int: (ord: Int, name: String, order: [Int])] = [:]
        for e in root["elec"] as? [[String: Any]] ?? [] {
            if let el = LJ.int(e["elec"]) {
                meta[el] = (LJ.int(e["ord"]) ?? 1, e["n"] as? String ?? "", (e["ordAmb"] as? [Any] ?? []).compactMap { LJ.int($0) })
            }
        }
        var elections: [Int: DifuElection] = [:]
        for e in root["amb"] as? [[String: Any]] ?? [] {
            guard let el = LJ.int(e["elec"]) else { continue }
            var scopes: [DifuScope] = []
            for a in e["ambitos"] as? [[String: Any]] ?? [] {
                func rel(_ key: String) -> [Int: [Int]] {
                    var out: [Int: [Int]] = [:]
                    for h in a[key] as? [[String: Any]] ?? [] {
                        if let lv = LJ.int(h["l"]) { out[lv] = (h["p"] as? [Any] ?? []).compactMap { LJ.int($0) } }
                    }
                    return out
                }
                scopes.append(DifuScope(i: LJ.int(a["i"]) ?? scopes.count,
                                        c: LJ.string(a["c"]) ?? "",
                                        co: LJ.string(a["co"]) ?? "",
                                        n: a["n"] as? String ?? "?",
                                        l: LJ.int(a["l"]) ?? 0,
                                        children: rel("h"),
                                        parents: rel("p")))
            }
            let m = meta[el]
            elections[el] = DifuElection(elec: el, ord: m?.ord ?? LJ.int(e["ord"]) ?? 1,
                                         name: m?.name ?? "", levelOrder: m?.order ?? [], scopes: scopes)
        }
        guard !elections.isEmpty else { throw DifuError.format("nomenclátor sin elecciones") }
        return DifuNomenclator(version: LJ.int(root["ver"]) ?? 0, levels: levels, elections: elections)
    }

    // MARK: Catálogo de candidaturas

    func parties(version: Int) async -> [String: DifuParty] {
        if let c = catalog, c.version == version, !c.map.isEmpty { return c.map }
        var map: [String: DifuParty] = [:]
        if let root = try? await get("nomenclator/getPartidosColorAgrup") as? [String: Any] {
            for e in root["elecciones"] as? [[String: Any]] ?? [] {
                let el = LJ.int(e["eleccion"]) ?? 0
                for (conv, v) in e["convocatoria"] as? [String: Any] ?? [:] {
                    for (code, p) in (v as? [String: Any])?["partidos"] as? [String: Any] ?? [:] {
                        guard let p = p as? [String: Any] else { continue }
                        map["\(el)|\(conv)|\(Int(code) ?? -1)"] = DifuParty(
                            siglas: p["siglas"] as? String ?? code,
                            nombre: p["nombre"] as? String ?? "",
                            color: p["color"] as? String,
                            agrupacion: LJ.string(p["agrupacion"]))
                    }
                }
            }
        }
        catalog = (version, map)
        return map
    }

    func order(for elec: Int) -> Int? { workingOrder[elec] }
    func setOrder(_ o: Int, for elec: Int) { workingOrder[elec] = o }
}

struct MinisterioProvider: ElectionProvider {
    static let attribution = "Fuente: Ministerio del Interior · resultados.29neleccionesgenerales.com"

    static func elec(_ c: Chamber) -> Int { c == .congreso ? 2 : 3 }

    /// Elige el valor según la fuente (provisional/definitivo).
    static func pv(_ any: Any?, _ src: String) -> Double? {
        if let d = any as? [String: Any] {
            for k in [src, "pro", "def"] { if let v = num(d[k]) { return v } }
            return d.values.compactMap { num($0) }.first
        }
        return num(any)
    }

    static func pvString(_ any: Any?, _ src: String) -> String? {
        if let d = any as? [String: Any] { return (d[src] ?? d["pro"] ?? d["def"]).flatMap { LJ.string($0) } }
        return LJ.string(any)
    }

    private static func num(_ any: Any?) -> Double? {
        if any is [String: Any] { return nil }
        return LJ.double(any)
    }

    // MARK: Ámbitos

    static func resolve(_ scope: Scope, in el: DifuElection) -> DifuScope? {
        if let id = scope.remoteId, let s = el.scopes.first(where: { $0.c == id }) { return s }
        switch scope.kind {
        case .nacional:
            return el.root
        case .provincia:
            return el.scopes.first { $0.l == 30 && $0.co == scope.code }
                ?? el.scopes.first { $0.l == 30 && LJ.norm($0.n) == LJ.norm(scope.name) }
        case .ccaa:
            let target = LJ.norm(scope.name)
            return el.scopes.first { $0.l == 20 && (LJ.norm($0.n).contains(target) || target.contains(LJ.norm($0.n))) }
        default:
            return el.scopes.first { LJ.norm($0.n) == LJ.norm(scope.name) }
        }
    }

    static func makeScope(_ s: DifuScope, levels: [Int: String]) -> Scope {
        let kind: Scope.Kind
        switch s.l {
        case 1: kind = .nacional
        case 20: kind = .ccaa
        case 30: kind = .provincia
        default: kind = .municipio
        }
        return Scope(kind: kind, code: s.co, name: s.n, customPath: nil, remoteId: s.c, level: s.l)
    }

    /// Árbol para el selector: secciones por nivel (solo niveles pequeños) + hijos bajo demanda.
    func scopeSections(chamber: Chamber) async throws -> [(title: String, scopes: [Scope])] {
        let store = DifuStore.shared
        let cfg = try await store.getConfig(maxAge: 300)
        let n = try await store.nomenclator(version: LJ.int(cfg["versionNomenclator"]) ?? 0)
        guard let el = n.elections[Self.elec(chamber)] else { throw DifuError.noElection }
        var levels = el.levelOrder.isEmpty ? Array(Set(el.scopes.map(\.l))).sorted() : el.levelOrder
        levels = levels.filter { lv in el.scopes.filter { $0.l == lv }.count <= 150 }
        return levels.map { lv in
            let list = el.scopes.filter { $0.l == lv }.map { Self.makeScope($0, levels: n.levels) }
            let sorted = lv == 1 ? list : list.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
            return (n.levels[lv]?.capitalized ?? "Nivel \(lv)", sorted)
        }
    }

    func children(of scope: Scope, chamber: Chamber) async throws -> [Scope] {
        let store = DifuStore.shared
        let cfg = try await store.getConfig(maxAge: 300)
        let n = try await store.nomenclator(version: LJ.int(cfg["versionNomenclator"]) ?? 0)
        guard let el = n.elections[Self.elec(chamber)], let s = Self.resolve(scope, in: el) else { return [] }
        let byIndex = Dictionary(el.scopes.map { ($0.i, $0) }, uniquingKeysWith: { a, _ in a })
        // El nivel hijo más detallado (normalmente municipios)
        guard let lv = s.children.keys.max(), let idx = s.children[lv] else { return [] }
        return idx.compactMap { byIndex[$0] }
            .map { Self.makeScope($0, levels: n.levels) }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    func municipalities(chamber: Chamber, province: Scope) async throws -> [Scope] {
        try await children(of: province, chamber: chamber)
    }

    // MARK: Datos

    func fetch(chamber: Chamber, scope: Scope) async throws -> ElectionSnapshot {
        let store = DifuStore.shared
        let cfg = try await store.getConfig()
        let phaseNum = LJ.int(cfg["numeroDeFase"]) ?? 0
        let advance = LJ.int(cfg["numeroDeAvance"]) ?? 0
        let src = LJ.string(cfg["source"]) ?? "pro"
        let cfgVersion = LJ.int(cfg["version"]) ?? 0
        let isOpen = LJ.bool(cfg["isOpen"]) ?? false

        let nomen = try await store.nomenclator(version: LJ.int(cfg["versionNomenclator"]) ?? 0)
        let elec = Self.elec(chamber)
        guard let el = nomen.elections[elec] else { throw DifuError.noElection }
        guard let ds = Self.resolve(scope, in: el) else { throw DifuError.format("ámbito \(scope.name) no encontrado") }
        let scopeName = ds.n

        // Día (mesas y avances) y noche (escrutinio y candidaturas). La noche ya lista
        // las candidaturas antes de votar, con sus resultados de 2023.
        func load(_ moment: Int) async -> [String: Any]? {
            var orders = [el.ord, 0, 1]
            if let known = await store.order(for: elec) { orders.insert(known, at: 0) }
            var seen = Set<Int>()
            for o in orders where seen.insert(o).inserted {
                if let j = try? await store.get("scope/data/getScopeData/\(ds.c)/\(o)/\(elec)/\(moment)/0") as? [String: Any] {
                    await store.setOrder(o, for: elec)
                    return (j["scope"] as? [String: Any]) ?? j
                }
            }
            return nil
        }
        var day = await load(0)
        var night = await load(1)
        if day == nil && night == nil, ds.l == 1,
           let home = try? await store.get("scope/data/getHome/\(elec)") as? [String: Any] {
            day = home
            night = home
        }

        let partyMap = await store.parties(version: LJ.int(cfg["versionPartidosColor"]) ?? 0)

        guard let sc = day ?? night else {
            var s = Self.empty(chamber: chamber, scopeName: scopeName, seq: "cfg\(cfgVersion)")
            s.phase = Self.phaseText(phaseNum, advance: advance, isOpen: isOpen)
            return s
        }
        let dayScope = day ?? [:]
        let nightScope = night ?? [:]
        var snap = Self.empty(chamber: chamber, scopeName: scopeName, seq: "")
        snap.phase = Self.phaseText(phaseNum, advance: advance, isOpen: isOpen)
        let censoNoche = Self.pv(sc["censoNoche"], src)
        let censoINE = Self.pv(sc["censoINE"], src)
        snap.census = (censoNoche ?? censoINE).map { Int($0) }
        snap.totalTables = Self.pv(sc["numMesas"], src).map { Int($0) }
        let convocatoria = LJ.string(sc["convocatoria"]) ?? "11-26"
        var envio = Self.pv(sc["envio"], src).map { Int($0) } ?? 0

        // --- Día: apertura de mesas y avances de participación
        if let av = (dayScope["avances"] as? [String: Any])?["avances"] as? [[String: Any]] {
            for a in av {
                guard let p = Self.pv(a["participacion"], src), p > 0 else { continue }
                let prev = (a["avancesAnt"] as? [[String: Any]])?.first.flatMap { Self.pv($0["participacion"], src) }
                snap.turnoutProgress.append(TurnoutPoint(label: LJ.string(a["hora"]) ?? "Avance", pct: p, previousPct: prev))
            }
            if let last = snap.turnoutProgress.last {
                snap.turnoutPct = last.pct
                snap.previousTurnoutPct = last.previousPct
            }
            if !snap.turnoutProgress.isEmpty, let d = Self.pvString((dayScope["avances"] as? [String: Any])?["fecha"], src), let date = LJ.date(d) { snap.updatedAt = date }
        }
        if let ap = dayScope["apertura"] as? [String: Any], let pct = Self.pv(ap["porcMesasAbiertas"], src), pct > 0 {
            snap.seatsNote = "Mesas constituidas: \(Fmt.pct(pct))"
            if snap.turnoutProgress.isEmpty, let d = Self.pvString(ap["fecha"], src), let date = LJ.date(d) { snap.updatedAt = date }
        }

        // --- Noche: escrutinio
        if let esc = nightScope["escrutinio"] as? [String: Any] {
            if let e = Self.pv(esc["envio"], src) { envio = Int(e) }
            let countedTables = Self.pv(esc["mesasEscrutadas"], src).map { Int($0) }
            let totalTables = snap.totalTables
            var countedPct = Self.pv(esc["porcMesasEscrutadas"], src) ?? 0
            if countedPct == 0, let c = countedTables, let t = totalTables, t > 0 { countedPct = Double(c) / Double(t) * 100 }
            snap.countedTables = countedTables
            snap.countedPct = countedPct
            snap.voters = Self.pv(esc["votosTotales"], src).map { Int($0) }
            if let tp = Self.pv(esc["participacion"], src), tp > 0 { snap.turnoutPct = tp }
            snap.validVotes = Self.pv(esc["votosValidos"], src).map { Int($0) }
            snap.blankVotes = Self.pv(esc["votosBlancos"], src).map { Int($0) }
            snap.nullVotes = Self.pv(esc["votosNulos"], src).map { Int($0) }
            snap.candidacyVotes = Self.pv(esc["votosPartidos"], src).map { Int($0) }
            snap.abstention = Self.pv(esc["abstencion"], src).map { Int($0) }
            snap.abstentionPct = Self.pv(esc["porcAbstencion"], src)
            snap.blankPct = Self.pv(esc["porcVotosBlancos"], src)
            snap.nullPct = Self.pv(esc["porcVotosNulos"], src)
            snap.prev = Self.previousTotals(esc["escrutinioAnt"] ?? nightScope["escrutinioAnt"], src)
            snap.seatsInScope = (Self.pv(esc["cargosEleccion"], src) ?? Self.pv(esc["cargos"], src)).map { Int($0) }
            if (Self.pv(esc["envio"], src) ?? 0) > 0, let d = Self.pvString(esc["fecha"], src), let date = LJ.date(d) { snap.updatedAt = date }

            for p in esc["partidos"] as? [[String: Any]] ?? [] {
                guard let code = LJ.string(p["codigo"]) else { continue }
                let cmp = (p["partidosEnfrentamiento"] as? [[String: Any]])?.first
                let prevConv = cmp.flatMap { LJ.string($0["convocatoria"]) } ?? "07-23"
                let prevCode = cmp.flatMap { LJ.string($0["codigo"]) }
                let prevInfo = prevCode.flatMap { partyMap["\(elec)|\(prevConv)|\(Int($0) ?? -1)"] }
                let prevPct = cmp.flatMap { Self.pv($0["porcentaje"], src) }
                let prevSeats = cmp.flatMap { Self.pv($0["cargos"], src) }.map { Int($0) }

                if code == "00" {
                    // Concurrió en 2023 pero no ahora
                    if let prevCode, (prevSeats ?? 0) > 0 || (prevPct ?? 0) > 0 {
                        var r = PartyResult(name: prevInfo?.nombre ?? prevCode, acronym: prevInfo?.siglas ?? prevCode,
                                            colorHex: prevInfo?.color, votes: 0, pct: 0, seats: 0)
                        r.previousPct = prevPct
                        r.previousSeats = prevSeats
                        r.group = prevInfo?.agrupacion
                        snap.previousOnly.append(r)
                    }
                    continue
                }
                let info = partyMap["\(elec)|\(convocatoria)|\(Int(code) ?? -1)"]
                var r = PartyResult(name: info?.nombre ?? prevInfo?.nombre ?? code,
                                    acronym: info?.siglas ?? prevInfo?.siglas ?? code,
                                    colorHex: info?.color ?? prevInfo?.color,
                                    votes: Int(Self.pv(p["votos"], src) ?? 0),
                                    pct: Self.pv(p["porcentaje"], src) ?? 0,
                                    seats: Int(Self.pv(p["cargos"], src) ?? 0))
                r.previousPct = prevPct
                r.previousSeats = prevSeats
                r.group = info?.agrupacion
                snap.parties.append(r)
            }
            // Candidatos (Senado)
            var cands = esc["candidaturas"] as? [[String: Any]] ?? []
            if cands.isEmpty {
                for p in esc["partidos"] as? [[String: Any]] ?? [] {
                    cands += p["candidatos"] as? [[String: Any]] ?? []
                }
            }
            for (i, c) in cands.enumerated() {
                let name = [c["nombre"], c["apellido1"], c["apellido2"]]
                    .compactMap { LJ.string($0) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                    .localizedCapitalized
                guard !name.isEmpty else { continue }
                let pc = LJ.string((c["partido"] as? [String: Any])?["codigo"]) ?? ""
                let info = partyMap["\(elec)|\(convocatoria)|\(Int(pc) ?? -1)"]
                snap.candidates.append(CandidateResult(
                    id: LJ.string(c["codigo"]) ?? "\(i)",
                    name: name,
                    party: info?.siglas ?? pc,
                    colorHex: info?.color,
                    votes: Int(Self.pv(c["votos"], src) ?? 0),
                    pct: Self.pv(c["porcentaje"], src) ?? 0,
                    elected: LJ.bool(c["cargo"]) ?? false,
                    order: LJ.int(c["orden"]) ?? i))
            }

            if snap.seatsInScope == nil {
                let parties = snap.parties
                let sum = parties.reduce(0) { $0 + $1.seats }
                if sum > 0 { snap.seatsInScope = sum }
            }
            if let ultimo = esc["partidoUltimoEscano"] as? [String: Any], let code = LJ.string(ultimo["codigo"]) {
                let name = partyMap["\(elec)|\(convocatoria)|\(Int(code) ?? -1)"]?.siglas ?? code
                var note = "Último escaño: \(name)"
                if let cerca = esc["partidoCercano"] as? [String: Any], let c2 = LJ.string(cerca["codigo"]) {
                    let n2 = partyMap["\(elec)|\(convocatoria)|\(Int(c2) ?? -1)"]?.siglas ?? c2
                    if let falt = LJ.int(cerca["votosFaltantes"]) {
                        note += " · \(n2) a \(Fmt.int(falt)) votos"
                    }
                }
                snap.seatsNote = note
            }
        }

        snap.seatsOfficial = src == "def"
        let tp = snap.turnoutProgress.map { String(Int($0.pct * 100)) }.joined(separator: ",")
        snap.seq = "\(cfgVersion)-\(envio)-\(Int(snap.countedPct * 100))-\(tp)"
        return snap
    }

    /// Totales de 2023 (escrutinioAnt: lista por convocatoria anterior).
    static func previousTotals(_ any: Any?, _ src: String) -> VoteTotals? {
        var list = any as? [[String: Any]] ?? []
        if list.isEmpty, let one = any as? [String: Any] { list = [one] }
        guard let e = list.first(where: { LJ.string($0["convocatoria"]) == "07-23" }) ?? list.first else { return nil }
        func n(_ k: String) -> Double? { pv(e[k], src) }
        let t = VoteTotals(turnoutPct: n("participacion"),
                           abstention: n("abstencion").map { Int($0) },
                           abstentionPct: n("porcAbstencion"),
                           blank: n("votosBlancos").map { Int($0) },
                           blankPct: n("porcVotosBlancos"),
                           null: n("votosNulos").map { Int($0) },
                           nullPct: n("porcVotosNulos"),
                           voters: n("votosTotales").map { Int($0) })
        let has = [t.turnoutPct, t.abstentionPct, t.blankPct, t.nullPct].contains { ($0 ?? 0) > 0 }
        return has ? t : nil
    }

    static func phaseText(_ phase: Int, advance: Int, isOpen: Bool) -> String {
        if !isOpen && phase == 0 { return "La web oficial abre el 29N" }
        switch phase {
        case 0: return "Constitución de mesas"
        case 1: return advance > 0 ? "Avance \(advance) de participación" : "Participación"
        default: return "Escrutinio"
        }
    }

    static func empty(chamber: Chamber, scopeName: String, seq: String) -> ElectionSnapshot {
        ElectionSnapshot(chamber: chamber, scopeName: scopeName, seq: seq, phase: "", countedPct: 0,
                         countedTables: nil, totalTables: nil, census: nil, voters: nil, turnoutPct: nil,
                         previousTurnoutPct: nil, validVotes: nil, candidacyVotes: nil, blankVotes: nil,
                         nullVotes: nil, seatsInScope: nil, seatsOfficial: false, seatsNote: nil,
                         turnoutProgress: [], parties: [], updatedAt: Date(), fetchedAt: Date(),
                         source: attribution, isSimulation: false)
    }
}


// MARK: - Batalla por el último escaño (Congreso, 52 circunscripciones)

struct BattleItem: Identifiable, Hashable {
    var id: String { scopeId }
    let scopeId: String
    let name: String
    let seats: Int?
    let counted: Double
    let lastParty: String
    let lastColor: String?
    let chaser: String?
    let chaserColor: String?
    let votesMissing: Int?
}

struct PressVideo: Identifiable, Hashable {
    let id: String
    let title: String
    let url: URL
    let status: String
    let start: String
}

struct PressInfo {
    let live: URL?
    let videos: [PressVideo]
}

struct ProvinceParty: Hashable {
    let acronym: String
    let color: String?
    let votes: Int
    let pct: Double
    let seats: Int
    let previousPct: Double?
    let previousSeats: Int?
    /// Agrupación (PSC, PSdeG… van con PSOE).
    var group: String? = nil
}

/// Estado de una circunscripción del Congreso (mapa, lo que falta por escrutar y último escaño).
struct ProvinceStatus: Identifiable, Hashable {
    var id: String { scopeId }
    var chamber: Chamber = .congreso
    let scopeId: String
    let code: String
    let name: String
    let seats: Int?
    let counted: Double
    let countedTables: Int?
    let totalTables: Int?
    let census: Int?
    let parties: [ProvinceParty]
    let lastParty: String?
    let lastColor: String?
    let chaser: String?
    let chaserColor: String?
    let votesMissing: Int?
    /// Senado: candidatos elegidos ("Nombre · SIGLAS").
    var elected: [String] = []

    var hasVotes: Bool { parties.contains { $0.votes > 0 } }
    var winner: ProvinceParty? {
        guard hasVotes else { return nil }
        if chamber == .senado {
            return parties.max { ($0.seats, $0.votes) < ($1.seats, $1.votes) }
        }
        return parties.max { ($0.votes, $0.seats) < ($1.votes, $1.seats) }
    }
    var winner2023: ProvinceParty? {
        let list = parties.filter { ($0.previousPct ?? 0) > 0 || ($0.previousSeats ?? 0) > 0 }
        if chamber == .senado {
            return list.max { ($0.previousSeats ?? 0, $0.previousPct ?? 0) < ($1.previousSeats ?? 0, $1.previousPct ?? 0) }
        }
        return list.max { ($0.previousPct ?? 0) < ($1.previousPct ?? 0) }
    }
    var pendingTables: Int? {
        guard let t = totalTables else { return nil }
        if let c = countedTables { return max(0, t - c) }
        return Int((Double(t) * (100 - counted) / 100).rounded())
    }
    var scope: Scope { Scope(kind: .provincia, code: code, name: name, customPath: nil, remoteId: scopeId, level: 30) }

    /// Une varias circunscripciones (islas del Senado) en su provincia.
    static func merge(_ list: [ProvinceStatus], code: String, name: String) -> ProvinceStatus {
        struct Acc { var color: String?; var votes = 0; var seats = 0; var prevSeats: Int?; var prevW = 0.0; var prevPct = 0.0 }
        var acc: [String: Acc] = [:]
        let totalVotes = Double(max(list.flatMap(\.parties).reduce(0) { $0 + $1.votes }, 1))
        let totalCensus = Double(max(list.compactMap(\.census).reduce(0, +), 1))
        for p in list {
            let w = Double(p.census ?? 0) / totalCensus
            for x in p.parties {
                var a = acc[x.acronym] ?? Acc(color: x.color)
                a.votes += x.votes
                a.seats += x.seats
                if let ps = x.previousSeats { a.prevSeats = (a.prevSeats ?? 0) + ps }
                if let pp = x.previousPct { a.prevPct += pp * w; a.prevW += w }
                acc[x.acronym] = a
            }
        }
        let parties: [ProvinceParty] = acc.map { e in
            ProvinceParty(acronym: e.key, color: e.value.color, votes: e.value.votes,
                          pct: Double(e.value.votes) / totalVotes * 100, seats: e.value.seats,
                          previousPct: e.value.prevW > 0 ? e.value.prevPct / e.value.prevW : nil,
                          previousSeats: e.value.prevSeats)
        }.sorted { ($0.seats, $0.votes) > ($1.seats, $1.votes) }
        let tables = list.compactMap(\.totalTables).reduce(0, +)
        let counted = tables > 0
            ? list.reduce(0.0) { $0 + $1.counted * Double($1.totalTables ?? 0) } / Double(tables)
            : list.map(\.counted).reduce(0, +) / Double(max(list.count, 1))
        let seats = list.compactMap(\.seats).reduce(0, +)
        var m = ProvinceStatus(scopeId: list.first?.scopeId ?? code, code: code, name: name,
                               seats: seats > 0 ? seats : nil, counted: counted,
                               countedTables: nil, totalTables: tables > 0 ? tables : nil,
                               census: list.compactMap(\.census).reduce(0, +), parties: parties,
                               lastParty: nil, lastColor: nil, chaser: nil, chaserColor: nil, votesMissing: nil)
        m.chamber = .senado
        m.elected = list.flatMap(\.elected)
        return m
    }
}

extension MinisterioProvider {
    /// Las 52 circunscripciones del Congreso (getScopeData de noche, en tandas de 8).
    func provinces(chamber: Chamber = .congreso) async throws -> [ProvinceStatus] {
        let store = DifuStore.shared
        let cfg = try await store.getConfig(maxAge: 30)
        let src = LJ.string(cfg["source"]) ?? "pro"
        let nomen = try await store.nomenclator(version: LJ.int(cfg["versionNomenclator"]) ?? 0)
        let elec = Self.elec(chamber)
        guard let el = nomen.elections[elec] else { throw DifuError.noElection }
        let partyMap = await store.parties(version: LJ.int(cfg["versionPartidosColor"]) ?? 0)
        let order = await store.order(for: elec) ?? el.ord
        let provs = el.scopes.filter { $0.l == 30 }
        let islands: [(scope: DifuScope, province: String)] = chamber == .senado
            ? el.scopes.compactMap { s in
                guard s.l > 30, !s.children.isEmpty, let prov = Self.islandProvince(s.n) else { return nil }
                return (s, prov)
            }
            : []
        var out = try await Self.statuses(provs, elec: elec, order: order, src: src, partyMap: partyMap)
        out = out.map { var x = $0; x.chamber = chamber; return x }
        if chamber == .senado && !islands.isEmpty {
            // Baleares y Canarias eligen senadores por isla: se agrupan en su provincia
            for code in ["07", "35", "38"] {
                let own = out.first { $0.code == code }
                let ownSeats = own.map { $0.parties.reduce(0) { $0 + $1.seats + ($1.previousSeats ?? 0) } } ?? 0
                guard own == nil || ownSeats == 0 else { continue }
                let isl = islands.filter { $0.province == code }.map(\.scope)
                guard !isl.isEmpty,
                      let st = try? await Self.statuses(isl, elec: elec, order: order, src: src, partyMap: partyMap),
                      !st.isEmpty else { continue }
                let name = own?.name ?? (code == "07" ? "Illes Balears" : code == "35" ? "Las Palmas" : "Santa Cruz de Tenerife")
                out.removeAll { $0.code == code }
                out.append(ProvinceStatus.merge(st, code: code, name: name))
            }
        }
        if out.isEmpty { throw DifuError.http(403) }
        return out.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    static func islandProvince(_ name: String) -> String? {
        let n = LJ.norm(name)
        for k in ["mallorca", "menorca", "eivissa", "ibiza", "formentera"] where n.hasPrefix(k) { return "07" }
        for k in ["grancanaria", "fuerteventura", "lanzarote"] where n.hasPrefix(k) { return "35" }
        for k in ["tenerife", "lapalma", "lagomera", "gomera", "elhierro", "hierro"] where n.hasPrefix(k) { return "38" }
        return nil
    }

    static func statuses(_ provs: [DifuScope], elec: Int, order: Int, src: String,
                         partyMap: [String: DifuParty]) async throws -> [ProvinceStatus] {

        var out: [ProvinceStatus] = []
        var start = 0
        while start < provs.count {
            let chunk = Array(provs[start..<min(start + 8, provs.count)])
            start += 8
            await withTaskGroup(of: ProvinceStatus?.self) { group in
                for p in chunk {
                    group.addTask { await Self.provinceStatus(p, elec: elec, order: order, src: src, partyMap: partyMap) }
                }
                for await item in group { if let item { out.append(item) } }
            }
        }
        return out
    }

    static func provinceStatus(_ p: DifuScope, elec: Int = 2, order: Int, src: String, partyMap: [String: DifuParty]) async -> ProvinceStatus? {
        guard let j = try? await DifuStore.shared.get("scope/data/getScopeData/\(p.c)/\(order)/\(elec)/1/0") as? [String: Any] else { return nil }
        let sc = (j["scope"] as? [String: Any]) ?? j
        let esc = sc["escrutinio"] as? [String: Any] ?? [:]
        let conv = LJ.string(sc["convocatoria"]) ?? "11-26"
        func info(_ code: String?, _ c: String? = nil) -> DifuParty? {
            let cv = c ?? conv
            return code.flatMap { partyMap["\(elec)|\(cv)|\(Int($0) ?? -1)"] }
        }
        var parties: [ProvinceParty] = []
        for x in esc["partidos"] as? [[String: Any]] ?? [] {
            guard let code = LJ.string(x["codigo"]), code != "00" else { continue }
            let cmp = (x["partidosEnfrentamiento"] as? [[String: Any]])?.first
            let prevInfo = info(cmp.flatMap { LJ.string($0["codigo"]) }, cmp.flatMap { LJ.string($0["convocatoria"]) } ?? "07-23")
            let i = info(code) ?? prevInfo
            parties.append(ProvinceParty(acronym: i?.siglas ?? code, color: i?.color,
                                         votes: Int(pv(x["votos"], src) ?? 0),
                                         pct: pv(x["porcentaje"], src) ?? 0,
                                         seats: Int(pv(x["cargos"], src) ?? 0),
                                         previousPct: cmp.flatMap { pv($0["porcentaje"], src) },
                                         previousSeats: cmp.flatMap { pv($0["cargos"], src) }.map { Int($0) },
                                         group: i?.agrupacion))
        }
        parties.sort { ($0.votes, $0.seats, $0.previousPct ?? 0) > ($1.votes, $1.seats, $1.previousPct ?? 0) }
        let total = pv(sc["numMesas"], src).map { Int($0) }
        let countedTables = pv(esc["mesasEscrutadas"], src).map { Int($0) }
        var counted = pv(esc["porcMesasEscrutadas"], src) ?? 0
        if counted == 0, let c = countedTables, let t = total, t > 0 { counted = Double(c) / Double(t) * 100 }
        let ultimo = esc["partidoUltimoEscano"] as? [String: Any]
        let lastCode = ultimo.flatMap { LJ.string($0["codigo"]) }
        let cerca = esc["partidoCercano"] as? [String: Any]
        let code2 = cerca.flatMap { LJ.string($0["codigo"]) }
        let seats = (pv(esc["cargosEleccion"], src) ?? pv(esc["cargos"], src)).map { Int($0) }
        let seats2023 = parties.compactMap(\.previousSeats).reduce(0, +)
        var cands = esc["candidaturas"] as? [[String: Any]] ?? []
        if cands.isEmpty {
            for x in esc["partidos"] as? [[String: Any]] ?? [] { cands += x["candidatos"] as? [[String: Any]] ?? [] }
        }
        let elected: [String] = cands.compactMap { c in
            guard LJ.bool(c["cargo"]) == true else { return nil }
            let name = [c["nombre"], c["apellido1"], c["apellido2"]].compactMap { LJ.string($0) }
                .filter { !$0.isEmpty }.joined(separator: " ").localizedCapitalized
            guard !name.isEmpty else { return nil }
            let pc = LJ.string((c["partido"] as? [String: Any])?["codigo"])
            return name + (info(pc).map { " · \($0.siglas)" } ?? "")
        }
        var status = ProvinceStatus(scopeId: p.c, code: p.co, name: p.n,
                              seats: (seats ?? 0) > 0 ? seats : (seats2023 > 0 ? seats2023 : nil),
                              counted: counted, countedTables: countedTables, totalTables: total,
                              census: (pv(sc["censoNoche"], src) ?? pv(sc["censoINE"], src)).map { Int($0) },
                              parties: parties,
                              lastParty: lastCode.map { info($0)?.siglas ?? $0 }, lastColor: info(lastCode)?.color,
                              chaser: code2.map { info($0)?.siglas ?? $0 }, chaserColor: info(code2)?.color,
                              votesMissing: cerca.flatMap { LJ.int($0["votosFaltantes"]) })
        status.elected = elected
        return status
    }

    func battle(from provinces: [ProvinceStatus]) -> [BattleItem] {
        provinces.compactMap { p -> BattleItem? in
            guard let last = p.lastParty else { return nil }
            return BattleItem(scopeId: p.scopeId, name: p.name, seats: p.seats, counted: p.counted,
                              lastParty: last, lastColor: p.lastColor,
                              chaser: p.chaser, chaserColor: p.chaserColor, votesMissing: p.votesMissing)
        }
        .sorted { ($0.votesMissing ?? Int.max, $0.name) < ($1.votesMissing ?? Int.max, $1.name) }
    }

    func press() async throws -> PressInfo {
        let cfg = try await DifuStore.shared.getConfig(maxAge: 60)
        let press = cfg["press"] as? [String: Any] ?? [:]
        let origin = LJ.string(press["origin"]) ?? DifuStore.hosts[0]
        let live = LJ.string(press["liveUrl"]).flatMap { URL(string: $0) }
        var videos: [PressVideo] = []
        for v in press["videos"] as? [[String: Any]] ?? [] {
            guard let path = LJ.string(v["path"]),
                  let url = URL(string: path.hasPrefix("http") ? path : origin + path) else { continue }
            let title = (v["title"] as? [String: Any])?["es"] as? String ?? LJ.string(v["id"]) ?? "Comparecencia"
            videos.append(PressVideo(id: LJ.string(v["id"]) ?? path, title: title, url: url,
                                     status: LJ.string(v["status"]) ?? "", start: LJ.string(v["startDate"]) ?? ""))
        }
        return PressInfo(live: live, videos: videos.sorted { $0.start > $1.start })
    }
}
