import SwiftUI

// Probefahrt, Rettungsgasse und Unwetterwarnungen (0.21.0).

/** Hinweise unter der Navi-Leiste: Probefahrt, Rettungsgasse, Unwetter. */
struct DriveExtrasBanners: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(spacing: 8) {
            if let demo = model.demoDrive {
                DemoDriveBar(demo: demo).transition(.move(edge: .top).combined(with: .opacity))
            }
            if model.rescueLane {
                RescueLaneBanner { model.dismissRescueLane() }.transition(.move(edge: .top).combined(with: .opacity))
            }
            if settings.weatherWarningsBanner, let ahead = model.weatherAhead {
                Button { model.openWeatherWarnings() } label: { WeatherAheadPill(ahead: ahead) }
                    .buttonStyle(.plain)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.demoDrive == nil)
        .animation(.easeInOut(duration: 0.25), value: model.rescueLane)
        .animation(.easeInOut(duration: 0.25), value: model.weatherAhead?.id)
    }
}

/** Steuerung der Probefahrt: Pause, Tempo, zur nächsten Abbiegung. */
struct DemoDriveBar: View {
    let demo: AppModel.DemoDrive
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "play.rectangle.fill").font(.system(size: 18, weight: .bold)).foregroundStyle(.purple)
            Text(verbatim: L("Probefahrt")).font(.subheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 2)
            button(demo.paused ? "play.fill" : "pause.fill", label: demo.paused ? L("Weiterfahren") : L("Pause")) { model.toggleDemoPause() }
            Button { model.cycleDemoSpeed() } label: {
                Text(verbatim: "\(demo.factor)×").font(.subheadline.weight(.bold)).monospacedDigit()
                    .frame(width: 44, height: 40).background(Color.secondary.opacity(0.18), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: L("Tempo der Probefahrt: %lldfach", demo.factor)))
            button("forward.end.fill", label: L("Zur nächsten Abbiegung")) { model.skipDemoToNextManeuver() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .glassSurface(RoundedRectangle(cornerRadius: 18, style: .continuous), fallback: Color(.secondarySystemBackground), shadowRadius: 4)
    }

    private func button(_ symbol: String, label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .bold))
                .frame(width: 44, height: 40).background(Color.secondary.opacity(0.18), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: label))
    }
}

/** „Rettungsgasse bilden“ mit kleiner Zeichnung: links nach links, alle anderen nach rechts. */
struct RescueLaneBanner: View {
    let onClose: () -> Void
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        HStack(spacing: 12) {
            RescueLaneDrawing().frame(width: 64, height: 58).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: L("Rettungsgasse bilden")).font(.system(size: settings.largeHud ? 20 : 17, weight: .heavy))
                Text(verbatim: L("Linke Spur nach links, alle anderen nach rechts")).font(.footnote.weight(.semibold)).lineLimit(2)
            }
            .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Schließen")
        }
        .foregroundStyle(.white)
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
        .background(Color(red: 0.07, green: 0.31, blue: 0.68), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
    }
}

/** Zwei Spuren von oben, dazwischen die freie Gasse mit Rettungswagen. */
private struct RescueLaneDrawing: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 8), with: .color(Color(white: 0.22)))
            func car(_ x: CGFloat, _ y: CGFloat, _ color: Color) {
                let rect = CGRect(x: x, y: y, width: w * 0.17, height: h * 0.27)
                context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(color))
                context.fill(Path(roundedRect: rect.insetBy(dx: 2, dy: h * 0.08), cornerRadius: 1), with: .color(.black.opacity(0.35)))
            }
            for y in [0.05, 0.37, 0.69] as [CGFloat] {
                car(w * 0.04, h * y, Color(white: 0.8))
                car(w * 0.79, h * y, Color(white: 0.8))
            }
            // Rettungswagen in der Gasse
            let ambulance = CGRect(x: w * 0.40, y: h * 0.42, width: w * 0.2, height: h * 0.38)
            context.fill(Path(roundedRect: ambulance, cornerRadius: 3), with: .color(.white))
            context.fill(Path(CGRect(x: ambulance.minX, y: ambulance.midY - 1.5, width: ambulance.width, height: 3)), with: .color(.red))
            context.fill(Path(CGRect(x: ambulance.minX + 2, y: ambulance.minY + 2, width: ambulance.width - 4, height: 3)), with: .color(.cyan))
            var arrow = Path()
            arrow.move(to: CGPoint(x: w * 0.5, y: h * 0.08))
            arrow.addLine(to: CGPoint(x: w * 0.41, y: h * 0.27))
            arrow.addLine(to: CGPoint(x: w * 0.59, y: h * 0.27))
            arrow.closeSubpath()
            context.fill(arrow, with: .color(.green))
        }
    }
}

