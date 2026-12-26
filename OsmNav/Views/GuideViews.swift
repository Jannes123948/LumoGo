import SwiftUI

/** Rundes Themen-Symbol des Reiseführers. */
struct GuideBadge: View {
    let category: GuideCategory
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: category.symbol)
            .font(.system(size: size * 0.45, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color(hex: category.colorHex), in: Circle())
    }
}

/** Alles, was unterwegs kurz über der Karte erscheint: Grenzschild, Geschichte, Ankunft. */
struct CompanionBanners: View {
    @ObservedObject var guide: TravelGuide
    @ObservedObject var journey: JourneyTracker
    let navigating: Bool
    let onPoster: (Trip) -> Void
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(spacing: 8) {
            if let sign = journey.border {
                BorderBanner(sign: sign) { journey.dismissBorder() }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if let story = guide.current {
                GuideBanner(story: story, speaking: guide.speaking) { guide.stop() }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if !navigating, let arrival = journey.arrival {
                ArrivalCard(arrival: arrival, showPoster: settings.tripPoster, onPoster: { onPoster(arrival.trip) }, onClose: { journey.arrival = nil })
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: journey.border)
        .animation(.easeInOut(duration: 0.25), value: guide.current)
        .animation(.easeInOut(duration: 0.25), value: journey.arrival?.id)
    }
}

/** Laufende Geschichte: Thema, Ort, Quelle und Stopp. */
struct GuideBanner: View {
    let story: GuideStory
    let speaking: Bool
    let onStop: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            GuideBadge(category: story.place.category)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: story.place.name).font(.subheadline.weight(.bold))
                Text("Quelle: Wikipedia, CC BY-SA 4.0, gekürzt").font(.caption2).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Button(action: onStop) {
                Image(systemName: speaking ? "stop.fill" : "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .frame(width: 42, height: 42)
                    .background(Color.secondary.opacity(0.18), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(speaking ? "Geschichte beenden" : "Schließen")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassSurface(RoundedRectangle(cornerRadius: 18, style: .continuous), fallback: Color(.secondarySystemBackground), shadowRadius: 4)
    }
}

/** Reiseführer-Blatt: Geschichten der Umgebung und alles schon Gehörte. */
struct GuideSheet: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View { GuideList(guide: model.guide) }
}

private struct GuideList: View {
    @ObservedObject var guide: TravelGuide
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: $settings.travelGuide) { Label("Reiseführer", systemImage: "headphones") }
                    if settings.travelGuide {
                        Button { guide.togglePause() } label: {
                            Label(guide.isPaused ? "Weiter erzählen" : "30 Minuten Pause", systemImage: guide.isPaused ? "play.fill" : "pause.fill")
                        }
                        NavigationLink { HeardStoriesView() } label: { Label("Schon gehört", systemImage: "checkmark.circle") }
                        NavigationLink { GuideSettingsPage() } label: { Label("Einstellungen", systemImage: "gearshape") }
                    }
                } footer: {
                    Text("LumoGo erzählt unterwegs Geschichten zu Dörfern, Flüssen, Kanälen, Burgen und mehr. Jede kommt nur einmal, auf bekannten Strecken bleibt es also ruhig.")
                }
                if let story = guide.current {
                    Section("Läuft gerade") {
                        Text(verbatim: story.text).font(.callout)
                        if let url = story.articleURL { Link(destination: url) { Label("Artikel in Wikipedia", systemImage: "safari") } }
                    }
                }
                if settings.travelGuide {
                    Section("In der Nähe") {
                        let places = guide.nearby()
                        if places.isEmpty {
                            if guide.loading {
                                HStack(spacing: 10) {
                                    ProgressView()
                                    Text("Umgebung wird geladen …").foregroundStyle(.secondary)
                                }
                            } else {
                                Text(guide.loadFailed ? "Laden fehlgeschlagen. Internetverbindung prüfen." : "Hier ist nichts eingetragen.").foregroundStyle(.secondary)
                                Button("Erneut versuchen") { model.prepareGuide() }
                            }
                        }
                        ForEach(places, id: \.place.id) { item in
                            Button { guide.tell(item.place) } label: { row(item.place, item.distance) }
                                .foregroundStyle(.primary)
                        }
                    }
                }
            }
            .navigationTitle("Reiseführer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .onAppear { model.prepareGuide() }
            .onChange(of: settings.travelGuide) { on in if on { model.prepareGuide() } }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ place: GuidePlace, _ distance: Double) -> some View {
        HStack(spacing: 12) {
            GuideBadge(category: place.category, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: place.name).font(.subheadline.weight(.semibold))
                Text(verbatim: "\(place.category.label) · \(FormatUtils.formatDistance(distance))").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if GuideHistory.contains(place.id) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Schon gehört")
            }
            Image(systemName: "play.circle.fill").font(.title3).foregroundStyle(.tint)
        }
        .contentShape(Rectangle())
    }
}

/** Gehörte Geschichten: nachlesen, einzeln oder alle vergessen. */
struct HeardStoriesView: View {
    @State private var stories = GuideHistory.list()
    @State private var confirmClear = false

    var body: some View {
        List {
            if stories.isEmpty { Text("Noch keine Geschichten gehört.").foregroundStyle(.secondary) }
            ForEach(stories) { story in
                HStack(spacing: 12) {
                    GuideBadge(category: GuideCategory(rawValue: story.category) ?? .sight, size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: story.name).font(.subheadline.weight(.semibold))
                        Text(verbatim: Fmt.smart(story.date)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if let url = story.url.flatMap(URL.init(string:)) {
                        Link(destination: url) { Image(systemName: "safari").font(.title3) }.accessibilityLabel("Artikel in Wikipedia")
                    }
                }
            }
            .onDelete { offsets in
                offsets.map { stories[$0].id }.forEach(GuideHistory.remove)
                stories = GuideHistory.list()
            }
        }
        .navigationTitle("Schon gehört")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Alle vergessen", role: .destructive) { confirmClear = true }.disabled(stories.isEmpty)
        }
        .confirmationDialog("Alle gehörten Geschichten vergessen? Sie werden dann wieder erzählt.", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Alle vergessen", role: .destructive) {
                GuideHistory.clear()
                stories = []
            }
        }
    }
}
