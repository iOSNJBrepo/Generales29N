import Foundation

struct Scope: Hashable, Identifiable, Codable {
    enum Kind: String, Codable {
        case nacional, ccaa, provincia, cera, municipio
    }

    var kind: Kind
    var code: String
    var name: String
    /// Para municipios: ruta relativa que da el índice de la fuente.
    var customPath: String? = nil
    /// Identificador del ámbito en el backend oficial (campo "c" del nomenclátor).
    var remoteId: String? = nil
    var level: Int? = nil

    var id: String { remoteId ?? (kind.rawValue + ":" + code) }

    /// Ruta del fichero de ámbito, relativa a la base de la publicación.
    var path: String {
        switch kind {
        case .nacional: return "es.json"
        case .ccaa: return "ccaa/\(code).json"
        case .provincia: return "prov/\(code).json"
        case .cera: return "cera/\(code).json"
        case .municipio: return customPath ?? "mun/\(code).json"
        }
    }

    static let spain = Scope(kind: .nacional, code: "es", name: "España")

    /// Códigos INE de comunidades autónomas.
    static let ccaa: [Scope] = [
        ("01", "Andalucía"), ("02", "Aragón"), ("03", "Principado de Asturias"), ("04", "Illes Balears"),
        ("05", "Canarias"), ("06", "Cantabria"), ("07", "Castilla y León"), ("08", "Castilla-La Mancha"),
        ("09", "Cataluña"), ("10", "Comunitat Valenciana"), ("11", "Extremadura"), ("12", "Galicia"),
        ("13", "Comunidad de Madrid"), ("14", "Región de Murcia"), ("15", "C. Foral de Navarra"),
        ("16", "País Vasco"), ("17", "La Rioja"), ("18", "Ceuta"), ("19", "Melilla"),
    ].map { Scope(kind: .ccaa, code: $0.0, name: $0.1) }

    /// Códigos INE de provincias (circunscripciones).
    static let provinceList: [(String, String)] = [
        ("01", "Araba/Álava"), ("02", "Albacete"), ("03", "Alicante/Alacant"), ("04", "Almería"),
        ("05", "Ávila"), ("06", "Badajoz"), ("07", "Illes Balears"), ("08", "Barcelona"),
        ("09", "Burgos"), ("10", "Cáceres"), ("11", "Cádiz"), ("12", "Castellón/Castelló"),
        ("13", "Ciudad Real"), ("14", "Córdoba"), ("15", "A Coruña"), ("16", "Cuenca"),
        ("17", "Girona"), ("18", "Granada"), ("19", "Guadalajara"), ("20", "Gipuzkoa"),
        ("21", "Huelva"), ("22", "Huesca"), ("23", "Jaén"), ("24", "León"),
        ("25", "Lleida"), ("26", "La Rioja"), ("27", "Lugo"), ("28", "Madrid"),
        ("29", "Málaga"), ("30", "Murcia"), ("31", "Navarra"), ("32", "Ourense"),
        ("33", "Asturias"), ("34", "Palencia"), ("35", "Las Palmas"), ("36", "Pontevedra"),
        ("37", "Salamanca"), ("38", "Santa Cruz de Tenerife"), ("39", "Cantabria"), ("40", "Segovia"),
        ("41", "Sevilla"), ("42", "Soria"), ("43", "Tarragona"), ("44", "Teruel"),
        ("45", "Toledo"), ("46", "Valencia/València"), ("47", "Valladolid"), ("48", "Bizkaia"),
        ("49", "Zamora"), ("50", "Zaragoza"), ("51", "Ceuta"), ("52", "Melilla"),
    ]

    static let provinces: [Scope] = provinceList.map { Scope(kind: .provincia, code: $0.0, name: $0.1) }
    static let cera: [Scope] = provinceList.map { Scope(kind: .cera, code: $0.0, name: "\($0.1) · CERA") }
}
