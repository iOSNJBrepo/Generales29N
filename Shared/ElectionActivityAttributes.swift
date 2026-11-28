import ActivityKit
import Foundation
import SwiftUI

/// Partido en formato compacto (claves cortas para que el payload push quepa en 4 KB).
struct CompactParty: Codable, Hashable {
    var a: String   // siglas
    var s: Int      // escaños
    var p: Double   // % de voto
    var c: String   // color hex
    var d: Int? = nil      // escaños respecto a 2023
    var dp: Double? = nil  // puntos de voto respecto a 2023
}

struct ElectionActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var counted: Double      // % escrutado
        var turnout: Double?     // % participación
        var updated: Double      // epoch Unix (segundos)
        var seats: Int           // escaños en juego en el ámbito
        var parties: [CompactParty]
        var sim: Bool            // datos de simulación
        var f: String? = nil     // formación destacada (siglas); nil = la primera
        var m: String? = nil     // qué mostrar: auto, seats, pct, both
        var t: String? = nil     // a la derecha de la isla: counted, turnout, rival
    }

    var title: String    // "Congreso · España"
    var majority: Int
}

extension ElectionSnapshot {
    func activityState(favorites: [String] = [], focus: String? = nil, metric: String? = nil,
                       trailing: String? = nil) -> ElectionActivityAttributes.ContentState {
        var chosen = Array(sortedParties.prefix(6))
        let wanted = (focus.map { [$0.uppercased()] } ?? []) + favorites
        for f in wanted where !chosen.contains(where: { $0.key == f }) {
            if let p = sortedParties.first(where: { $0.key == f }) {
                if chosen.count >= 6 { chosen.removeLast() }
                chosen.append(p)
            }
        }
        let top = chosen.map { x in
            CompactParty(a: x.acronym, s: x.seats, p: x.pct, c: x.colorHex ?? PartyColors.hex(for: x.acronym),
                         d: x.previousSeats.map { x.seats - $0 },
                         dp: x.previousPct.map { x.pct - $0 })
        }
        let focusAcr = focus.flatMap { f in chosen.first { $0.key == f.uppercased() }?.acronym }
        return .init(counted: countedPct,
                     turnout: turnoutPct,
                     updated: updatedAt.timeIntervalSince1970,
                     seats: totalSeatsForDisplay,
                     parties: Array(top),
                     sim: isSimulation,
                     f: focusAcr,
                     m: metric,
                     t: trailing)
    }

    var activityTitle: String { "\(chamber.title) · \(scopeName)" }
}

extension Color {
    init(hex: String?, fallback: Color = .gray) {
        guard var h = hex?.trimmingCharacters(in: .whitespacesAndNewlines), !h.isEmpty else {
            self = fallback
            return
        }
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let v = UInt64(h, radix: 16) else {
            self = fallback
            return
        }
        self = Color(red: Double((v >> 16) & 0xFF) / 255.0,
                     green: Double((v >> 8) & 0xFF) / 255.0,
                     blue: Double(v & 0xFF) / 255.0)
    }
}
