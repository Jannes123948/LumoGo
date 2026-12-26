import SwiftUI

// Kennzeichen-Spiel: Kürzel eintippen, sehen, woher es kommt, und im Album sammeln.

// MARK: - Kennzeichen

/** Kennzeichen mit Euro-Streifen (Sterne + Land). */
struct PlateSign: View {
    let code: String
    var country = "D"
    var height: CGFloat = 40

    var body: some View {
        HStack(spacing: 0) {
            PlateEuroStrip(country: country, height: height)
            Text(verbatim: code)
                .font(PlateStyle.font(height))
                .foregroundStyle(PlateStyle.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, height * 0.22)
        }
        .plateFrame(height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: code))
    }
}

private enum PlateStyle {
    static let ink = Color(white: 0.08)
    static func font(_ height: CGFloat) -> Font { .system(size: height * 0.7, weight: .bold).width(.condensed) }
}

private extension View {
    /** Weißes Blech mit schwarzem Rand. */
    func plateFrame(_ height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: height * 0.16, style: .continuous)
        return frame(height: height)
            .background(LinearGradient(colors: [.white, Color(white: 0.92)], startPoint: .top, endPoint: .bottom))
            .clipShape(shape)
            .overlay(shape.strokeBorder(PlateStyle.ink, lineWidth: max(1.5, height * 0.045)))
            .shadow(color: .black.opacity(0.18), radius: height * 0.05, y: height * 0.03)
    }
}

/** Blauer Streifen: zwölf Sterne im Kreis, darunter das Land. */
private struct PlateEuroStrip: View {
    let country: String
    let height: CGFloat

    var body: some View {
        VStack(spacing: height * 0.06) {
            Canvas { context, size in
                let radius = size.width * 0.38, star = size.width * 0.11
                for i in 0..<12 {
                    let angle = Double(i) / 12 * 2 * .pi
                    let center = CGPoint(x: size.width / 2 + radius * sin(angle), y: size.height / 2 - radius * cos(angle))
                    context.fill(Path(ellipseIn: CGRect(x: center.x - star / 2, y: center.y - star / 2, width: star, height: star)), with: .color(.yellow))
                }
            }
            .frame(width: height * 0.34, height: height * 0.34)
            Text(verbatim: country).font(.system(size: height * 0.27, weight: .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5)
        }
        .frame(width: height * 0.42, height: height)
        .background(Color(red: 0, green: 0.2, blue: 0.6))
    }
}

/** Kennzeichen im Album: bunt, wenn gesammelt, sonst blass; mit Zähler ab dem zweiten Mal. */
private struct AlbumPlate: View {
    let code: String
    var country = "D"
    let count: Int

    var body: some View {
        PlateSign(code: code, country: country, height: 36)
            .saturation(count > 0 ? 1 : 0)
            .opacity(count > 0 ? 1 : 0.3)
            .overlay(alignment: .topTrailing) {
                if count > 1 {
                    Text(verbatim: "\(count)×")
                        .font(.caption2.weight(.heavy)).monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(.green, in: Capsule())
                        .offset(x: 7, y: -7)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
    }
}

// MARK: - Spiel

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
    @State private var catchCard: Catch?
    @State private var detail: Plate?
    @FocusState private var typing: Bool

    /** Gerade gesammelt: kurze Belohnung unter dem Eingabefeld. */
    private struct Catch: Equatable {
        let id = UUID()
        let code: String
        let country: String
        let headline: String
        let text: String
        let new: Bool
    }

    private var code: String { Plates.normalize(input) }
    private var showForeign: Bool { settings.plateForeign && foreign }
    private var collected: [SeenPlate] { seen.filter { $0.foreign == showForeign } }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if settings.plateForeign {
                    Picker("", selection: $foreign) {
                        Text(verbatim: L("Deutschland")).tag(false)
                        Text(verbatim: L("Ausland")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                PlateHero(progress: PlateProgress(seen, plates: Plates.all), foreign: showForeign)
                if !showForeign { inputCard }
                if let catchCard { catchView(catchCard) }
                if showForeign { countryGrid } else { stateGrid }
                if !collected.isEmpty { recent }
                voiceCard
                Text(verbatim: showForeign ? L("Antippen, wenn du ein Auto aus dem Land siehst.")
                     : L("Für Mitfahrer: Buchstaben vor dem Strich eintippen. Kürzel: Wikipedia, CC BY-SA 4.0."))
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
            }
            .padding(16)
            .animation(.spring(response: 0.4, dampingFraction: 0.72), value: catchCard)
            .animation(.easeInOut(duration: 0.2), value: code)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemGroupedBackground))
        .navigationTitle(Text(verbatim: L("Kennzeichen-Spiel")))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { seen = PlateStore.list() }
        .sheet(item: $detail) { plate in
            PlateDetailSheet(plate: plate) { seen = PlateStore.list() }
        }
        .task(id: catchCard?.id) {
            guard catchCard != nil else { return }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled { catchCard = nil }
        }
    }

