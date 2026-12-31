import SwiftUI

/** Navigations-HUD oben: Manöverpfeil, Distanz, Anweisung, Fahrstreifen. Farben aus Design & Farben. */
struct NavHudView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                ManeuverIcon(icon: model.hud.icon, size: settings.largeHud ? 58 : 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.hud.distanceText)
                        .font(.system(size: settings.largeHud ? 40 : 30, weight: .bold))
                    Text(model.hud.instruction)
                        .font(.system(size: settings.largeHud ? 22 : 17, weight: .medium))
                        .lineLimit(3)
                }
                Spacer(minLength: 0)
            }
            if let junction = model.junction {
                // Kreuzungsansicht: große Fahrstreifen + Balken bis zum Manöver.
                if !junction.lanes.isEmpty {
                    LaneStrip(lanes: junction.lanes, size: settings.largeHud ? 40 : 34, highlight: settings.hudText)
                        .frame(maxWidth: .infinity)
                }
                JunctionProgressBar(progress: junction.progress, color: settings.hudText)
            } else if !model.hud.lanes.isEmpty {
                LaneStrip(lanes: model.hud.lanes, size: 22, highlight: nil)
                    .frame(maxWidth: .infinity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.junction?.stepIndex)
        .foregroundStyle(settings.hudText)
        .padding(16)
        .glassPanel(tint: settings.hudBackground.opacity(settings.hudOpacity))
    }
}

/** Balken der Kreuzungsansicht: füllt sich bis zum Manöver. */
struct JunctionProgressBar: View {
    let progress: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.22))
                Capsule().fill(color).frame(width: max(6, geo.size.width * progress))
            }
        }
        .frame(height: 6)
        .animation(.linear(duration: 0.9), value: progress)
    }
}

/** Fahrstreifen-Pfeile; mit [highlight] als Kästchen je Spur (Kreuzungsansicht), passende hervorgehoben. */
struct LaneStrip: View {
    let lanes: [OsrmLane]
    let size: CGFloat
    let highlight: Color?

    var body: some View {
        HStack(spacing: highlight == nil ? 6 : 4) {
            ForEach(Array(lanes.enumerated()), id: \.offset) { _, lane in
                let indication = lane.indications.first.flatMap { $0 == "none" ? nil : $0 } ?? "straight"
                let icon = ManeuverIcon(icon: ManeuverIconResolver.resolve(type: "turn", modifier: indication), size: size)
                    .opacity(lane.valid ? 1 : 0.3)
                if let highlight {
                    // Ab iOS 26 Kästchen aus Liquid Glass, sonst (oder abgeschaltet) schlichte Farbflächen.
                    let fill = highlight.opacity(lane.valid ? 0.22 : 0.06)
                    icon
                        .padding(.horizontal, 2)
                        .glassSurface(RoundedRectangle(cornerRadius: 8, style: .continuous),
                                      tint: fill, fallback: fill, shadowRadius: 0)
                } else {
                    icon
                }
            }
        }
    }
}

struct ManeuverIcon: View {
    let icon: ManeuverIconResolver.Icon
    let size: CGFloat

    var body: some View {
        if let angle = icon.roundaboutAngle {
            RoundaboutGlyph(angle: angle, exit: icon.roundaboutExit)
                .frame(width: size * 1.25, height: size * 1.25)
        } else {
            Image(systemName: icon.symbolName)
                .font(.system(size: size, weight: .bold))
                .frame(width: size * 1.25, height: size * 1.25)
                .rotationEffect(.degrees(icon.rotationDegrees))
                .scaleEffect(x: icon.mirrored ? -1 : 1, y: 1)
        }
    }
}

/**
 * Kreisverkehr-Symbol wie ein Verkehrszeichen-Piktogramm: blasser Ring, Einfahrt von unten, der zu
 * fahrende Bogen (gegen den Uhrzeigersinn, Rechtsverkehr) kräftig bis zur Ausfahrt mit Pfeilspitze,
 * Nummer der Ausfahrt in der Mitte. Statt des SF-Symbols, das nicht nach Kreisverkehr aussah.
 */
struct RoundaboutGlyph: View {
    let angle: Double
    let exit: Int?

    struct Paths {
        let ring: Path
        let route: Path
        let head: Path
        let lineWidth: CGFloat
        let ringWidth: CGFloat
        let radius: CGFloat
    }

    /** Punkt auf dem Kreis um `center` mit Radius `r`, Winkel im Uhrzeigersinn ab oben. */
    private static func point(_ center: CGPoint, _ r: CGFloat, _ degrees: Double) -> CGPoint {
        let a = degrees * .pi / 180
        return CGPoint(x: center.x + r * CGFloat(sin(a)), y: center.y - r * CGFloat(cos(a)))
    }

