import SwiftUI

/** Autobahn-Leiste: die nächsten Ausfahrten und Rastanlagen mit Entfernung (unter der Navi-Anzeige). */
struct MotorwayBar: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(model.motorwayAhead) { item in
                MotorwayRow(item: item)
            }
        }
        .foregroundStyle(settings.hudText)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .glassPanel(tint: settings.hudBackground.opacity(settings.hudOpacity), cornerRadius: 16)
        .animation(.easeInOut(duration: 0.25), value: model.motorwayAhead.map(\.id))
    }
}

/** Eine Zeile: Symbol im Autobahn-Blau, Nummer wie auf dem Schild, Name, Entfernung. */
struct MotorwayRow: View {
    let item: MotorwayAheadItem
    @EnvironmentObject private var settings: AppSettings

    /** Blau der deutschen Autobahnschilder. */
    static let signBlue = Color(red: 0.0, green: 0.31, blue: 0.62)

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: item.poi.symbol)
                .font(.system(size: settings.largeHud ? 15 : 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Self.signBlue, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            if let ref = item.poi.ref {
                Text(ref)
                    .font(.system(size: settings.largeHud ? 15 : 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Self.signBlue, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.white, lineWidth: 1))
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(item.poi.title)
                    .font(.system(size: settings.largeHud ? 18 : 15, weight: item.poi.isOurExit ? .bold : .semibold))
                    .lineLimit(1)
                if item.poi.isOurExit {
                    Text("Deine Ausfahrt")
                        .font(.system(size: 11, weight: .heavy))
                        .textCase(.uppercase)
                        .opacity(0.85)
                }
            }
            Spacer(minLength: 6)
            Text(item.distanceText)
                .font(.system(size: settings.largeHud ? 18 : 15, weight: .bold))
                .monospacedDigit()
        }
        .padding(.vertical, item.poi.isOurExit ? 3 : 0)
        .padding(.horizontal, item.poi.isOurExit ? 6 : 0)
        .background(item.poi.isOurExit ? settings.hudText.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/** Gefahrenstelle voraus: Warnschild-Look (gelb, rot umrandetes Symbol) mit Entfernung. */
struct HazardPill: View {
    let hazard: HazardAhead
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: hazard.kind.symbol)
                .font(.system(size: settings.largeHud ? 17 : 15, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: 30, height: 30)
                .background(Color.white, in: Circle())
                .overlay(Circle().strokeBorder(Color(red: 0.8, green: 0.05, blue: 0.05), lineWidth: 3))
            Text(hazard.kind.label)
                .font(.system(size: settings.largeHud ? 18 : 16, weight: .bold))
            Text(hazard.distanceText)
                .font(.system(size: settings.largeHud ? 18 : 16, weight: .semibold))
                .monospacedDigit()
            if let detail = hazard.detail {
                Text(detail)
                    .font(.system(size: settings.largeHud ? 16 : 14, weight: .bold))
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.12), in: Capsule())
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .foregroundStyle(.black)
        .padding(.leading, 6)
        .padding(.trailing, 14)
        .padding(.vertical, 5)
        .background(Color(red: 1, green: 0.8, blue: 0.1), in: Capsule())
        .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
        .accessibilityElement(children: .combine)
    }
}

/** Vorschlag während der Fahrt: „Stau voraus – Umfahrung spart ≈ 12 min“ mit Übernehmen/Nein. */
struct JamDetourBanner: View {
    let offer: AppModel.JamDetourOffer
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Color(red: 0.83, green: 0.18, blue: 0.18), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text("\(offer.jamLabel) voraus")
                    .font(.system(size: settings.largeHud ? 17 : 15, weight: .bold))
                Text("Umfahrung spart ≈ \(offer.savedMinutes) min")
                    .font(.system(size: settings.largeHud ? 15 : 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Button("Nein") { model.declineJamDetour() }
                .buttonStyle(.bordered)
            Button("Übernehmen") { model.acceptJamDetour() }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.83, green: 0.18, blue: 0.18))
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassSurface(RoundedRectangle(cornerRadius: 18, style: .continuous), fallback: Color(.secondarySystemBackground), shadowRadius: 4)
    }
}

/** Falschfahrer-Warnung: groß und rot, solange die Richtung nicht stimmt. */
struct WrongWayBanner: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "minus.circle.fill").font(.system(size: 34, weight: .bold))
            VStack(alignment: .leading, spacing: 1) {
                Text("Falsche Fahrtrichtung!").font(.title3.weight(.heavy))
                Text("Vorsichtig anhalten, Warnblinker an").font(.subheadline.weight(.semibold))
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(red: 0.8, green: 0.05, blue: 0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white, lineWidth: 2))
        .shadow(radius: 5)
        .accessibilityElement(children: .combine)
    }
}

/** Kurz vor dem Ziel: Parkplätze in Laufweite. */
struct ParkingOfferBanner: View {
    let offer: AppModel.ParkingOffer
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Parken am Ziel", systemImage: "parkingsign.circle.fill").font(.headline)
                Spacer()
                Button("Nein") { model.declineParkingOffer() }.buttonStyle(.bordered)
            }
            ForEach(offer.spots.prefix(2)) { spot in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: spot.name).font(.subheadline.weight(.bold))
                        Text(verbatim: spot.detail).font(.caption).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    Button("Hinfahren") { model.acceptParkingOffer(spot) }.buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(12)
        .glassSurface(RoundedRectangle(cornerRadius: 18, style: .continuous), fallback: Color(.secondarySystemBackground), shadowRadius: 4)
    }
}

/** Stand und Pflicht-Quellenangabe des Regenradars. */
struct RainRadarPill: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "cloud.rain.fill")
            if let time = model.rainRadarTime {
                Text("Regen \(time.formatted(date: .omitted, time: .shortened)) · Quelle: Deutscher Wetterdienst")
            } else {
                Text("Regenradar lädt …")
            }
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .glassSurface(Capsule(), fallback: Color(.secondarySystemBackground), shadowRadius: 0)
    }
}

/** Hinweis im Tunnel-Modus: Position wird geschätzt. */
struct DeadReckoningPill: View {
    let inTunnel: Bool
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        Label(inTunnel ? "Tunnel – Position geschätzt" : "Kein GPS – Position geschätzt",
              systemImage: inTunnel ? "road.lanes" : "location.slash.fill")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(settings.hudText)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassSurface(Capsule(), tint: settings.hudBackground.opacity(settings.hudOpacity),
                          fallback: settings.hudBackground.opacity(settings.hudOpacity), shadowRadius: 2)
    }
}
