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
        guard !new.parties.isEmpty else { return }

        let last = UserDefaults.standard.double(forKey: lastKey)
        let now = Date().timeIntervalSince1970
        let intervalReached = now - last >= Double(settings.notifyMinutes) * 60 - 5

        var reason: String? = nil
        let oldPct = old?.countedPct ?? 0
        if old == nil || (old?.parties.isEmpty ?? true) {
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
        content.body = new.summaryLine(maxParties: 6)
        content.sound = .default
        content.threadIdentifier = "resultados-\(new.chamber.rawValue)"
        content.interruptionLevel = reason == nil ? .passive : .active
        if #available(iOS 16.0, *) { content.relevanceScore = new.countedPct / 100 }

        let request = UNNotificationRequest(identifier: "resultado-\(new.seq)", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
        UserDefaults.standard.set(now, forKey: lastKey)
    }

    private func seatsChanged(_ a: ElectionSnapshot, _ b: ElectionSnapshot) -> Bool {
        let ma = Dictionary(a.parties.map { ($0.acronym, $0.seats) }, uniquingKeysWith: { x, _ in x })
        let mb = Dictionary(b.parties.map { ($0.acronym, $0.seats) }, uniquingKeysWith: { x, _ in x })
        return ma != mb
    }
}
