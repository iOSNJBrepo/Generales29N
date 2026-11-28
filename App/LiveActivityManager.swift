import ActivityKit
import Foundation

@MainActor
final class LiveActivityManager: ObservableObject {
    static let shared = LiveActivityManager()

    @Published private(set) var isActive = false
    @Published private(set) var pushToken: String = UserDefaults.standard.string(forKey: "laPushToken") ?? ""
    @Published var lastError: String?

    private var activityKey: String?
    private var tokenTask: Task<Void, Never>?

    var enabledBySystem: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    private var current: Activity<ElectionActivityAttributes>? {
        Activity<ElectionActivityAttributes>.activities.first { $0.activityState == .active || $0.activityState == .stale }
    }

    init() {
        isActive = current != nil
        activityKey = current?.attributes.title
        if let a = current { observeToken(a) }
    }

    private func content(for s: ElectionSnapshot) -> ActivityContent<ElectionActivityAttributes.ContentState> {
        // Si en 20 minutos no llega nada nuevo, iOS la marca como desactualizada
        let d = UserDefaults.standard
        let focus = d.string(forKey: "islandParty") ?? ""
        return ActivityContent(state: s.activityState(favorites: d.stringArray(forKey: "favorites") ?? [],
                                                      focus: focus.isEmpty ? nil : focus,
                                                      metric: d.string(forKey: "islandMetric"),
                                                      trailing: d.string(forKey: "islandTrailing")),
                        staleDate: Date().addingTimeInterval(20 * 60),
                        relevanceScore: 100)
    }

    func start(with s: ElectionSnapshot) async {
        lastError = nil
        guard enabledBySystem else {
            lastError = "Las Actividades en directo están desactivadas para esta app en Ajustes de iOS."
            return
        }
        await endAll()
        let attributes = ElectionActivityAttributes(title: s.activityTitle, majority: s.majority)
        do {
            let activity: Activity<ElectionActivityAttributes>
            do {
                // Con firma de pago y entitlement de push, iOS dará un token para actualizarla desde GitHub Actions
                activity = try Activity.request(attributes: attributes, content: content(for: s), pushType: .token)
            } catch {
                activity = try Activity.request(attributes: attributes, content: content(for: s), pushType: nil)
            }
            activityKey = s.activityTitle
            isActive = true
            observeToken(activity)
        } catch {
            lastError = "No se pudo iniciar la Actividad en directo: \(error.localizedDescription)"
            isActive = false
        }
    }

    /// Actualiza (o reinicia si cambió cámara/ámbito) la actividad con el último dato.
    func sync(with s: ElectionSnapshot, settings: AppSettings) async {
        guard let a = current else {
            isActive = false
            if settings.autoLiveActivity, !s.parties.isEmpty, UserDefaults.standard.bool(forKey: "laWanted") {
                await start(with: s)
            }
            return
        }
        if a.attributes.title != s.activityTitle {
            await start(with: s)
            return
        }
        await a.update(content(for: s))
        isActive = true
    }

    func endAll() async {
        for a in Activity<ElectionActivityAttributes>.activities {
            await a.end(nil, dismissalPolicy: .immediate)
        }
        tokenTask?.cancel()
        isActive = false
    }

    private func observeToken(_ activity: Activity<ElectionActivityAttributes>) {
        tokenTask?.cancel()
        tokenTask = Task { [weak self] in
            for await data in activity.pushTokenUpdates {
                let hex = data.map { String(format: "%02x", $0) }.joined()
                UserDefaults.standard.set(hex, forKey: "laPushToken")
                await MainActor.run { self?.pushToken = hex }
            }
        }
    }
}
