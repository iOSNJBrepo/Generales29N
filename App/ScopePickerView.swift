import SwiftUI

struct ScopePickerView: View {
    @EnvironmentObject var store: ElectionStore
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var official: [OfficialSection]? = nil
    @State private var officialError: String? = nil

    struct OfficialSection: Identifiable {
        let id = UUID()
        let title: String
        let scopes: [Scope]
    }

    private func matches(_ s: Scope) -> Bool {
        search.isEmpty || s.name.localizedCaseInsensitiveContains(search)
    }

    var body: some View {
        NavigationStack {
            List {
                if settings.provider == .ministerio {
                    officialList
                } else {
                    staticList
                }
            }
            .task(id: settings.chamber) {
                guard settings.provider == .ministerio else { return }
                do {
                    let secs = try await MinisterioProvider().scopeSections(chamber: settings.chamber)
                    official = secs.map { OfficialSection(title: $0.title, scopes: $0.scopes) }
                } catch {
                    officialError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
            .searchable(text: $search, prompt: "Buscar ámbito")
            .navigationTitle("Ámbito")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
            }
        }
    }

    @ViewBuilder private var officialList: some View {
        if let official {
            ForEach(official) { sec in
                let items = sec.scopes.filter(matches)
                if !items.isEmpty {
                    Section(sec.title) {
                        ForEach(items) { sc in
                            row(sc)
                            if (sc.level ?? 0) == 30 && search.isEmpty {
                                NavigationLink("Municipios de \(sc.name)") {
                                    MunicipalityList(province: sc, onPick: pick)
                                }
                                .font(.caption)
                            }
                        }
                    }
                }
            }
        } else if let officialError {
            Text(officialError).foregroundStyle(.secondary)
        } else {
            HStack { ProgressView(); Text("Cargando ámbitos oficiales…").foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private var staticList: some View {
                if matches(.spain) {
                    Section { row(.spain) }
                }
                let ccaa = Scope.ccaa.filter(matches)
                if !ccaa.isEmpty {
                    Section("Comunidades autónomas") { ForEach(ccaa) { row($0) } }
                }
                let provs = Scope.provinces.filter(matches)
                if !provs.isEmpty {
                    Section("Circunscripciones") { ForEach(provs) { row($0) } }
                }
                let cera = Scope.cera.filter(matches)
                if !cera.isEmpty {
                    Section("Voto exterior (CERA)") { ForEach(cera) { row($0) } }
                }
                if !provs.isEmpty {
                    Section("Municipios") {
                        ForEach(provs) { p in
                            NavigationLink("Municipios de \(p.name)") {
                                MunicipalityList(province: p, onPick: pick)
                            }
                        }
                    }
                }
    }

    private func row(_ s: Scope) -> some View {
        Button { pick(s) } label: {
            HStack {
                Text(s.name).foregroundStyle(.primary)
                Spacer()
                if s == settings.scope { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
        }
    }

    private func pick(_ s: Scope) {
        settings.scope = s
        dismiss()
    }
}

struct MunicipalityList: View {
    let province: Scope
    let onPick: (Scope) -> Void
    @EnvironmentObject var store: ElectionStore
    @EnvironmentObject var settings: AppSettings
    @State private var items: [Scope] = []
    @State private var error: String?
    @State private var loading = true
    @State private var search = ""

    var body: some View {
        List {
            if loading { ProgressView() }
            if let error { Text(error).foregroundStyle(.secondary) }
            ForEach(items.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { m in
                Button(m.name) { onPick(m) }
            }
        }
        .searchable(text: $search, prompt: "Buscar municipio")
        .navigationTitle(province.name)
        .task {
            do {
                items = try await store.makeProvider().municipalities(chamber: settings.chamber, province: province)
                if items.isEmpty { error = "Esta fuente de datos no ofrece resultados por municipio." }
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            loading = false
        }
    }
}
