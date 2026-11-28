import SwiftUI

/// Personalización de la Dynamic Island y la pantalla de bloqueo.
struct IslandOptionsView: View {
    @EnvironmentObject var store: ElectionStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var live: LiveActivityManager

    private var state: ElectionActivityAttributes.ContentState? {
        store.snapshot?.activityState(favorites: settings.favorites,
                                      focus: settings.islandParty.isEmpty ? nil : settings.islandParty,
                                      metric: settings.islandMetric, trailing: settings.islandTrailing)
    }

    var body: some View {
        Form {
            if let st = state {
                Section {
                    IslandPreview(st: st, title: store.snapshot?.activityTitle ?? "",
                                  majority: store.snapshot?.majority ?? 176)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                } footer: {
                    Text(st.hasSeats ? "Así se verá con los datos de ahora."
                                     : "Hasta que haya escaños asignados la isla muestra porcentajes de voto.")
                }
            }

            Section {
                Picker("Formación", selection: $settings.islandParty) {
                    Text("La que va primera").tag("")
                    ForEach(store.snapshot?.sortedParties ?? []) { p in
                        Text(settings.isFavorite(p) ? "★ \(p.acronym)" : p.acronym).tag(p.key)
                    }
                    // Mantener visible una elección que ya no esté en la lista
                    if !settings.islandParty.isEmpty,
                       !(store.snapshot?.sortedParties.contains(where: { $0.key == settings.islandParty }) ?? false) {
                        Text(settings.islandParty).tag(settings.islandParty)
                    }
                }
            } header: {
                Text("Formación destacada")
            } footer: {
                Text("Es la que aparece a la izquierda de la isla y en grande al mantenerla pulsada.")
            }

            Section {
                Picker("Mostrar", selection: $settings.islandMetric) {
                    ForEach(IslandMetric.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Qué mostrar")
            } footer: {
                Text("«Automático» muestra escaños en cuanto se asignan y porcentaje antes. Con «Escaños y porcentaje», el porcentaje de la formación va a la derecha de la isla.")
            }

            Section {
                Picker("A la derecha", selection: $settings.islandTrailing) {
                    ForEach(IslandTrailing.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .disabled(settings.islandMetric == IslandMetric.both.rawValue)
            } header: {
                Text("Lado derecho de la isla")
            }

            Section {
                if live.isActive {
                    Label("Los cambios se aplican al momento a la Actividad en directo.", systemImage: "checkmark.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if let s = store.snapshot {
                    Button {
                        UserDefaults.standard.set(true, forKey: "laWanted")
                        Task { await live.start(with: s) }
                    } label: {
                        Label("Iniciar Actividad en directo", systemImage: "livephoto")
                    }
                }
            }
        }
        .navigationTitle("Dynamic Island")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: settings.islandParty) { _, _ in apply() }
        .onChange(of: settings.islandMetric) { _, _ in apply() }
        .onChange(of: settings.islandTrailing) { _, _ in apply() }
    }

    private func apply() {
        guard let s = store.snapshot else { return }
        Task { await live.sync(with: s, settings: settings) }
    }
}

/// Imitación de la isla compacta y expandida para la vista previa.
struct IslandPreview: View {
    let st: ElectionActivityAttributes.ContentState
    let title: String
    let majority: Int

    var body: some View {
        VStack(spacing: 14) {
            // Compacta
            HStack(spacing: 0) {
                IslandCompactLeading(st: st)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer().frame(width: 96)
                IslandCompactTrailing(st: st)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .frame(width: 250, height: 37)
            .background(Color.black, in: Capsule())

            // Expandida
            VStack(spacing: 8) {
                Text(title).font(.caption).lineLimit(1)
                HStack(alignment: .top) {
                    IslandFocusView(st: st)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("Escrutado").font(.caption2).foregroundStyle(.secondary)
                        Text(pctShort(st.counted)).font(.title3.bold()).monospacedDigit()
                        if let t = st.turnout {
                            Text("Part. \(pctShort(t))").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                PartiesRow(parties: Array(st.parties.prefix(5)), metric: st.metric, focus: st.focusParty?.a)
            }
            .padding(16)
            .frame(maxWidth: 360)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 40, style: .continuous))
        }
        .foregroundStyle(Color.white)
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}
