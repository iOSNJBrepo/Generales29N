import BackgroundTasks
import Foundation
import SwiftUI
import UIKit
import UserNotifications

enum RefreshReason { case manual, timer, background, contextChanged, remotePush }

@MainActor
final class ElectionStore: ObservableObject {
    static let shared = ElectionStore()

    @Published private(set) var snapshot: ElectionSnapshot?
    @Published private(set) var error: String?
    @Published private(set) var isLoading = false
    @Published private(set) var lastAttempt: Date?

    let settings: AppSettings
    private var loopTask: Task<Void, Never>?
    private var backoffUntil: Date?

    init() {
        settings = AppSettings.shared
        snapshot = Self.loadCached()
    }

    func makeProvider() -> ElectionProvider {
        switch settings.provider {
        case .ministerio: return MinisterioProvider()
        case .generales29n: return Generales29NProvider(apiKey: settings.apiKey, simulacro: settings.useSimulacro)
        case .oficial: return TemplateProvider(template: settings.officialTemplate)
        case .simulacion: return SimulationProvider(start: settings.simulationStart)
        }
    }

    func refresh(reason: RefreshReason) async {
        if isLoading && reason != .contextChanged { return }
        if let until = backoffUntil, until > Date(), reason == .timer { return }
        isLoading = true
        lastAttempt = Date()
        defer { isLoading = false }

        let chamber = settings.chamber
        let scope = settings.scope
        let old = snapshot
        do {
            let new = try await makeProvider().fetch(chamber: chamber, scope: scope)
            // Si mientras tanto el usuario cambió de ámbito, descartamos
            guard chamber == settings.chamber, scope == settings.scope else { return }
            snapshot = new
            error = nil
            backoffUntil = nil
            Self.saveCached(new)

            let sameContext = old?.chamber == new.chamber && old?.scopeName == new.scopeName
            let changed = !sameContext || old?.seq != new.seq
            if changed || reason == .background {
                await LiveActivityManager.shared.sync(with: new, settings: settings)
            }
            if sameContext {
                await NotificationManager.shared.maybeNotify(old: old, new: new, settings: settings)
            }
            let s = settings
            Task { await BattleMonitor.shared.maybeScan(snapshot: new, settings: s) }
        } catch ProviderError.rateLimited(let seconds) {
            backoffUntil = Date().addingTimeInterval(Double(seconds))
            error = ProviderError.rateLimited(seconds).errorDescription
        } catch is CancellationError {
            // ignorado
        } catch let e as URLError where e.code == .cancelled {
            // ignorado
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - Ciclo de vida

    func handle(_ phase: ScenePhase) {
        switch phase {
        case .active:
            startForegroundLoop()
        case .background:
            stopLoop()
            BackgroundRefresh.schedule(minutes: settings.notifyMinutes)
        default:
            break
        }
    }

    func startForegroundLoop() {
        loopTask?.cancel()
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh(reason: .timer)
                let secs = max(10, self.settings.foregroundSeconds)
                try? await Task.sleep(nanoseconds: UInt64(secs) * 1_000_000_000)
            }
        }
    }

    func stopLoop() {
        loopTask?.cancel()
        loopTask = nil
    }

    func contextChanged() {
        snapshot = nil
        error = nil
        Task { await refresh(reason: .contextChanged) }
    }

    // MARK: - Caché en disco (para mostrar el último dato al abrir)

    private static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("snapshot.json")
    }

    private static func saveCached(_ s: ElectionSnapshot) {
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: cacheURL, options: .atomic) }
    }

    private static func loadCached() -> ElectionSnapshot? {
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        return try? JSONDecoder().decode(ElectionSnapshot.self, from: data)
    }
}

enum BackgroundRefresh {
    static let taskID = "es.elecciones.live.refresh"

    static func schedule(minutes: Int) {
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: Double(max(1, minutes)) * 60)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskID)
        try? BGTaskScheduler.shared.submit(request)
    }

    static func handle() async {
        let store = await MainActor.run { ElectionStore.shared }
        let minutes = await MainActor.run { AppSettings.shared.notifyMinutes }
        schedule(minutes: minutes)
        await store.refresh(reason: .background)
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(hex, forKey: "deviceToken")
        UserDefaults.standard.removeObject(forKey: "deviceTokenError")
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        UserDefaults.standard.set(error.localizedDescription, forKey: "deviceTokenError")
    }

    // Push silencioso desde el workflow: aprovecha para refrescar
    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        await ElectionStore.shared.refresh(reason: .remotePush)
        return .newData
    }
}
