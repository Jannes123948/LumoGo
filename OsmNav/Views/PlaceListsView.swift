import SwiftUI

/** Eigene Listen („Urlaub 2027“): Orte sammeln, ordnen, Route durch alle. */
struct PlaceListsView: View {
    @State private var lists = PlaceListStore.list()
    @State private var creating = false
    @State private var name = ""
    /** Schließt das Blatt, nachdem eine Route gestartet wurde. */
    let close: () -> Void

    var body: some View {
        List {
            if lists.isEmpty {
                Text("Noch keine Listen. Sammle hier Orte, zum Beispiel für den Urlaub, und fahre sie mit einer Route ab.").foregroundStyle(.secondary)
            }
            ForEach(lists) { list in
                NavigationLink {
                    PlaceListDetailView(list: list, close: close)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: list.name)
                        Text(verbatim: L("%lld Orte", list.places.count)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { offsets in
                offsets.map { lists[$0].id }.forEach(PlaceListStore.remove)
                lists = PlaceListStore.list()
            }
            Button { name = ""; creating = true } label: { Label("Neue Liste", systemImage: "plus") }
        }
        .navigationTitle("Listen")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { lists = PlaceListStore.list() }
        .alert("Neue Liste", isPresented: $creating) {
            TextField("Name", text: $name)
            Button("Abbrechen", role: .cancel) {}
            Button("Anlegen") {
                let trimmed = name.trimmingCharacters(in: .whitespaces)
                PlaceListStore.save(PlaceList(id: UUID().uuidString, name: trimmed.isEmpty ? L("Neue Liste") : trimmed, places: [], createdAt: Date()))
                lists = PlaceListStore.list()
            }
        }
    }
}

private struct PlaceListDetailView: View {
    @EnvironmentObject private var model: AppModel
    @State var list: PlaceList
    @State private var renaming = false
    @State private var name = ""
    let close: () -> Void

    var body: some View {
        List {
            if list.places.count >= 1 {
                Button {
                    close()
                    model.loadPlaceList(list)
                } label: { Label("Route durch alle Orte", systemImage: "arrow.triangle.turn.up.right.diamond.fill").font(.headline) }
            }
            Section {
                ForEach(Array(list.places.enumerated()), id: \.offset) { _, place in
                    Button {
                        close()
                        model.showPlace(place)
                    } label: { Text(verbatim: place.label).foregroundStyle(.primary).lineLimit(2) }
                }
                .onMove { list.places.move(fromOffsets: $0, toOffset: $1); PlaceListStore.save(list) }
                .onDelete { list.places.remove(atOffsets: $0); PlaceListStore.save(list) }
                if list.places.isEmpty { Text("Noch keine Orte.").foregroundStyle(.secondary) }
            } header: {
                Text("Orte")
            }
            Section {
                if !model.waypoints.isEmpty {
                    Button { add(model.waypoints.map { SavedStop(label: $0.label, lat: $0.point.latitude, lon: $0.point.longitude) }) }
                        label: { Label("Aktuelle Ziele hinzufügen", systemImage: "mappin.circle.fill") }
                }
                if let here = model.currentPosition {
                    Button { add([SavedStop(label: L("Standort vom %@", Date().formatted(date: .numeric, time: .shortened)), lat: here.latitude, lon: here.longitude)]) }
                        label: { Label("Aktueller Standort", systemImage: "location.fill") }
                }
                let favorites = FavoritesStore.list()
                if !favorites.isEmpty {
                    Menu {
                        ForEach(favorites) { favorite in
                            Button(favorite.name) { add([SavedStop(label: favorite.name, lat: favorite.point.latitude, lon: favorite.point.longitude)]) }
                        }
                    } label: { Label("Aus Favoriten", systemImage: "star.fill") }
                }
            } header: {
                Text("Hinzufügen")
            } footer: {
                Text("Andere Orte: in der Suche oder auf der Karte als Ziel wählen, dann hier „Aktuelle Ziele hinzufügen“.")
            }
        }
        .navigationTitle(Text(verbatim: list.name))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { name = list.name; renaming = true } label: { Image(systemName: "pencil") }.accessibilityLabel("Umbenennen")
                EditButton()
            }
        }
        .alert("Liste umbenennen", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Abbrechen", role: .cancel) {}
            Button("Speichern") {
                let trimmed = name.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { return }
                list.name = trimmed
                PlaceListStore.save(list)
            }
        }
    }

    private func add(_ places: [SavedStop]) {
        let known = Set(list.places)
        list.places.append(contentsOf: places.filter { !known.contains($0) })
        PlaceListStore.save(list)
    }
}
