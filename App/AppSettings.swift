import Foundation
import SwiftUI

enum ProviderKind: String, CaseIterable, Identifiable {
    case ministerio, generales29n, oficial, simulacion

    var id: String { rawValue }
    var title: String {
        switch self {
        case .ministerio: return "Ministerio del Interior (web oficial)"
        case .generales29n: return "API Generales29N"
        case .oficial: return "URL propia (experimental)"
        case .simulacion: return "Simulación (pruebas)"
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    @Published var provider: ProviderKind { didSet { d.set(provider.rawValue, forKey: "provider") } }
    @Published var apiKey: String { didSet { d.set(apiKey, forKey: "apiKey") } }
    @Published var useSimulacro: Bool { didSet { d.set(useSimulacro, forKey: "useSimulacro") } }
    @Published var officialTemplate: String { didSet { d.set(officialTemplate, forKey: "officialTemplate") } }
    @Published var chamber: Chamber { didSet { d.set(chamber.rawValue, forKey: "chamber") } }
    @Published var scope: Scope {
        didSet { if let data = try? JSONEncoder().encode(scope) { d.set(data, forKey: "scope") } }
    }
    /// Cada cuántos segundos se actualiza con la app abierta.
    @Published var foregroundSeconds: Int { didSet { d.set(foregroundSeconds, forKey: "foregroundSeconds") } }
    /// Cada cuántos minutos, como mucho, llega una notificación resumen (y se pide refresco en segundo plano).
    @Published var notifyMinutes: Int { didSet { d.set(notifyMinutes, forKey: "notifyMinutes") } }
    /// Aviso extra cada vez que el escrutinio cruza un múltiplo de este porcentaje (0 = desactivado).
    @Published var milestoneStep: Int { didSet { d.set(milestoneStep, forKey: "milestoneStep") } }
    @Published var notificationsEnabled: Bool { didSet { d.set(notificationsEnabled, forKey: "notificationsEnabled") } }
    @Published var notifySeatChanges: Bool { didSet { d.set(notifySeatChanges, forKey: "notifySeatChanges") } }
    @Published var autoLiveActivity: Bool { didSet { d.set(autoLiveActivity, forKey: "autoLiveActivity") } }
    @Published var remotePushEnabled: Bool { didSet { d.set(remotePushEnabled, forKey: "remotePushEnabled") } }
    @Published var simulationStart: Double { didSet { d.set(simulationStart, forKey: "simulationStart") } }
    /// Siglas (en mayúsculas) de las formaciones favoritas.
    @Published var favorites: [String] { didSet { d.set(favorites, forKey: "favorites") } }
    @Published var favoriteAlerts: Bool { didSet { d.set(favoriteAlerts, forKey: "favoriteAlerts") } }
    @Published var battleAlerts: Bool { didSet { d.set(battleAlerts, forKey: "battleAlerts") } }
    /// Formaciones marcadas en el simulador de pactos.
    @Published var pactKeys: [String] { didSet { d.set(pactKeys, forKey: "pactKeys") } }
    /// Bloque elegido a mano para algunas formaciones (siglas → izquierda/derecha/otros).
    /// Dynamic Island: formación destacada ("" = la primera), qué mostrar y qué va a la derecha.
    @Published var islandParty: String { didSet { d.set(islandParty, forKey: "islandParty") } }
    @Published var islandMetric: String { didSet { d.set(islandMetric, forKey: "islandMetric") } }
    @Published var islandTrailing: String { didSet { d.set(islandTrailing, forKey: "islandTrailing") } }
    @Published var blocOverrides: [String: String] { didSet { d.set(blocOverrides, forKey: "blocOverrides") } }

    func isFavorite(_ p: PartyResult) -> Bool { favorites.contains(p.key) }

    func toggleFavorite(_ p: PartyResult) {
        if let i = favorites.firstIndex(of: p.key) { favorites.remove(at: i) } else { favorites.append(p.key) }
    }

    init() {
        provider = ProviderKind(rawValue: d.string(forKey: "provider") ?? "") ?? .ministerio
        apiKey = d.string(forKey: "apiKey") ?? ""
        useSimulacro = d.object(forKey: "useSimulacro") as? Bool ?? false
        officialTemplate = d.string(forKey: "officialTemplate") ?? ""
        chamber = Chamber(rawValue: d.string(forKey: "chamber") ?? "") ?? .congreso
        if let data = d.data(forKey: "scope"), let s = try? JSONDecoder().decode(Scope.self, from: data) {
            scope = s
        } else {
            scope = .spain
        }
        foregroundSeconds = d.object(forKey: "foregroundSeconds") as? Int ?? 30
        notifyMinutes = d.object(forKey: "notifyMinutes") as? Int ?? 5
        if d.object(forKey: "migratedToMinisterio") == nil {
            d.set(true, forKey: "migratedToMinisterio")
            provider = .ministerio
            d.set(ProviderKind.ministerio.rawValue, forKey: "provider")
        }
        milestoneStep = d.object(forKey: "milestoneStep") as? Int ?? 10
        notificationsEnabled = d.object(forKey: "notificationsEnabled") as? Bool ?? false
        notifySeatChanges = d.object(forKey: "notifySeatChanges") as? Bool ?? false
        autoLiveActivity = d.object(forKey: "autoLiveActivity") as? Bool ?? true
        remotePushEnabled = d.object(forKey: "remotePushEnabled") as? Bool ?? false
        simulationStart = d.object(forKey: "simulationStart") as? Double ?? Date().timeIntervalSince1970
        favorites = d.stringArray(forKey: "favorites") ?? []
        favoriteAlerts = d.object(forKey: "favoriteAlerts") as? Bool ?? true
        battleAlerts = d.object(forKey: "battleAlerts") as? Bool ?? false
        pactKeys = d.stringArray(forKey: "pactKeys") ?? []
        islandParty = d.string(forKey: "islandParty") ?? ""
        islandMetric = d.string(forKey: "islandMetric") ?? IslandMetric.auto.rawValue
        islandTrailing = d.string(forKey: "islandTrailing") ?? IslandTrailing.counted.rawValue
        blocOverrides = d.dictionary(forKey: "blocOverrides") as? [String: String] ?? [:]
    }

    func restartSimulation() { simulationStart = Date().timeIntervalSince1970 }
}
