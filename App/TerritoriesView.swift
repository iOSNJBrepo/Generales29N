import SwiftUI

/// Pestaña de territorios: comunidades, circunscripciones y sus municipios.
struct TerritoriesView: View {
    @EnvironmentObject var store: ElectionStore
    @EnvironmentObject var settings: AppSettings
    @State private var sections: [ScopePickerView.OfficialSection]? = nil
    @State private var error: String?
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List {
                Section { ChamberPicker() }
                if settings.provider == .ministerio {
                    Section {
                        NavigationLink {
                            SpainMapView()
                        } label: {
                            Label("Mapa de España", systemImage: "map.fill")
                        }
                        NavigationLink {
                            SpainMapView(chamber: .senado)
                        } label: {
                            Label("Mapa del Senado", systemImage: "building.columns.fill")
                        }
                        NavigationLink {
                            ProjectionView()
                        } label: {
                            Label("Proyección de escaños", systemImage: "chart.line.uptrend.xyaxis")
                        }
                        NavigationLink {
                            SeatStakesView()
                        } label: {
                            Label("Dónde se juega el escaño", systemImage: "scope")
                        }
                        NavigationLink {
                            SeatChangesView()
                        } label: {
                            Label("Escaños que están cambiando", systemImage: "arrow.left.arrow.right")
                        }
                        NavigationLink {
                            PendingView()
                        } label: {
                            Label("Qué falta por escrutar", systemImage: "hourglass")
                        }
                        NavigationLink {
                            BattleView()
                        } label: {
                            Label("Batalla por el último escaño", systemImage: "flag.checkered.2.crossed")
                        }
                    } footer: {
                        Text("Por circunscripciones. Todo es del Congreso salvo el mapa del Senado.")
                    }
                }
                if let sections {
                    ForEach(sections) { sec in
                        let items = sec.scopes.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
                        if !items.isEmpty {
                            Section(sec.title) {
                                ForEach(items) { sc in
                                    NavigationLink(sc.name) { ScopeDetailView(scope: sc) }
                                }
                            }
                        }
                    }
                } else if let error {
                    Text(error).foregroundStyle(.secondary)
                } else {
                    HStack { ProgressView(); Text("Cargando ámbitos…").foregroundStyle(.secondary) }
                }
            }
            .searchable(text: $search, prompt: "Buscar comunidad o provincia")
            .navigationTitle("Territorios")
            .task(id: settings.chamber.rawValue + settings.provider.rawValue) { await load() }
            .refreshable { await load() }
        }
    }

    private func load() async {
        error = nil
        if settings.provider == .ministerio {
            do {
                let secs = try await MinisterioProvider().scopeSections(chamber: settings.chamber)
                sections = secs.map { ScopePickerView.OfficialSection(title: $0.title, scopes: $0.scopes) }
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        } else {
            typealias Sec = ScopePickerView.OfficialSection
            sections = [
                Sec(title: "España", scopes: [Scope.spain]),
                Sec(title: "Comunidades autónomas", scopes: Scope.ccaa),
                Sec(title: "Circunscripciones", scopes: Scope.provinces),
                Sec(title: "Voto exterior (CERA)", scopes: Scope.cera),
            ]
        }
    }
}

/// Resultados de un ámbito concreto (sin cambiar el ámbito principal) y sus hijos.
struct ScopeDetailView: View {
    let scope: Scope
    @EnvironmentObject var store: ElectionStore
    @EnvironmentObject var settings: AppSettings
    @State private var snapshot: ElectionSnapshot?
    @State private var error: String?
    @State private var children: [Scope] = []
    @State private var childSearch = ""
    @State private var pinned = false

    private var childTitle: String {
        switch scope.level ?? (scope.kind == .provincia ? 30 : scope.kind == .ccaa ? 20 : 1) {
        case 30: return "Municipios"
        case 20: return "Circunscripciones"
        case 1: return "Circunscripciones"
        default: return "Ámbitos"
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                if let e = error {
                    Label(e, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let s = snapshot {
                    ResultsView(snapshot: s, showLiveActivity: false)
                } else if error == nil {
                    ProgressView().padding(40)
                }

                Button {
                    settings.scope = scope
                    pinned = true
                } label: {
                    Label(pinned || settings.scope.id == scope.id ? "Siguiendo este ámbito en Resultados"
                                                                  : "Seguir este ámbito (Resultados y Actividad en directo)",
                          systemImage: pinned || settings.scope.id == scope.id ? "pin.fill" : "pin")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                if !children.isEmpty {
                    Card {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("\(childTitle) (\(children.count))").font(.headline).padding(.bottom, 6)
                            if children.count > 15 {
                                TextField("Buscar", text: $childSearch)
                                    .textFieldStyle(.roundedBorder)
                                    .padding(.bottom, 6)
                            }
                            let shown = children.filter { childSearch.isEmpty || $0.name.localizedCaseInsensitiveContains(childSearch) }
                            ForEach(shown) { c in
                                NavigationLink {
                                    ScopeDetailView(scope: c)
                                } label: {
                                    HStack {
                                        Text(c.name).foregroundStyle(.primary)
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                    }
                                    .padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Divider()
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .navigationTitle(scope.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task {
            await load()
            children = (try? await store.makeProvider().municipalities(chamber: settings.chamber, province: scope)) ?? []
            // Actualización periódica mientras la pantalla está abierta
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(max(30, settings.foregroundSeconds)) * 1_000_000_000)
                if Task.isCancelled { break }
                await load()
            }
        }
    }

    private func load() async {
        do {
            snapshot = try await store.makeProvider().fetch(chamber: settings.chamber, scope: scope)
            error = nil
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
