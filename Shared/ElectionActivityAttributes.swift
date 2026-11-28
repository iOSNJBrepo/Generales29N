import ActivityKit
import Foundation
import SwiftUI

/// Partido en formato compacto (claves cortas para que el payload push quepa en 4 KB).
struct CompactParty: Codable, Hashable {
    var a: String   // siglas
    var s: Int      // escaños
    var p: Double   // % de voto
    var c: String   // color hex
}

struct ElectionActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var counted: Double      // % escrutado
        var turnout: Double?     // % participación
        var updated: Double      // epoch Unix (segundos)
        var seats: Int           // escaños en juego en el ámbito
        var parties: [CompactParty]
        var sim: Bool            // datos de simulación
    }

    var title: String    // "Congreso · España"
    var majority: Int
}

extension ElectionSnapshot {
    func activityState(favorites: [String] = []) -> ElectionActivityAttributes.ContentState {
        var chosen = Array(sortedParties.prefix(6))
        for f in favorites where !chosen.contains(where: { $0.key == f }) {
            if let p = sortedParties.first(where: { $0.key == f }) {
                if chosen.count >= 6 { chosen.removeLast() }
                chosen.append(p)
            }
        }
        let top = chosen.map {
            CompactParty(a: $0.acronym, s: $0.seats, p: $0.pct, c: $0.colorHex ?? PartyColors.hex(for: $0.acronym))
        }
        return .init(counted: countedPct,
                     turnout: turnoutPct,
                     updated: updatedAt.timeIntervalSince1970,
                     seats: totalSeatsForDisplay,
                     parties: Array(top),
                     sim: isSimulation)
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
