import SwiftUI
import UIKit

struct SettingsView: View {
    var inTab: Bool = false
    @EnvironmentObject var store: ElectionStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var live: LiveActivityManager
    @Environment(\.dismiss) private var dismiss
    @State private var deviceToken = UserDefaults.standard.string(forKey: "deviceToken") ?? ""
    @State private var deviceTokenError = UserDefaults.standard.string(forKey: "deviceTokenError")

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Fuente", selection: $settings.provider) {
                        ForEach(ProviderKind.allCases) { Text($0.title).tag($0) }
                    }
                    switch settings.provider {
                    case .ministerio:
                        Text("Lee directamente el backend de resultados.29neleccionesgenerales.com, igual que la web oficial: constitución de mesas, avances de participación y escrutinio de Congreso y Senado, por ámbito. Sin claves. Solo funciona con conexión desde España.")
                            .font(.caption).foregroundStyle(.secondary)
                    case .generales29n:
                        SecureField("Clave de API (X-Api-Key)", text: $settings.apiKey)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Toggle("Usar datos de simulacro", isOn: $settings.useSimulacro)
                        Text("Resultados provisionales del Ministerio del Interior normalizados por Generales29N.com. La clave es personal y gratuita durante la beta; se pide a Color Vivo.")
                            .font(.caption).foregroundStyle(.secondary)
                    case .oficial:
                        TextField("https://…/{camara}/{ambito}", text: $settings.officialTemplate, axis: .vertical)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        Text("Para apuntar a cualquier JSON de resultados (por ejemplo, los ficheros que carga la web oficial resultados.29neleccionesgenerales.es). Marcadores: {camara}, {ambito}, {codigo}, {tipo}. El lector acepta campos en inglés o español.")
                            .font(.caption).foregroundStyle(.secondary)
                    case .simulacion:
                        Button("Reiniciar simulación desde 0 %") {
                            settings.restartSimulation()
                            store.contextChanged()
                        }
                        Text("Datos inventados que avanzan del 0 al 100 % en 25 minutos, para probar la Actividad en directo y las notificaciones antes de la noche electoral.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } header: { Text("Fuente de datos") }

                FavoritesSection()

                Section {
                    NavigationLink {
                        OfficialExplorerView()
                    } label: {
                        Label("Explorar resultados.29neleccionesgenerales.com", systemImage: "safari")
                    }
                } header: { Text("Web oficial del Ministerio") } footer: {
                    Text("Abre la web oficial dentro de la app, captura las peticiones de datos que hace y permite usarlas como fuente o copiar un informe.")
                }

                Section {
                    Stepper("Con la app abierta: cada \(settings.foregroundSeconds) s",
                            value: $settings.foregroundSeconds, in: 10...300, step: 5)
                    Picker("Resumen cada", selection: $settings.notifyMinutes) {
                        ForEach([1, 2, 3, 5, 10, 15, 30], id: \.self) { Text("\($0) min").tag($0) }
                    }
                } header: { Text("Actualización") } footer: {
                    Text("En segundo plano iOS decide cuándo dejar que la app se actualice; pide refresco con este intervalo pero puede retrasarlo. Para actualizaciones garantizadas con la app cerrada usa el modo push con el workflow «Noche electoral».")
                }

                Section {
                    Toggle("Notificaciones", isOn: Binding(
                        get: { settings.notificationsEnabled },
                        set: { on in
                            Task {
                                if on { settings.notificationsEnabled = await NotificationManager.shared.requestAuthorization() }
                                else { settings.notificationsEnabled = false }
                            }
                        }))
                    Picker("Aviso extra cada", selection: $settings.milestoneStep) {
                        Text("Desactivado").tag(0)
                        ForEach([5, 10, 20, 25, 50], id: \.self) { Text("\($0) % escrutado").tag($0) }
                    }
                    Toggle("Avisar si cambia el reparto de escaños", isOn: $settings.notifySeatChanges)
                    Toggle("Avisar si cambia un último escaño", isOn: $settings.battleAlerts)
                } header: { Text("Notificaciones") }

                Section {
                    NavigationLink("Personalizar la Dynamic Island") { IslandOptionsView() }
                    Toggle("Reanudar automáticamente", isOn: $settings.autoLiveActivity)
                    if !live.enabledBySystem {
                        Text("Activa «Actividades en directo» para esta app en Ajustes de iOS.").font(.caption).foregroundStyle(.orange)
                    }
                } header: { Text("Actividad en directo") }

                Section {
                    Toggle("Recibir push remotos", isOn: $settings.remotePushEnabled)
                        .onChange(of: settings.remotePushEnabled) { _, on in
                            if on {
                                Task {
                                    _ = await NotificationManager.shared.requestAuthorization()
                                    UIApplication.shared.registerForRemoteNotifications()
                                }
                            }
                        }
                    TokenRow(title: "Token de la Actividad en directo (LA_PUSH_TOKEN)", value: live.pushToken)
                    TokenRow(title: "Token del dispositivo (DEVICE_TOKEN)", value: deviceToken)
                    if let deviceTokenError {
                        Text(deviceTokenError).font(.caption).foregroundStyle(.red)
                    }
                    Button("Recargar tokens") {
                        deviceToken = UserDefaults.standard.string(forKey: "deviceToken") ?? ""
                        deviceTokenError = UserDefaults.standard.string(forKey: "deviceTokenError")
                    }
                } header: { Text("Modo push (opcional)") } footer: {
                    Text("Solo funciona si la app se firmó con una cuenta de Apple Developer de pago y el entitlement de notificaciones push. Copia los tokens como secretos del repositorio y lanza el workflow «Noche electoral».")
                }

                Section {
                    Text("Los datos son el escrutinio provisional que difunde el Ministerio del Interior. No tienen validez jurídica hasta el escrutinio general. Esta app no es oficial.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: { Text("Acerca de") }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if !inTab { Button("Listo") {
                        dismiss()
                        store.contextChanged()
                    } }
                }
            }
        }
    }
}

