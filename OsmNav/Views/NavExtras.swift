import SwiftUI

/**
 * Links über dem Tempo: auf der Autobahn je Rastanlage eine Bank, sonst eine Zapfsäule für die nächste
 * Tankstelle — nur das kleine Schild und darunter die Entfernung, ohne Hintergrund-Balken (Nutzerwunsch).
 * Das Nächste steht unten am Tempo, im Querformat links.
 */
struct RestStopSigns: View {
    let stops: [RestStopAhead]
    var horizontal = false
    @EnvironmentObject private var settings: AppSettings

    static let spacing: CGFloat = 8
    static func itemHeight(large: Bool) -> CGFloat { large ? 60 : 52 }

    var body: some View {
        if horizontal {
            HStack(spacing: Self.spacing) { ForEach(stops, id: \.id) { sign($0) } }
        } else {
            VStack(spacing: Self.spacing) { ForEach(stops.reversed(), id: \.id) { sign($0) } }
        }
    }

    private func sign(_ stop: RestStopAhead) -> some View {
        let large = settings.largeHud
        let side: CGFloat = large ? 38 : 34
        return VStack(spacing: 2) {
            Group {
                switch stop.kind {
                case .rest: BenchShape().fill(.white).frame(width: side * 0.66, height: side * 0.66)
                case .fuel: Image(systemName: "fuelpump.fill").font(.system(size: side * 0.5, weight: .bold)).foregroundStyle(.white)
                }
            }
            .frame(width: side, height: side)
            .background(MotorwayRow.signBlue, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            // Heller bzw. dunkler Rand statt Hintergrund, damit die Zahl auf der Karte lesbar bleibt.
            Text(stop.distanceText)
                .font(.system(size: large ? 15 : 13, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .shadow(color: Color(.systemBackground), radius: 1)
                .shadow(color: Color(.systemBackground), radius: 1)
                .shadow(color: Color(.systemBackground), radius: 2)
                .fixedSize()
                .frame(height: large ? 20 : 16)
        }
        .frame(minWidth: horizontal ? 44 : 60)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stop.title), \(stop.distanceText)")
    }
}

/** Parkbank von vorn (dafür gibt es kein passendes SF-Symbol): zwei Lehnenbretter, Sitz, Beine. */
struct BenchShape: Shape {
    /** x, y, Breite, Höhe in Anteilen der Kantenlänge; gleich in der iOS-12-Kopie. */
    private static let bars: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (0.06, 0.14, 0.88, 0.15), (0.06, 0.35, 0.88, 0.15), (0, 0.58, 1, 0.14),
        (0.17, 0.14, 0.09, 0.5), (0.74, 0.14, 0.09, 0.5), (0.1, 0.65, 0.1, 0.25), (0.8, 0.65, 0.1, 0.25),
    ]

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let x = rect.midX - side / 2, y = rect.midY - side / 2
        var path = Path()
        for bar in Self.bars {
            path.addRoundedRect(in: CGRect(x: x + bar.0 * side, y: y + bar.1 * side, width: bar.2 * side, height: bar.3 * side),
                                cornerSize: CGSize(width: side * 0.04, height: side * 0.04))
        }
        return path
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

/** Wetter in der Navi-Leiste (Neues Widget-Design): Symbol, darunter die Temperatur; Tippen öffnet das Wetter-Blatt. */
struct BarWeather: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var loader = WeatherPillLoader()
    let onOpen: () -> Void
    private static let minute = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some View {
        let now = loader.weather?.now
        Button(action: onOpen) {
            VStack(spacing: 2) {
                Image(systemName: WeatherCode.symbol(now?.weatherCode ?? 3))
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 23, weight: .semibold))
                    .frame(height: 26)
                    // Noch kein Wetter geladen: blasse Wolke und „–“.
                    .opacity(now == nil ? 0.5 : 1)
                Text(verbatim: now.map { "\(Int($0.temperature.rounded()))°" } ?? "–")
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(settings.hudText)
            .frame(width: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: now.map { "\(L("Wetter")), \(Int($0.temperature.rounded()))°, \(WeatherCode.text($0.weatherCode))" } ?? L("Wetter")))
        .onAppear { loader.load(model.currentPosition) }
        .onReceive(Self.minute) { _ in loader.load(model.currentPosition) }
    }
}

/** Wetter für Pille und Navi-Leiste: beim Einblenden und danach höchstens alle 10 Minuten (nach Fehler alle 30 s). */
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
