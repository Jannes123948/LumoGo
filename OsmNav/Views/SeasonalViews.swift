import SwiftUI

/** Flocken & Co. (CAEmitterLayer) als SwiftUI-Ansicht; `compact` = kleine Fläche wie das Banner. */
struct SeasonalOverlay: UIViewRepresentable {
    let season: Season?
    var compact = false

    func makeUIView(context: Context) -> SeasonalEffectView { SeasonalEffectView(compact: compact) }

    func updateUIView(_ view: SeasonalEffectView, context: Context) { view.set(season) }
}

/** Figur der Jahreszeit, die mit den Bewegungen des iPhones wackelt. */
struct SeasonalMascot: UIViewRepresentable {
    let season: Season
    var fontSize: CGFloat = 30

    func makeUIView(context: Context) -> SeasonalMascotView {
        let view = SeasonalMascotView(fontSize: fontSize)
        view.setContentHuggingPriority(.required, for: .horizontal)
        view.setContentHuggingPriority(.required, for: .vertical)
        return view
    }

    func updateUIView(_ view: SeasonalMascotView, context: Context) {
        if view.mascot != season.mascot {
            view.mascot = season.mascot
            view.invalidateIntrinsicContentSize()
        }
    }
}

/** Schneehaube unten am Logo: weiche Wellen, die über den Rand hängen. */
struct SnowDrift: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let top = rect.minY + rect.height * 0.35
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: top + rect.height * 0.15))
        let bumps = 4
        let width = rect.width / CGFloat(bumps)
        for i in 0..<bumps {
            let x0 = rect.minX + CGFloat(i) * width
            let peak = top - (i % 2 == 0 ? rect.height * 0.25 : rect.height * 0.05)
            path.addQuadCurve(to: CGPoint(x: x0 + width, y: top + rect.height * (i % 2 == 0 ? 0.08 : 0.18)),
                              control: CGPoint(x: x0 + width / 2, y: peak))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/** Jahreszeiten-Schmuck fürs App-Symbol: verschneit im Winter, sonst ein kleines Abzeichen. */
struct SeasonalLogoDecoration: View {
    let season: Season
    let size: CGFloat

    var body: some View {
        ZStack {
            if season.snowy {
                SnowDrift()
                    .fill(LinearGradient(colors: [.white, Color(hex: 0xDCEBFF)], startPoint: .top, endPoint: .bottom))
                    .frame(width: size, height: size * 0.32)
                    .shadow(color: .black.opacity(0.15), radius: 1, y: -1)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
            }
            if season != .winter {
                Text(verbatim: season == .christmas ? "🎄" : season.mascot)
                    .font(.system(size: size * 0.3))
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .offset(x: size * 0.08, y: size * 0.06)
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }
}

/** „Über LumoGo“: Logo, Version, wer die App macht. */
struct AboutView: View {
    @EnvironmentObject private var settings: AppSettings

    private var version: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
    }

    private var season: Season? { settings.seasonalDecor ? Season.current() : nil }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    AppIconBadge(size: 110, season: settings.seasonalLogo ? season : nil)
                        .padding(.top, 8)
                    Text("LumoGo").font(.largeTitle.weight(.bold))
                    Text(verbatim: L("Version %@", version)).font(.subheadline).foregroundStyle(.secondary)
                    Text(verbatim: "„\(AppInfo.codename)“").font(.headline).foregroundStyle(.tint)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background {
                    if settings.seasonalParticles, let season {
                        SeasonalOverlay(season: season, compact: true)
                    }
                }
                .listRowBackground(Color.clear)
            }
            Section {
                Label("Danke, dass du LumoGo verwendest – das hilft mir sehr!", systemImage: "heart.fill")
                    .font(.headline)
                    .foregroundStyle(.pink)
                Text("LumoGo ist ein privates Hobbyprojekt von Jannes Lars Horst – kostenlos, ohne Werbung und ohne Konto. Im Mittelpunkt steht eine Navi-App, die Spaß macht und einfach funktioniert.")
            }
            Section {
                HStack {
                    Label("Design & Tests", systemImage: "paintbrush.pointed.fill")
                    Spacer()
                    Text(verbatim: "Jannes Lars Horst").foregroundStyle(.secondary)
                }
                HStack {
                    Label("Programmierung", systemImage: "chevron.left.forwardslash.chevron.right")
                    Spacer()
                    Text(verbatim: "Claude (Anthropic)").foregroundStyle(.secondary)
                }
            } header: {
                Text("Team")
            } footer: {
                Text("Der Code entsteht im Gespräch mit Claude, einer KI von Anthropic: Jannes wünscht sich Funktionen, testet und gibt die Richtung vor, Claude schreibt den Code.")
            }
            Section {
                Text("Kartendaten © OpenStreetMap-Mitwirkende (ODbL) · Kacheln: OpenFreeMap © OpenMapTiles · Routing: OSRM · Meiden: © openrouteservice.org by HeiGIT, Valhalla (FOSSGIS) · Suche: Photon, Nominatim, Overpass · Höhen: Open-Elevation · Wetter: Weather data by Open-Meteo.com (CC BY 4.0) · Regenradar: Deutscher Wetterdienst (CC BY 4.0) · Spritpreise: Tankerkönig / MTS-K (CC BY 4.0) · Verkehr: Autobahn GmbH des Bundes")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("Reiseführer: Texte aus Wikipedia (CC BY-SA 4.0, gekürzt), Zuordnung über Wikidata (CC0)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Daten")
            }
            Section {
                Text(verbatim: Licenses.text)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Lizenzen")
            }
        }
        .navigationTitle("Über LumoGo")
        .navigationBarTitleDisplayMode(.inline)
    }
}