    static func paths(in rect: CGRect, angle: Double) -> Paths {
        let s = min(rect.width, rect.height)
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = s * 0.24
        let outer = s * 0.43
        let exitAngle = min(max(angle, -170), 150)

        let ring = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))

        var route = Path()
        route.move(to: point(c, s * 0.5, 180))
        route.addLine(to: point(c, r, 180))
        // Von unten (180°) gegen den Uhrzeigersinn über rechts nach oben/links bis zur Ausfahrt.
        let steps = max(Int((180 - exitAngle) / 6), 1)
        for i in 1...steps {
            route.addLine(to: point(c, r, 180 - (180 - exitAngle) * Double(i) / Double(steps)))
        }
        let tip = point(c, outer, exitAngle)
        let neck = point(c, outer - s * 0.1, exitAngle)
        route.addLine(to: neck)

        // Pfeilspitze nach außen.
        let a = exitAngle * .pi / 180
        let dir = CGVector(dx: sin(a), dy: -cos(a))
        let normal = CGVector(dx: -dir.dy, dy: dir.dx)
        let half = s * 0.12
        var head = Path()
        head.move(to: tip)
        head.addLine(to: CGPoint(x: neck.x + normal.dx * half - dir.dx * s * 0.02, y: neck.y + normal.dy * half - dir.dy * s * 0.02))
        head.addLine(to: CGPoint(x: neck.x - normal.dx * half - dir.dx * s * 0.02, y: neck.y - normal.dy * half - dir.dy * s * 0.02))
        head.closeSubpath()

        return Paths(ring: ring, route: route, head: head, lineWidth: s * 0.1, ringWidth: s * 0.07, radius: r)
    }

    var body: some View {
        GeometryReader { geo in
            let p = Self.paths(in: CGRect(origin: .zero, size: geo.size), angle: angle)
            ZStack {
                p.ring.stroke(style: StrokeStyle(lineWidth: p.ringWidth)).opacity(0.35)
                p.route.stroke(style: StrokeStyle(lineWidth: p.lineWidth, lineCap: .round, lineJoin: .round))
                p.head.fill()
                if let exit {
                    Text(verbatim: "\(exit)")
                        .font(.system(size: p.radius * 1.05, weight: .heavy, design: .rounded))
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .frame(width: p.radius * 1.5)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/** Untere Leiste während der Navigation: Ankunftszeit, Restdistanz/-zeit, Beenden. */
struct NavBottomBar: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    /** So breit ist „Ankunft“ in der jeweiligen Schrift (wächst mit der Schriftgröße des iPhones). */
    @ScaledMetric(relativeTo: .title3) private var wordWidth: CGFloat = 78
    @ScaledMetric(relativeTo: .title2) private var largeWordWidth: CGFloat = 88
    private let onMusic: () -> Void
    private let onWeather: () -> Void

    init(onMusic: @escaping () -> Void, onWeather: @escaping () -> Void) {
        self.onMusic = onMusic
        self.onWeather = onWeather
    }

    var body: some View {
        VStack(spacing: 0) {
            // Neues Widget-Design: Musikzeile oben in der Leiste, Wetter links neben der Ankunft.
            if settings.barWidgets, settings.musicButton, settings.barMusicShown { BarMusicRow(onOpen: onMusic) }
            HStack(spacing: 8) {
                if settings.barWidgets, settings.weatherButton, settings.barWeatherShown { BarWeather(onOpen: onWeather) }
                // Wenig Breite (Querformat: schmale Spalte links): „Beenden“ nur als ✕ und Texte einzeilig —
                // sonst wurden die Wörter mitten im Wort umbrochen (Nutzermeldung).
                ViewThatFits(in: .horizontal) {
                    row(compact: false)
                    row(compact: true)
                }
            }
        }
        .foregroundStyle(settings.hudText)
        .padding(16)
        .glassPanel(tint: settings.hudBackground.opacity(settings.hudOpacity))
    }

    private func row(compact: Bool) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Ankunft \(model.hud.etaText)").font(settings.largeHud ? .title2.weight(.bold) : .title3.weight(.bold))
                Text(model.hud.summaryText).font(settings.largeHud ? .headline : .subheadline)
            }
            .lineLimit(compact ? 1 : 2)
            .minimumScaleFactor(0.6)
            // Wunschbreite = längstes Wort: passt das nicht neben die Knöpfe, nimmt ViewThatFits die kompakte Zeile.
            .frame(idealWidth: settings.largeHud ? largeWordWidth : wordWidth, maxWidth: .infinity, alignment: .leading)
            Button {
                model.openAlongRoute()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.headline)
                    .frame(width: 42, height: 42)
                    .background(settings.hudText.opacity(0.18), in: Circle())
            }
            .accessibilityLabel("Auf der Route suchen")
            Button {
                model.shareEta()
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.headline)
                    .frame(width: 42, height: 42)
                    .background(settings.hudText.opacity(0.18), in: Circle())
            }
            .accessibilityLabel("Ankunftszeit teilen")
            Button(role: .destructive) {
                model.endNavigationByUser()
            } label: {
                if compact {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .frame(width: 42, height: 42)
                        .background(Color.red, in: Circle())
                        .foregroundStyle(.white)
                } else {
                    Label("Beenden", systemImage: "xmark")
                        .font(.headline)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.red, in: Capsule())
                        .foregroundStyle(.white)
                }
            }
            .accessibilityLabel("Beenden")
        }
    }
}