    // MARK: Eingabe

    private var suggestions: [Plate] { Plates.suggestions(code, in: Plates.all).filter { $0.code != code } }

    private func isSeen(_ code: String) -> Bool { seen.contains { !$0.foreign && $0.code == code } }

    private var inputCard: some View {
        VStack(spacing: 14) {
            HStack(spacing: 0) {
                PlateEuroStrip(country: "D", height: 84)
                TextField("", text: $input, prompt: Text(verbatim: "WOR").foregroundColor(Color(white: 0.8)))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(PlateStyle.font(84))
                    .foregroundStyle(PlateStyle.ink)
                    .tint(.blue)
                    .multilineTextAlignment(.center)
                    .focused($typing)
                    .submitLabel(.done)
                    .onSubmit { if let plate = Plates.all[code] { collect(plate) } }
                    .onChange(of: input) { text in
                        let clean = Plates.normalize(text)
                        if clean != text { input = clean }
                    }
                    .accessibilityLabel(Text(verbatim: L("Kürzel, z. B. WOR")))
            }
            .plateFrame(84)
            .frame(maxWidth: 260)
            .onTapGesture { typing = true }

            if let plate = Plates.all[code] {
                PlateInfo(plate: plate, centered: true)
                Button { collect(plate) } label: {
                    Label(isSeen(plate.code) ? L("Nochmal gesehen") : L("Gesehen!"), systemImage: "eye.fill").font(.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else if code.isEmpty {
                Text(verbatim: L("Welches Kennzeichen siehst du?")).font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text(verbatim: suggestions.isEmpty ? L("Dieses Kürzel gibt es nicht.") : L("Dieses Kürzel allein gibt es nicht. Meinst du:"))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if !code.isEmpty, !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(suggestions, id: \.code) { plate in
                            Button { input = plate.code } label: { PlateSign(code: plate.code, height: 34) }.buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .plateCard()
    }

    private func collect(_ plate: Plate) {
        let before = PlateProgress(seen, plates: Plates.all).byState
        let new = PlateStore.add(plate.code, foreign: false)
        seen = PlateStore.list()
        let states = plate.states.map { Region(id: $0).name }.joined(separator: L(" oder "))
        let newState = plate.states.count == 1 ? plate.states.first { before[$0] == nil } : nil
        let headline = newState.map { L("Neues Bundesland: %@!", Region(id: $0).name) } ?? self.headline(new, id: "D:" + plate.code)
        reward(Catch(code: plate.code, country: "D", headline: headline,
                     text: [plate.title, states].filter { !$0.isEmpty }.joined(separator: " · "), new: new))
        model.speakPlate([plate.plainOrigin, states].filter { !$0.isEmpty }.joined(separator: ", "))
        input = ""
        typing = false
    }

    private func collect(_ country: Plates.Country) {
        let new = PlateStore.add(country.sign, foreign: true)
        seen = PlateStore.list()
        let name = Region.countryName(country.iso)
        reward(Catch(code: country.sign, country: "", headline: headline(new, id: "X:" + country.sign), text: "\(Region.flag(country.iso)) \(name)", new: new))
        model.speakPlate(name)
    }

    private func headline(_ new: Bool, id: String) -> String {
        new ? L("Neu in deiner Sammlung!") : L("Schon %lld× gesehen", seen.first { $0.id == id }?.count ?? 1)
    }

    private func reward(_ card: Catch) {
        catchCard = card
        if card.new {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private func catchView(_ card: Catch) -> some View {
        HStack(spacing: 14) {
            PlateSign(code: card.code, country: card.country, height: 44).rotationEffect(.degrees(-4))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: card.headline).font(.headline)
                Text(verbatim: card.text).font(.subheadline).opacity(0.9)
            }
            Spacer(minLength: 0)
            Image(systemName: card.new ? "sparkles" : "checkmark.circle.fill").font(.title2)
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(LinearGradient(colors: card.new ? [Color(hex: 0x2E7D32), Color(hex: 0x43A047)] : [Color(hex: 0x455A64), Color(hex: 0x607D8B)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .id(card.id)
        .transition(.scale(scale: 0.7).combined(with: .opacity))
    }

    // MARK: Album

    private func title(_ text: String) -> some View {
        Text(verbatim: text).font(.title3.weight(.bold)).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var stateGrid: some View {
        let counts = PlateProgress(seen, plates: Plates.all).byState
        let states = Region.states.keys.filter { Plates.totals[$0] != nil }.sorted { Region(id: $0).name < Region(id: $1).name }
        return VStack(spacing: 10) {
            title(L("Bundesländer"))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(states, id: \.self) { id in
                    NavigationLink { StateAlbumView(state: id, onChange: { seen = PlateStore.list() }) } label: {
                        StateTile(id: id, count: counts[id] ?? 0, total: Plates.totals[id] ?? 0)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var countryGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
            ForEach(Plates.countries, id: \.sign) { country in
                let count = seen.first { $0.foreign && $0.code == country.sign }?.count ?? 0
                Button { collect(country) } label: {
                    VStack(spacing: 3) {
                        Text(verbatim: Region.flag(country.iso)).font(.system(size: 36)).saturation(count > 0 ? 1 : 0).opacity(count > 0 ? 1 : 0.4)
                        Text(verbatim: country.sign).font(.headline)
                        Text(verbatim: Region.countryName(country.iso)).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10).padding(.horizontal, 4)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.green, lineWidth: count > 0 ? 2 : 0))
                    .overlay(alignment: .topTrailing) {
                        if count > 0 {
                            Text(verbatim: "\(count)×").font(.caption2.weight(.heavy)).foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 2).background(.green, in: Capsule()).padding(6)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var recent: some View {
        VStack(spacing: 10) {
            HStack {
                title(L("Zuletzt gesehen"))
                NavigationLink { PlateAlbumView(foreign: showForeign) } label: { Text(verbatim: L("Alle anzeigen")).font(.subheadline.weight(.semibold)).fixedSize() }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(collected.prefix(12)) { entry in
                        Button { if !entry.foreign { detail = Plates.all[entry.code] } } label: {
                            VStack(spacing: 2) {
                                AlbumPlate(code: entry.code, country: entry.foreign ? "" : "D", count: entry.count)
                                Text(verbatim: entry.title).font(.caption2).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 92)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 2).padding(.trailing, 8)
            }
        }
        .plateCard()
    }

    // MARK: Stimme

    private var voiceCard: some View {
        VStack(spacing: 12) {
            Toggle(isOn: $settings.plateVoice) { Label(L("Kennzeichen vorlesen"), systemImage: "speaker.wave.2.fill") }
            if settings.plateVoice {
                Divider()
                HStack {
                    Text(verbatim: L("Stimme"))
                    Spacer()
                    PlateVoicePicker()
                }
                Button { model.previewPlateVoice() } label: { Label("Probe anhören", systemImage: "play.circle.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
            }
        }
        .plateCard()
    }
}

/** Stimme des Spiels: wie die Navi-Ansagen oder eine eigene; nach der Wahl gleich eine Hörprobe. */
struct PlateVoicePicker: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @State private var voices = SpeechService.voices()

    var body: some View {
        Picker(selection: Binding(get: { voices.contains { $0.id == settings.plateVoiceIdentifier } ? settings.plateVoiceIdentifier : "" }, set: {
            settings.plateVoiceIdentifier = $0
            model.previewPlateVoice()
        })) {
            Text(verbatim: L("Wie bei der Navigation")).tag("")
            ForEach(voices) { voice in Text(verbatim: "\(voice.name) · \(voice.qualityLabel)").tag(voice.id) }
        } label: {
            Text(verbatim: L("Stimme im Spiel"))
        }
        .pickerStyle(.menu)
    }
}

private extension View {
    func plateCard() -> some View {
        padding(16)
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private extension SeenPlate {
    var title: String {
        if foreign { return Plates.country(sign: code).map { Region.countryName($0.iso) } ?? code }
        return Plates.all[code]?.title ?? code
    }
}

/** Kopf: Ring mit dem Stand der Sammlung. */
private struct PlateHero: View {
    let progress: PlateProgress
    let foreign: Bool

    private var value: Double {
        foreign ? Double(progress.countries) / Double(max(Plates.countries.count, 1)) : Double(progress.german) / Double(max(Plates.all.count, 1))
    }

    var body: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle().stroke(.white.opacity(0.25), lineWidth: 9)
                Circle().trim(from: 0, to: value).stroke(.yellow, style: StrokeStyle(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(-90))
                Text(verbatim: "\(foreign ? progress.countries : progress.german)")
                    .font(.system(size: 28, weight: .heavy, design: .rounded)).monospacedDigit().minimumScaleFactor(0.5).padding(12)
            }
            .frame(width: 84, height: 84)
            .animation(.easeOut(duration: 0.6), value: value)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: L("Deine Sammlung")).font(.title3.weight(.bold))
                if foreign {
                    Text(verbatim: L("%lld von %lld Ländern", progress.countries, Plates.countries.count))
                } else {
                    Text(verbatim: L("%lld von %lld Kürzeln", progress.german, Plates.all.count))
                    Text(verbatim: L("%lld von 16 Bundesländern", progress.states))
                }
            }
            .font(.subheadline)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(18)
        .background(LinearGradient(colors: [Color(hex: 0x0B3D91), Color(hex: 0x1E88E5)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/** Bundesland in der Übersicht: Farben, Name, Fortschritt. */
private struct StateTile: View {
    let id: String
    let count: Int
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                StateStripes(id: id)
                Spacer(minLength: 0)
                if count == total, total > 0 { Image(systemName: "checkmark.seal.fill").foregroundStyle(.yellow) }
                Text(verbatim: "\(count)/\(total)").font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
            }
            Text(verbatim: Region(id: id).name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.65)
            ProgressView(value: total > 0 ? Double(count) / Double(total) : 0).tint(.green)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .opacity(count > 0 ? 1 : 0.7)
        .contentShape(Rectangle())
    }
}

// MARK: - Unterseiten

/** Albumseite eines Bundeslands: alle Kürzel, gesammelte bunt, fehlende blass. */
private struct StateAlbumView: View {
    let state: String
    let onChange: () -> Void
    @State private var counts: [String: Int] = [:]
    @State private var detail: Plate?

    var body: some View {
        let all = Plates.plates(in: state)
        // Gesammelte zuerst, sonst gehen sie zwischen den vielen blassen unter.
        let plates = all.filter { counts[$0.code] != nil } + all.filter { counts[$0.code] == nil }
        ScrollView {
            VStack(spacing: 16) {
                StateTile(id: state, count: plates.filter { counts[$0.code] != nil }.count, total: plates.count)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 8) {
                    ForEach(plates, id: \.code) { plate in
                        Button { detail = plate } label: { AlbumPlate(code: plate.code, count: counts[plate.code] ?? 0) }.buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(Text(verbatim: Region(id: state).name))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
        .sheet(item: $detail) { plate in
            PlateDetailSheet(plate: plate) {
                load()
                onChange()
            }
        }
    }

    private func load() { counts = Dictionary(PlateStore.list().filter { !$0.foreign }.map { ($0.code, $0.count) }, uniquingKeysWith: +) }
}

/** Die ganze Sammlung, sortierbar; löschen per langem Druck. */
private struct PlateAlbumView: View {
    let foreign: Bool
    @State private var seen: [SeenPlate] = []
    @State private var sort: PlateSort = .newest
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("", selection: $sort) { ForEach(PlateSort.allCases) { Text(verbatim: $0.label).tag($0) } }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 14) {
                    ForEach(sort.apply(seen)) { entry in
                        VStack(spacing: 2) {
                            AlbumPlate(code: entry.code, country: entry.foreign ? "" : "D", count: entry.count)
                            Text(verbatim: entry.title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            Text(verbatim: Fmt.smart(entry.firstSeen)).font(.caption2).foregroundStyle(.tertiary).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                PlateStore.remove(id: entry.id)
                                load()
                            } label: { Label(L("Aus der Sammlung entfernen"), systemImage: "trash") }
                        }
                    }
                }
                Text(verbatim: L("Lange drücken, um ein Kennzeichen zu entfernen.")).font(.footnote).foregroundStyle(.secondary)
            }
            .padding(16)
            .animation(.easeInOut(duration: 0.25), value: sort)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(Text(verbatim: L("Deine Sammlung")))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(role: .destructive) { confirmClear = true } label: { Image(systemName: "trash") }
                    .accessibilityLabel(Text("Alle löschen"))
                    .disabled(seen.isEmpty)
            }
        }
        .onAppear(perform: load)
        .confirmationDialog(L("Alle gesammelten Kennzeichen löschen?"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Alle löschen", role: .destructive) {
                PlateStore.clear()
                load()
            }
        }
    }

    private func load() { seen = PlateStore.list().filter { $0.foreign == foreign } }
}

/** Ein Kürzel im Detail: Herkunft, Kreise, Land, wie oft gesehen. */
private struct PlateDetailSheet: View {
    let plate: Plate
    let onChange: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let entry = PlateStore.list().first { !$0.foreign && $0.code == plate.code }
        ScrollView {
            VStack(spacing: 18) {
                PlateSign(code: plate.code, height: 84)
                PlateInfo(plate: plate, centered: true)
                Text(verbatim: entry.map { L("%lld× gesehen, zuerst %@", $0.count, Fmt.smart($0.firstSeen)) } ?? L("Noch nicht gesehen"))
                    .font(.subheadline).foregroundStyle(.secondary)
                if let entry {
                    Button(role: .destructive) {
                        PlateStore.remove(id: entry.id)
                        onChange()
                        dismiss()
                    } label: { Label(L("Aus der Sammlung entfernen"), systemImage: "trash") }
                }
            }
            .padding(24)
            .padding(.top, 12)
            .frame(maxWidth: .infinity)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

extension Plate: Identifiable {
    var id: String { code }
}

/** Woher kommt das Kürzel? Herkunft mit fetten Buchstaben, Kreise, Bundesland. */
private struct PlateInfo: View {
    let plate: Plate
    var centered = false

    private var origin: Text {
        plate.originParts.reduce(Text(verbatim: "")) { text, part in
            text + Text(verbatim: part.text).fontWeight(part.bold ? .heavy : .regular)
        }
    }

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 6) {
            if !plate.origin.isEmpty { origin.font(.title2) }
            ForEach(plate.districts, id: \.self) { Text(verbatim: $0).font(.subheadline) }
            ForEach(plate.states, id: \.self) { id in
                HStack(spacing: 8) {
                    StateStripes(id: id)
                    Text(verbatim: Region(id: id).name).font(.subheadline.weight(.semibold))
                }
            }
        }
        .multilineTextAlignment(centered ? .center : .leading)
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
