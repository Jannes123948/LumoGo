import SwiftUI

// MARK: - Grenzschild

/** „Willkommen in Bayern!“ mit Landesfarben bzw. Flagge, bei neuen Ländern mit den wichtigsten Regeln. */
struct BorderBanner: View {
    let sign: JourneyTracker.BorderSign
    let onClose: () -> Void
    @EnvironmentObject private var settings: AppSettings

    private var rules: CountryRules? { sign.newCountry && settings.borderRules ? CountryRules.rules(sign.region.country) : nil }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            emblem
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: sign.newCountry ? Region.welcome(country: sign.region.country) : Region.welcome(sign.region.id))
                    .font(.headline)
                if let rules {
                    Text(verbatim: rules.spoken).font(.caption).fixedSize(horizontal: false, vertical: true)
                    Text("Angaben ohne Gewähr").font(.caption2).foregroundStyle(.secondary)
                } else if let capital = sign.region.capital {
                    Text(verbatim: L("Landeshauptstadt: %@", capital)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).frame(width: 34, height: 34) }
                .buttonStyle(.plain)
                .accessibilityLabel("Schließen")
        }
        .padding(12)
        .glassSurface(RoundedRectangle(cornerRadius: 18, style: .continuous), fallback: Color(.secondarySystemBackground), shadowRadius: 4)
    }

    @ViewBuilder
    private var emblem: some View {
        if sign.newCountry || sign.region.stripes.isEmpty {
            Text(verbatim: Region.flag(sign.region.country)).font(.system(size: 40))
        } else {
            VStack(spacing: 0) {
                ForEach(Array(sign.region.stripes.enumerated()), id: \.offset) { _, hex in Color(hex: hex) }
            }
            .frame(width: 46, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.25)))
        }
    }
}

// MARK: - Ankunft

struct ArrivalCard: View {
    let arrival: JourneyTracker.Arrival
    let showPoster: Bool
    let onPoster: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Angekommen!", systemImage: "flag.checkered").font(.headline)
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).frame(width: 34, height: 34) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Schließen")
            }
            ForEach(arrival.badges) { badge in
                HStack(spacing: 10) {
                    BadgeIcon(badge: badge, earned: true, size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: L("Neues Abzeichen: %@!", badge.title)).font(.subheadline.weight(.bold))
                        Text(verbatim: badge.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if showPoster {
                Button(action: onPoster) { Label("Reise-Poster ansehen", systemImage: "photo.artframe").frame(maxWidth: .infinity) }
                    .adaptiveButtonStyle(prominent: true)
            }
        }
        .padding(12)
        .glassSurface(RoundedRectangle(cornerRadius: 18, style: .continuous), fallback: Color(.secondarySystemBackground), shadowRadius: 4)
    }
}

// MARK: - Abzeichen

struct BadgeIcon: View {
    let badge: Badge
    let earned: Bool
    var size: CGFloat = 60

    var body: some View {
        Image(systemName: badge.symbol)
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(earned ? Color.white : Color.secondary)
            .frame(width: size, height: size)
            .background(earned ? Color(hex: badge.colorHex) : Color.secondary.opacity(0.18), in: Circle())
            .overlay(Circle().strokeBorder(earned ? Color.yellow.opacity(0.9) : .clear, lineWidth: size * 0.05))
    }
}

struct BadgesView: View {
    @State private var earned: [String: Date] = [:]
    @State private var stats = BadgeStats(trips: [], stories: 0)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 14, alignment: .top)], spacing: 20) {
                ForEach(Badge.all) { badge in
                    let date = earned[badge.id]
                    VStack(spacing: 6) {
                        BadgeIcon(badge: badge, earned: date != nil)
                        Text(verbatim: badge.title).font(.caption.weight(.bold))
                        Text(verbatim: badge.detail).font(.caption2).foregroundStyle(.secondary)
                        if let date {
                            Text(verbatim: date.formatted(date: .numeric, time: .omitted)).font(.caption2).foregroundStyle(.tint)
                        } else {
                            ProgressView(value: badge.progress(stats)).frame(width: 70)
                        }
                    }
                    .multilineTextAlignment(.center)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding()
            Text("Grundlage ist dein Fahrtenbuch. Bundesländer, Länder und Pausen zählen ab Version 0.20.0. Verdiente Abzeichen bleiben, auch wenn du Fahrten löschst.")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
        }
        .navigationTitle("Reise-Abzeichen")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            BadgeStore.evaluate()
            earned = BadgeStore.earned()
            stats = BadgeStore.stats()
        }
    }
}

