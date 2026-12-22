import SwiftUI

/**
 * Rastanlagen voraus (unten rechts, nur auf der Autobahn): je Anlage die Symbole wie auf dem blauen
 * Schild (Tanken, Laden, Essen, Café, WC, Parken), darunter Entfernung und Name; die nächste oben.
 */
struct RestStopPanel: View {
    let stops: [RestStopAhead]
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(stops, id: \.id) { stop in
                card(stop)
            }
        }
    }

    private func card(_ stop: RestStopAhead) -> some View {
        let large = settings.largeHud
        let side: CGFloat = large ? 26 : 22
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                ForEach(Array(stop.symbols.prefix(5)), id: \.self) { name in
                    Image(systemName: name)
                        .font(.system(size: side * 0.58, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: side, height: side)
                        .background(MotorwayRow.signBlue, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(stop.distanceText)
                    .font(.system(size: large ? 18 : 15, weight: .bold))
                    .monospacedDigit()
                    .fixedSize()
                Text(stop.title)
                    .font(.system(size: large ? 14 : 12, weight: .semibold))
                    .opacity(0.85)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(settings.hudText)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: large ? 220 : 180, alignment: .leading)
        .glassPanel(tint: settings.hudBackground.opacity(settings.hudOpacity), cornerRadius: 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stop.title), \(stop.distanceText)")
    }
}

/** Hinweis bei tief stehender Sonne in Fahrtrichtung. */
struct SunGlarePill: View {
    var body: some View {
        Label("Tief stehende Sonne – Blendgefahr", systemImage: "sun.max.fill")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color(red: 1, green: 0.72, blue: 0.2), in: Capsule())
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
    }
}

/**
 * Wetter-Pille unter der Navigationsleiste (wie der Mini-Player bei Musik): Wetter jetzt, dazu die nächste
 * Info — Regen auf der Strecke bzw. Wetter am Ziel, sonst in einer Stunde. Der Wetter-Knopf blendet sie ein
 * und aus; Tippen öffnet das große Wetter-Blatt.
 */
struct WeatherPill: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var loader = WeatherPillLoader()
    let onOpen: () -> Void
    private static let minute = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var detail: String? {
        let route = model.routeWeather
        if let wet = route?.firstWet, wet.alongMeters > 500 {
            return L("Regen ab %@ (km %lld)", Fmt.time(wet.time), Int((wet.alongMeters / 1000).rounded()))
        }
        if let destination = route?.destination, (route?.points.count ?? 0) > 1 {
            return L("Am Ziel %lld° · %@", Int(destination.temperature.rounded()), WeatherCode.text(destination.weatherCode))
        }
        if let next = loader.weather?.inOneHour {
            return L("In 1 Std. %lld° · %@", Int(next.temperature.rounded()), WeatherCode.text(next.weatherCode))
        }
        return nil
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                WeatherBadge(code: loader.weather?.now.weatherCode ?? 3, size: 38)
                VStack(alignment: .leading, spacing: 0) {
                    Group {
                        if let now = loader.weather?.now {
                            Text(verbatim: "\(Int(now.temperature.rounded()))° · \(WeatherCode.text(now.weatherCode))")
                        } else if loader.failed {
                            Text("Wetter nicht verfügbar")
                        } else {
                            Text("Wetter wird geladen …")
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    Text(loader.weather == nil ? L("Tippen für Details") : (detail ?? ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, 7)
            .padding(.trailing, 16)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .glassSurface(Capsule(), fallback: Color(.secondarySystemBackground), shadowRadius: 6)
        }
        .buttonStyle(.plain)
        .onAppear { loader.load(model.currentPosition) }
        .onReceive(Self.minute) { _ in loader.load(model.currentPosition) }
    }
}

/** Wetter für die Pille: beim Einblenden und danach höchstens alle 10 Minuten (nach Fehler alle 30 s). */
@MainActor
private final class WeatherPillLoader: ObservableObject {
    @Published var weather: (now: RouteWeatherPoint, inOneHour: RouteWeatherPoint)?
    @Published var failed = false
    private var loading = false
    private var loadedAt = Date.distantPast

    func load(_ position: LatLon?) {
        guard !loading, Date().timeIntervalSince(loadedAt) > (failed ? 30 : 600), let position else { return }
        loading = true
        Task {
            do {
                weather = try await WeatherClient.here(position)
                failed = false
            } catch {
                failed = weather == nil
            }
            loading = false
            loadedAt = Date()
        }
    }
}