/** Hinweis, wenn sich die geteilte Ankunftszeit um mehr als 5 Minuten verschoben hat. */
struct EtaShiftBanner: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    let newEta: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.badge.exclamationmark")
            Text("Ankunft jetzt \(newEta)").font(.subheadline.weight(.semibold))
            Spacer(minLength: 4)
            Button("Neu teilen") { model.shareEta() }
                .font(.subheadline.weight(.bold))
            Button {
                model.dismissEtaShift()
            } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold))
            }
            .accessibilityLabel("Hinweis schließen")
        }
        .foregroundStyle(settings.hudText)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassPanel(tint: settings.hudBackground.opacity(settings.hudOpacity), cornerRadius: 14)
    }
}

/** Tempolimit-Schild + aktuelle Geschwindigkeit (unten links während der Navigation). */
struct SpeedIndicator: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    /** Schild und Tempo nebeneinander (Querformat: wenig Höhe). */
    var sideBySide = false

    var body: some View {
        let layout = sideBySide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
        layout {
            if settings.showSpeedLimit, let limit = model.speedLimit {
                SpeedLimitSign(limit: limit)
                    .transition(.scale.combined(with: .opacity))
                    // Falsches Limit? Antippen → in Ruhe korrigieren (OpenStreetMap).
                    .onTapGesture { if settings.osmSpeedFix { model.speedSignTapped() } }
            }
            if settings.showCurrentSpeed, let kmh = model.speedKmh {
                VStack(spacing: -2) {
                    Text("\(kmh)").font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("km/h").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(model.isSpeeding ? Color(hex: HexColor.contrastText(on: settings.speedingHex)) : .primary)
                .frame(width: 60, height: 54)
                .glassSurface(RoundedRectangle(cornerRadius: 14, style: .continuous),
                              tint: model.isSpeeding ? Color(hex: settings.speedingHex).opacity(0.85) : nil,
                              fallback: model.isSpeeding ? AnyShapeStyle(Color(hex: settings.speedingHex)) : AnyShapeStyle(Color(.secondarySystemBackground)))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.speedLimit)
        .animation(.easeInOut(duration: 0.2), value: model.isSpeeding)
    }
}

/** Verkehrszeichen: rot umrandetes Limit bzw. „Ende aller Streckenverbote“ bei unbegrenzt. */
struct SpeedLimitSign: View {
    let limit: SpeedLimit
    var size: CGFloat = 60
    @AppStorage(ColorKeys.speedSign) private var ringHex = Int(ColorKeys.defaultSpeedSign)

    var body: some View {
        ZStack {
            Circle().fill(.white)
            switch limit {
            case .kmh(let value):
                Circle().strokeBorder(Color(hex: UInt32(max(ringHex, 0))), lineWidth: size * 0.12)
                Text("\(value)")
                    .font(.system(size: size * (value >= 100 ? 0.34 : 0.4), weight: .bold, design: .rounded))
                    .foregroundStyle(.black)
            case .unlimited:
                Circle().strokeBorder(Color.gray.opacity(0.6), lineWidth: 1.5)
                // Schräge Striche von rechts oben nach links unten.
                ForEach(-2..<3) { i in
                    Rectangle()
                        .fill(Color.black.opacity(0.75))
                        .frame(width: size * 0.9, height: 2.2)
                        .offset(y: CGFloat(i) * size * 0.08)
                        .rotationEffect(.degrees(-45))
                }
                .clipShape(Circle())
            }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
        .accessibilityLabel(limit.kmhValue.map { "Tempolimit \($0)" } ?? "Kein Tempolimit")
    }
}

/** Name der aktuellen Straße unten mittig (wie bei Google Maps). */
struct RoadNamePill: View {
    let name: String
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Text(name)
            .font(.system(size: settings.largeHud ? 20 : 17, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(settings.hudText)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .glassSurface(Capsule(), tint: settings.hudBackground.opacity(settings.hudOpacity),
                          fallback: settings.hudBackground.opacity(settings.hudOpacity), shadowRadius: 4)
            .animation(.easeInOut(duration: 0.2), value: name)
    }
}
