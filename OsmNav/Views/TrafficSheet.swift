import SwiftUI

/** Verkehrslage im Routen-Panel: Anzahl der Meldungen auf der Route + Verzögerung; antippen = Liste. */
struct RouteTrafficRow: View {
    let traffic: RouteTraffic
    let onOpen: () -> Void

    private var flowCount: Int { traffic.onRoute.filter { $0.event.kind.isTrafficFlow }.count }
    private var closureCount: Int { traffic.onRoute.filter { $0.event.kind.isClosure }.count }
    private var roadworksCount: Int { traffic.onRoute.filter { $0.event.kind == .roadworks }.count }
    private var hasFullClosure: Bool { traffic.onRoute.contains { $0.event.kind == .closure } }

    private var summary: String {
        var parts: [String] = []
        if flowCount > 0 { parts.append(String(localized: "Staus: \(flowCount)")) }
        if closureCount > 0 { parts.append(String(localized: "Sperrungen: \(closureCount)")) }
        if roadworksCount > 0 { parts.append(String(localized: "Baustellen: \(roadworksCount)")) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                Image(systemName: traffic.onRoute.isEmpty ? "checkmark.circle.fill" : (hasFullClosure ? "nosign" : "car.2.fill"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(traffic.onRoute.isEmpty ? Color.green : (flowCount > 0 || hasFullClosure ? Color.red : Color.orange), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    if traffic.onRoute.isEmpty {
                        Text("Autobahn frei – keine Meldungen").font(.caption.weight(.semibold))
                    } else {
                        Text(summary).font(.caption.weight(.semibold))
                    }
                    if hasFullClosure {
                        Text("Vollsperrung auf der Route").font(.caption2.weight(.semibold)).foregroundStyle(.red)
                    } else if traffic.totalDelayMinutes > 0 {
                        Text("Etwa +\(traffic.totalDelayMinutes) min durch Staus").font(.caption2).foregroundStyle(.red)
                    } else {
                        Text("Verkehrslage Autobahn · \(traffic.loadedAt.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .foregroundStyle(.primary)
    }
}

/** Verkehrsmeldungen auf der Route (Autobahn GmbH), nach Strecke sortiert. */
struct TrafficSheet: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let traffic = model.routeTraffic {
                    if settings.trafficDetour, !model.closuresOnRoute.isEmpty {
                        Section {
                            Button {
                                model.detourClosures()
                                dismiss()
                            } label: {
                                Label("Sperrung umfahren", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                                    .font(.body.weight(.semibold))
                            }
                        } footer: {
                            Text("Berechnet die Route neu, sodass sie die gesperrten Abschnitte meidet. Dafür wird der Streckenverlauf von Valhalla (FOSSGIS) genutzt.")
                        }
                    }
                    if traffic.onRoute.isEmpty {
                        Section {
                            Label("Keine Meldungen auf den Autobahnen deiner Route.", systemImage: "checkmark.circle")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Section {
                            ForEach(traffic.onRoute) { item in
                                TrafficRow(item: item)
                            }
                        } header: {
                            Text("Auf deiner Route")
                        } footer: {
                            Text("Stand \(traffic.loadedAt.formatted(date: .omitted, time: .shortened)) · Daten: Autobahn GmbH des Bundes. Antippen zeigt die ganze Meldung.")
                        }
                    }
                } else {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Verkehrslage wird geladen …")
                        }
                    }
                }
            }
            .navigationTitle("Verkehrslage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
    }
}

private struct TrafficRow: View {
    let item: TrafficOnRoute
    @State private var expanded = false

    var body: some View {
        Button { expanded.toggle() } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: item.event.kind.symbol)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Color(hex: item.event.kind.colorHex), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.event.kind.label).font(.subheadline.weight(.semibold))
                        Spacer(minLength: 6)
                        Text("km \(Int((item.along / 1000).rounded()))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Text(item.event.title).font(.caption)
                    if let detail = item.event.shortDetail {
                        Text(detail).font(.caption.weight(.semibold)).foregroundStyle(.red)
                    }
                    if expanded {
                        Text(item.event.fullText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .foregroundStyle(.primary)
    }
}