struct TokenRow: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(value.isEmpty ? "—" : value)
                    .font(.system(.caption2, design: .monospaced))
                    .lineLimit(2)
                    .textSelection(.enabled)
                Spacer()
                if !value.isEmpty {
                    Button { UIPasteboard.general.string = value } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless)
                }
            }
        }
    }
}


/// Formaciones favoritas: se destacan en la lista, encabezan las notificaciones,
/// aparecen siempre en la Actividad en directo y avisan cuando cambian sus escaños.
struct FavoritesSection: View {
    @EnvironmentObject var store: ElectionStore
    @EnvironmentObject var settings: AppSettings
    @State private var expanded = false

    private var candidates: [PartyResult] {
        guard let s = store.snapshot else { return [] }
        var seen = Set<String>()
        return s.sortedParties.filter { seen.insert($0.key).inserted }
    }

    var body: some View {
        Section {
            Toggle("Avisar cuando cambien sus escaños", isOn: $settings.favoriteAlerts)
            if !settings.favorites.isEmpty {
                Text("Favoritas: " + settings.favorites.joined(separator: ", "))
                    .font(.subheadline)
            }
            DisclosureGroup("Elegir formaciones", isExpanded: $expanded) {
                if candidates.isEmpty {
                    Text("Carga primero los datos en Resultados.").foregroundStyle(.secondary)
                }
                ForEach(candidates) { p in
                    Button {
                        settings.toggleFavorite(p)
                    } label: {
                        HStack {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color(hex: p.colorHex ?? PartyColors.hex(for: p.acronym)))
                                .frame(width: 5, height: 22)
                            VStack(alignment: .leading) {
                                Text(p.acronym).foregroundStyle(.primary)
                                if p.name != p.acronym {
                                    Text(p.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer()
                            Image(systemName: settings.isFavorite(p) ? "star.fill" : "star")
                                .foregroundStyle(settings.isFavorite(p) ? Color.yellow : Color.secondary)
                        }
                    }
                }
            }
        } header: { Text("Formaciones favoritas") } footer: {
            Text("Las favoritas salen destacadas, encabezan los resúmenes, se muestran siempre en la Actividad en directo y te avisan en cuanto ganan o pierden un escaño.")
        }
    }
}