// MARK: - Unwetter

/** Symbol in der Warnfarbe des DWD. */
struct WeatherWarningBadge: View {
    let kind: WeatherWarningKind
    let level: Int
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundStyle(level >= 3 ? Color.white : .black)
            .frame(width: size, height: size)
            .background(Color(hex: WeatherWarning.colorHex(level)), in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
    }
}

/** Nächstes Warngebiet in der Navigation. */
struct WeatherAheadPill: View {
    let ahead: AppModel.WeatherAhead
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        HStack(spacing: 8) {
            WeatherWarningBadge(kind: ahead.kind, level: ahead.level, size: 30)
            Text(verbatim: ahead.title).font(.system(size: settings.largeHud ? 18 : 16, weight: .bold))
            Text(verbatim: ahead.distanceText.map { L("in %@", $0) } ?? L("hier"))
                .font(.system(size: settings.largeHud ? 17 : 15, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.leading, 6)
        .padding(.trailing, 14)
        .padding(.vertical, 5)
        .glassSurface(Capsule(), fallback: Color(.secondarySystemBackground), shadowRadius: 3)
        .accessibilityElement(children: .combine)
    }
}

/** Zeile im Routen-Panel: schwerste Warnung auf der Strecke; tippen zeigt alle. */
struct RouteWarningsRow: View {
    let items: [WeatherWarningOnRoute]
    let open: () -> Void

    var body: some View {
        if let worst = items.max(by: { $0.warning.level < $1.warning.level }) {
            Button(action: open) {
                HStack(spacing: 8) {
                    WeatherWarningBadge(kind: worst.warning.kind, level: worst.warning.level)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: items.count == 1 ? worst.warning.title : L("%@ und %lld weitere", worst.warning.title, items.count - 1))
                            .font(.caption.weight(.semibold))
                        Text(verbatim: WeatherWarningText.place(worst)).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/** Alle Warnungen auf der Route mit Zeitraum und Verhaltenshinweis. */
struct WeatherWarningsSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private var items: [WeatherWarningOnRoute]? {
        guard let warnings = model.weatherOnRoute, warnings.routeId == model.lastRoute?.id else { return nil }
        return warnings.items
    }

    var body: some View {
        NavigationStack {
            List {
                if let items {
                    if items.isEmpty {
                        Label(L("Keine Warnung für die Zeit deiner Fahrt."), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    ForEach(items) { item in
                        Section { WeatherWarningRow(item: item) }
                    }
                } else {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(verbatim: L("Warnungen werden geladen (dauert bis zu einer Minute) …")).foregroundStyle(.secondary)
                    }
                }
                Section {
                } footer: {
                    Text(verbatim: L("Amtliche Warnungen für Deutschland, passend zu deiner Durchfahrtszeit. Quelle: Deutscher Wetterdienst. Ohne Gewähr."))
                }
            }
            .navigationTitle(Text(verbatim: L("Unwetter auf der Route")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct WeatherWarningRow: View {
    let item: WeatherWarningOnRoute

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                WeatherWarningBadge(kind: item.warning.kind, level: item.warning.level, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.warning.title).font(.headline)
                    Text(verbatim: WeatherWarning.levelLabel(item.warning.level)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            Label(WeatherWarningText.place(item), systemImage: "road.lanes").font(.subheadline)
            Label(WeatherWarningText.period(item.warning), systemImage: "clock").font(.subheadline)
            Text(verbatim: item.warning.text).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}
