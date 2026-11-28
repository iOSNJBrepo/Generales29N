import Foundation
import UserNotifications

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    // Muestra el aviso también con la app abierta
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

@MainActor
final class NotificationManager {
    static let shared = NotificationManager()
    private let lastKey = "lastNotificationAt"

    func requestAuthorization() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
    }

    /// Decide si toca notificar: como mucho cada `notifyMinutes`, salvo hitos
    /// (primeros datos, cruce de un múltiplo de `milestoneStep` %, cambio de escaños o escrutinio al 100 %).
    func maybeNotify(old: ElectionSnapshot?, new: ElectionSnapshot, settings: AppSettings) async {
        guard settings.notificationsEnabled else { return }
        if let old, old.seq == new.seq { return }

        // Nuevo avance de participación (fase de día)
        if let last = new.turnoutProgress.last, new.turnoutProgress.count > (old?.turnoutProgress.count ?? 0) {
            let content = UNMutableNotificationContent()
            content.title = "\(new.chamber.title) · \(new.scopeName)"
            content.subtitle = "Avance de participación \(last.label)"
            var body = "Participación: \(Fmt.pct(last.pct))"
            if let prev = last.previousPct, prev > 0 {
                body += " (2023: \(Fmt.pct(prev)), \(Fmt.signed(last.pct - prev, decimals: 2)) puntos)"
            }
            content.body = body
            content.sound = .default
            content.threadIdentifier = "participacion"
            try? await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: "avance-\(last.label)-\(new.scopeName)", content: content, trigger: nil))
        }
        guard new.parties.contains(where: { $0.votes > 0 || $0.seats > 0 }) else { return }

        // Formaciones favoritas: aviso cuando cambian sus escaños
        if settings.favoriteAlerts, let old, !settings.favorites.isEmpty {
            for fav in settings.favorites {
                guard let n = new.parties.first(where: { $0.key == fav }) else { continue }
                let before = old.parties.first(where: { $0.key == fav })?.seats ?? 0
                guard n.seats != before else { continue }
                let diff = n.seats - before
                let content = UNMutableNotificationContent()
                content.title = "⭐ \(n.acronym): \(n.seats) escaños (\(String(format: "%+d", diff)))"
                content.subtitle = "\(new.chamber.title) · \(new.scopeName)"
                var body = "\(Fmt.pct(n.pct)) de los votos · escrutado \(Fmt.pct(new.countedPct))"
                if let ps = n.previousSeats { body += " · 2023: \(ps)" }
                content.body = body
                content.sound = .default
                content.threadIdentifier = "favorita-\(fav)"
                content.interruptionLevel = .timeSensitive
                try? await UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: "fav-\(fav)-\(new.seq)", content: content, trigger: nil))
            }
        }

        let last = UserDefaults.standard.double(forKey: lastKey)
        let now = Date().timeIntervalSince1970
        let intervalReached = now - last >= Double(settings.notifyMinutes) * 60 - 5

        var reason: String? = nil
        let oldPct = old?.countedPct ?? 0
        let oldHadVotes = old?.parties.contains(where: { $0.votes > 0 || $0.seats > 0 }) ?? false
        if !oldHadVotes {
            reason = "Primeros resultados"
        } else if new.countedPct >= 100 && oldPct < 100 {
            reason = "Escrutinio completado"
        } else if settings.milestoneStep > 0,
                  Int(new.countedPct) / settings.milestoneStep > Int(oldPct) / settings.milestoneStep {
            reason = "\(Int(new.countedPct) / settings.milestoneStep * settings.milestoneStep) % escrutado"
        } else if settings.notifySeatChanges, let old, seatsChanged(old, new) {
            reason = "Cambio en el reparto"
        } else if intervalReached {
            reason = nil // resumen periódico
        } else {
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "\(new.isSimulation ? "[SIMULACIÓN] " : "")\(new.chamber.title) · \(new.scopeName)"
        if let reason { content.subtitle = reason }
        content.body = Self.summary(new, favorites: settings.favorites)
        content.sound = .default
        content.threadIdentifier = "resultados-\(new.chamber.rawValue)"
        content.interruptionLevel = reason == nil ? .passive : .active
        if #available(iOS 16.0, *) { content.relevanceScore = new.countedPct / 100 }

        let request = UNNotificationRequest(identifier: "resultado-\(new.seq)", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
        UserDefaults.standard.set(now, forKey: lastKey)
    }

    /// Resumen con las favoritas primero.
    static func summary(_ s: ElectionSnapshot, favorites: [String]) -> String {
        let sorted = s.sortedParties
        let favs = favorites.compactMap { f in sorted.first { $0.key == f } }
        let rest = sorted.filter { !favorites.contains($0.key) }
        let list = (favs + rest).prefix(6)
        var parts = ["Escrutado \(Fmt.pct(s.countedPct))"]
        for p in list {
            let star = favorites.contains(p.key) ? "⭐" : ""
            parts.append("\(star)\(p.acronym) \(p.seats)")
        }
        return parts.joined(separator: " · ")
    }

    private func seatsChanged(_ a: ElectionSnapshot, _ b: ElectionSnapshot) -> Bool {
        let ma = Dictionary(a.parties.map { ($0.acronym, $0.seats) }, uniquingKeysWith: { x, _ in x })
        let mb = Dictionary(b.parties.map { ($0.acronym, $0.seats) }, uniquingKeysWith: { x, _ in x })
        return ma != mb
    }
}
