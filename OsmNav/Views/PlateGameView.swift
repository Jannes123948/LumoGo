import SwiftUI

// Kennzeichen-Spiel (0.21.0): Kürzel eintippen, sehen, woher es kommt, und sammeln.

/** Kennzeichen mit blauem Euro-Streifen. */
struct PlateSign: View {
    let code: String
    var country = "D"
    var height: CGFloat = 40

    var body: some View {
        HStack(spacing: 0) {
            Text(verbatim: country)
                .font(.system(size: height * 0.28, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: height * 0.42, height: height, alignment: .bottom)
                .padding(.bottom, height * 0.08)
                .frame(height: height)
                .background(Color(red: 0, green: 0.2, blue: 0.6))
            Text(verbatim: code)
                .font(.system(size: height * 0.68, weight: .heavy, design: .rounded))
                .foregroundStyle(.black)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, height * 0.2)
        }
        .frame(height: height)
        .background(.white)
        .clipShape(RoundedRectangle(cornerRadius: height * 0.16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: height * 0.16, style: .continuous).strokeBorder(.black, lineWidth: max(1.5, height * 0.05)))
        .accessibilityElement(children: .combine)
    }
}

struct PlateGameSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PlateGameView()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}

struct PlateGameView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @State private var foreign = false
    @State private var input = ""
    @State private var seen: [SeenPlate] = []
    @State private var justAdded: String?
    @State private var confirmClear = false
    @FocusState private var typing: Bool

    private var code: String { Plates.normalize(input) }
    private var showForeign: Bool { settings.plateForeign && foreign }

    var body: some View {
        List {
            if settings.plateForeign {
                Section {
                    Picker("", selection: $foreign) {
                        Text(verbatim: L("Deutschland")).tag(false)
                        Text(verbatim: L("Ausland")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if showForeign { foreignSection } else { germanSection }
            progressSection
            if !collected.isEmpty { collectionSection }
        }
        .navigationTitle(Text(verbatim: L("Kennzeichen-Spiel")))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { seen = PlateStore.list() }
        .confirmationDialog(L("Alle gesammelten Kennzeichen löschen?"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Alle löschen", role: .destructive) {
                PlateStore.clear()
                seen = []
            }
        }
    }

    // MARK: Deutschland

    private var germanSection: some View {
        Section {
            HStack(spacing: 12) {
                PlateSign(code: code.isEmpty ? "?" : code, height: 54)
                TextField(L("Kürzel, z. B. WOR"), text: $input)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.title3.weight(.semibold))
                    .focused($typing)
                    .submitLabel(.done)
                    .onSubmit { if let plate = Plates.all[code] { collect(plate) } }
                if !input.isEmpty {
                    Button { input = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Leeren")
                }
            }
            if let plate = Plates.all[code] {
                PlateInfo(plate: plate)
                Button { collect(plate) } label: {
                    Label(isSeen(plate.code) ? L("Nochmal gesehen") : L("Gesehen!"), systemImage: "eye.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else if !code.isEmpty {
                Text(verbatim: suggestions.isEmpty ? L("Dieses Kürzel gibt es nicht.") : L("Dieses Kürzel allein gibt es nicht. Meinst du:"))
                    .foregroundStyle(.secondary)
            }
            if !code.isEmpty, !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestions, id: \.code) { plate in
                            Button { input = plate.code } label: { PlateSign(code: plate.code, height: 32) }.buttonStyle(.plain)
                        }
                    }
                }
            }
        } footer: {
            Text(verbatim: L("Für Mitfahrer: Buchstaben vor dem Strich eintippen. Kürzel: Wikipedia, CC BY-SA 4.0."))
        }
    }

    private var suggestions: [Plate] { Plates.suggestions(code, in: Plates.all).filter { $0.code != code } }

    private func isSeen(_ code: String) -> Bool { seen.contains { !$0.foreign && $0.code == code } }

    private func collect(_ plate: Plate) {
        let new = PlateStore.add(plate.code, foreign: false)
        seen = PlateStore.list()
        justAdded = "D:" + plate.code
        UIImpactFeedbackGenerator(style: new ? .heavy : .light).impactOccurred()
        let state = plate.states.map { Region(id: $0).name }.joined(separator: L(" oder "))
        model.speakPlate([plate.plainOrigin, state].filter { !$0.isEmpty }.joined(separator: ", "))
        input = ""
        typing = false
    }

    // MARK: Ausland

    private var foreignSection: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 10) {
                ForEach(Plates.countries, id: \.sign) { country in
                    let entry = seen.first { $0.foreign && $0.code == country.sign }
                    Button { collect(country) } label: {
                        VStack(spacing: 3) {
                            Text(verbatim: Region.flag(country.iso)).font(.system(size: 30)).opacity(entry == nil ? 0.45 : 1)
                            Text(verbatim: country.sign).font(.headline)
                            Text(verbatim: Region.countryName(country.iso)).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(entry == nil ? Color.secondary.opacity(0.1) : Color.green.opacity(0.22), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        } footer: {
            Text(verbatim: L("Antippen, wenn du ein Auto aus dem Land siehst."))
        }
    }

    private func collect(_ country: Plates.Country) {
        let new = PlateStore.add(country.sign, foreign: true)
        seen = PlateStore.list()
        UIImpactFeedbackGenerator(style: new ? .heavy : .light).impactOccurred()
        model.speakPlate(Region.countryName(country.iso))
    }

    // MARK: Stand und Sammlung

    private var progress: PlateProgress { PlateProgress(seen, plates: Plates.all) }

    private var progressSection: some View {
        let progress = self.progress
        return Section {
            if showForeign {
                bar(L("%lld von %lld Ländern", progress.countries, Plates.countries.count), Double(progress.countries) / Double(Plates.countries.count))
            } else {
                bar(L("%lld von %lld Kürzeln", progress.german, Plates.all.count), Double(progress.german) / Double(max(Plates.all.count, 1)))
                bar(L("%lld von 16 Bundesländern", progress.states), Double(progress.states) / 16)
                ForEach(progress.byState.sorted { ($1.value, $0.key) < ($0.value, $1.key) }, id: \.key) { id, count in
                    HStack(spacing: 10) {
                        StateStripes(id: id)
                        Text(verbatim: Region(id: id).name)
                        Spacer()
                        Text(verbatim: "\(count) / \(Plates.count(state: id, in: Plates.all))").foregroundStyle(.secondary).monospacedDigit()
                    }
                    .font(.subheadline)
                }
            }
        } header: {
            Text(verbatim: L("Dein Stand"))
        }
    }

    private func bar(_ title: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(.subheadline.weight(.semibold))
            ProgressView(value: min(max(value, 0), 1))
        }
    }

    private var collected: [SeenPlate] { seen.filter { $0.foreign == showForeign } }

    private var collectionSection: some View {
        Section {
            ForEach(collected) { entry in
                HStack(spacing: 12) {
                    PlateSign(code: entry.code, country: entry.foreign ? "" : "D", height: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: name(entry)).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(verbatim: L("%lld× gesehen, zuerst %@", entry.count, Fmt.smart(entry.firstSeen))).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(entry.id == justAdded ? Color.green.opacity(0.18) : nil)
            }
            .onDelete { offsets in
                offsets.map { collected[$0].id }.forEach(PlateStore.remove)
                seen = PlateStore.list()
            }
            Button("Alle löschen", role: .destructive) { confirmClear = true }
        } header: {
            Text(verbatim: L("Gesammelt"))
        }
    }

    private func name(_ entry: SeenPlate) -> String {
        if entry.foreign { return Plates.country(sign: entry.code).map { Region.countryName($0.iso) } ?? entry.code }
        guard let plate = Plates.all[entry.code] else { return entry.code }
        return plate.plainOrigin.isEmpty ? (plate.districts.first ?? plate.code) : plate.plainOrigin
    }
}

/** Woher kommt das Kürzel? Herkunft mit fetten Buchstaben, Kreise, Bundesland. */
private struct PlateInfo: View {
    let plate: Plate

    private var origin: Text {
        plate.originParts.reduce(Text(verbatim: "")) { text, part in
            text + Text(verbatim: part.text).fontWeight(part.bold ? .heavy : .regular)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !plate.origin.isEmpty { origin.font(.title2) }
            ForEach(plate.districts, id: \.self) { Text(verbatim: $0).font(.subheadline) }
            ForEach(plate.states, id: \.self) { id in
                HStack(spacing: 8) {
                    StateStripes(id: id)
                    Text(verbatim: Region(id: id).name).font(.subheadline.weight(.semibold))
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/** Landesfarben als kleine Flagge (keine Wappen). */
private struct StateStripes: View {
    let id: String

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(Region(id: id).stripes.enumerated()), id: \.offset) { _, hex in Color(hex: hex) }
        }
        .frame(width: 26, height: 17)
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}