// MARK: - Kinder-Ansicht

/** Straße mit Kurven von unten (Start) nach oben (Ziel). */
private struct WindingRoad: Shape {
    static func point(_ t: Double, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.midX + CGFloat(sin(t * 3 * .pi)) * rect.width * 0.34, y: rect.maxY - CGFloat(t) * rect.height)
    }

    /** Anteil der Straße, der gezeichnet wird (0…1). */
    var end = 1.0

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: Self.point(0, in: rect))
        for i in 1...120 { path.addLine(to: Self.point(Double(i) / 120 * end, in: rect)) }
        return path
    }
}

/** „Wann sind wir da?“ — eine Figur wandert zum Ziel, darunter die Restzeit in Trickfilm-Folgen. */
struct KidsSheet: View {
    @EnvironmentObject private var model: AppModel

    var body: some View { KidsView(journey: model.journey) }
}

private struct KidsView: View {
    @ObservedObject var journey: JourneyTracker
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    private static let figures = ["🦊", "🐢", "🚀", "🦄", "🚗", "🐶", "🦖", "🐧"]

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Wann sind wir da?").font(.system(.title, design: .rounded).weight(.heavy))
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title) }
                    .accessibilityLabel("Schließen")
            }
            GeometryReader { geo in
                let rect = CGRect(x: 0, y: 34, width: geo.size.width, height: max(geo.size.height - 68, 10))
                let progress = min(max(journey.progress, 0), 1)
                ZStack {
                    WindingRoad().path(in: rect).stroke(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 26, lineCap: .round, lineJoin: .round))
                    WindingRoad(end: progress).path(in: rect).stroke(Color.yellow, style: StrokeStyle(lineWidth: 26, lineCap: .round, lineJoin: .round))
                    WindingRoad().path(in: rect).stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10, 14]))
                    ForEach(1..<4, id: \.self) { quarter in
                        Text(verbatim: Double(quarter) / 4 <= progress ? "⭐️" : "☆")
                            .font(.system(size: 30))
                            .position(WindingRoad.point(Double(quarter) / 4, in: rect))
                    }
                    Text(verbatim: "🏠").font(.system(size: 42)).position(WindingRoad.point(0, in: rect))
                    Text(verbatim: "🏁").font(.system(size: 42)).position(WindingRoad.point(1, in: rect))
                    Text(verbatim: settings.kidsFigure)
                        .font(.system(size: 60))
                        .position(WindingRoad.point(progress, in: rect))
                        .animation(.easeInOut(duration: 1.5), value: progress)
                }
                .accessibilityHidden(true)
            }
            Text(verbatim: JourneyTracker.kidsAnswer(seconds: journey.remainingSeconds))
                .font(.system(.title3, design: .rounded).weight(.bold))
                .multilineTextAlignment(.center)
            Button { model.answerKids() } label: {
                Label("Vorlesen", systemImage: "speaker.wave.2.fill").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.large)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.figures, id: \.self) { figure in
                        Button { settings.kidsFigure = figure } label: {
                            Text(verbatim: figure).font(.system(size: 32)).padding(6)
                                .background(Color.white.opacity(figure == settings.kidsFigure ? 0.5 : 0), in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding()
        .background(LinearGradient(colors: [Color(hex: 0x1976D2), Color(hex: 0x2E9E5B)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }
}

// MARK: - Reise-Poster

/** Umriss der gefahrenen Strecke, eingepasst und maßstabsgerecht. */
private struct RouteOutline: Shape {
    let points: [LatLon]

    func path(in rect: CGRect) -> Path {
        guard points.count >= 2 else { return Path() }
        let scale = cos((points.map(\.latitude).reduce(0, +) / Double(points.count)) * .pi / 180)
        let xy = points.map { (x: $0.longitude * scale, y: -$0.latitude) }
        let minX = xy.map(\.x).min()!, maxX = xy.map(\.x).max()!, minY = xy.map(\.y).min()!, maxY = xy.map(\.y).max()!
        let factor = min(rect.width / CGFloat(max(maxX - minX, 1e-6)), rect.height / CGFloat(max(maxY - minY, 1e-6)))
        let dx = rect.midX - CGFloat((minX + maxX) / 2) * factor, dy = rect.midY - CGFloat((minY + maxY) / 2) * factor
        var path = Path()
        path.addLines(xy.map { CGPoint(x: CGFloat($0.x) * factor + dx, y: CGFloat($0.y) * factor + dy) })
        return path
    }
}

private struct PosterCard: View {
    let trip: Trip
    let title: String
    let points: [LatLon]
    let colors: [UInt32]

    private var regions: String? {
        guard let ids = trip.regions, !ids.isEmpty else { return nil }
        return ids.map { Region(id: $0).name }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.system(size: 34, weight: .heavy, design: .rounded)).lineLimit(2).minimumScaleFactor(0.6)
                Text(verbatim: trip.timestamp.formatted(date: .long, time: .omitted)).font(.subheadline).opacity(0.85)
            }
            ZStack {
                if points.count >= 2 {
                    RouteOutline(points: points)
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                        .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                        .padding(14)
                } else {
                    Image(systemName: "road.lanes").font(.system(size: 90, weight: .bold)).opacity(0.5)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 210)
            HStack(alignment: .top, spacing: 14) {
                fact("\(Int(((trip.drivenMeters ?? trip.distanceMeters) / 1000).rounded()).formatted()) km", L("gefahren"))
                fact(FormatUtils.formatDuration(trip.durationSeconds), L("unterwegs"))
                if let breaks = trip.breaks, breaks > 0 { fact("\(breaks)", breaks == 1 ? L("Pause gemacht") : L("Pausen")) }
                if let stories = trip.stories, stories > 0 { fact("\(stories)", stories == 1 ? L("Geschichte") : L("Geschichten")) }
            }
            if let regions { Label { Text(verbatim: regions) } icon: { Image(systemName: "map.fill") }.font(.footnote.weight(.semibold)) }
            Text(verbatim: "LumoGo").font(.caption.weight(.bold)).opacity(0.7).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(width: 340)
        .background(LinearGradient(colors: colors.map { Color(hex: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func fact(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: value).font(.system(size: 20, weight: .bold, design: .rounded))
            Text(verbatim: label).font(.caption).opacity(0.85)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

/** Poster ansehen, Titel und Farbe wählen, als Bild teilen. */
struct PosterView: View {
    let trip: Trip
    @State private var title: String
    @State private var theme = 0
    @State private var points: [LatLon] = []
    @Environment(\.displayScale) private var displayScale

    private static let themes: [[UInt32]] = [[0x0B2A6B, 0x6A35C9], [0xD84315, 0xF9A825], [0x00695C, 0x43A047], [0x263238, 0x546E7A], [0xAD1457, 0xF06292]]

    init(trip: Trip) {
        self.trip = trip
        _title = State(initialValue: YearReview.short(trip.destinationName))
    }

    private var card: PosterCard { PosterCard(trip: trip, title: title, points: points, colors: Self.themes[theme]) }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                card
                TextField("Titel", text: $title).textFieldStyle(.roundedBorder)
                HStack(spacing: 14) {
                    ForEach(Self.themes.indices, id: \.self) { index in
                        Button { theme = index } label: {
                            Circle()
                                .fill(LinearGradient(colors: Self.themes[index].map { Color(hex: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 36, height: 36)
                                .overlay(Circle().strokeBorder(Color.primary, lineWidth: index == theme ? 3 : 0))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: L("Farbe %lld", index + 1)))
                    }
                }
                Button(action: share) { Label("Als Bild teilen", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity) }
                    .adaptiveButtonStyle(prominent: true)
                Text("Das Bild zeigt den Umriss deiner Strecke mit Start und Ziel. Der Titel lässt sich ändern, falls die Adresse nicht darauf stehen soll.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 340)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Reise-Poster")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard trip.hasTrack == true else { return }
            let track = TripTrackStore.load(tripId: trip.id)
            let step = max(1, track.count / 700)
            points = track.enumerated().filter { $0.offset % step == 0 || $0.offset == track.count - 1 }.map(\.element.point)
        }
    }

    @MainActor
    private func share() {
        let renderer = ImageRenderer(content: card)
        renderer.scale = max(displayScale, 3)
        guard let image = renderer.uiImage else { return }
        ShareSheet.present(items: [image]) { _ in }
    }
}

struct PosterSheet: View {
    let trip: Trip
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PosterView(trip: trip).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
    }
}
