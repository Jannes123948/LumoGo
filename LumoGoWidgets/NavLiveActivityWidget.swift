import ActivityKit
import SwiftUI
import WidgetKit

/** Navigation auf dem Sperrbildschirm und in der Dynamic Island (Live-Aktivität). */
struct NavLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NavActivityAttributes.self) { context in
            LockScreenNavView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(Color(widgetHex: context.attributes.backgroundHex).opacity(0.92))
                .activitySystemActionForegroundColor(Color(widgetHex: context.attributes.textHex))
                .widgetURL(DeepLink.open.url)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ManeuverSymbol(state: state, size: 34)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(state.arrived ? String(localized: "Da") : state.etaText).font(.headline).monospacedDigit()
                        Text("Ankunft").font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(state.arrived ? String(localized: "Angekommen") : state.distanceText)
                        .font(.title2.weight(.bold)).monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        Text(state.arrived ? context.attributes.destinationName : state.instruction)
                            .font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.center)
                        if !state.arrived {
                            HStack(spacing: 10) {
                                if let limit = state.speedLimit {
                                    IslandSpeedSign(limit: limit)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    if let progress = state.progress {
                                        ProgressView(value: progress)
                                            .tint(Brand.glow)
                                    }
                                    Text(state.remainingText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .padding(.horizontal, 6)
                        }
                    }
                }
            } compactLeading: {
                ManeuverSymbol(state: state, size: 16)
            } compactTrailing: {
                Text(state.arrived ? String(localized: "Da") : state.distanceText)
                    .font(.caption.weight(.semibold)).monospacedDigit()
                    .frame(maxWidth: 64)
            } minimal: {
                ManeuverSymbol(state: state, size: 14)
            }
            .widgetURL(DeepLink.open.url)
            .keylineTint(Brand.glow)
        }
    }
}

/** Sperrbildschirm: großer Pfeil, Distanz, Anweisung, Ankunft — Farben wie die Navi-Leisten der App. */
private struct LockScreenNavView: View {
    let attributes: NavActivityAttributes
    let state: NavActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 14) {
            ManeuverSymbol(state: state, size: 40)
                .frame(width: 54)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.arrived ? String(localized: "Angekommen") : state.distanceText)
                    .font(.system(size: 28, weight: .bold)).monospacedDigit()
                Text(state.arrived ? attributes.destinationName : state.instruction)
                    .font(.subheadline.weight(.medium)).lineLimit(2)
                if !state.arrived {
                    Text("Ankunft \(state.etaText) · \(state.remainingText)")
                        .font(.caption).opacity(0.8)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color(widgetHex: attributes.textHex))
        .padding(16)
    }
}

private struct ManeuverSymbol: View {
    let state: NavActivityAttributes.ContentState
    let size: CGFloat

    var body: some View {
        Image(systemName: state.arrived ? "flag.checkered" : state.symbolName)
            .font(.system(size: size, weight: .bold))
            .rotationEffect(.degrees(state.arrived ? 0 : state.symbolRotation))
            // Kreisverkehr: Nummer der Ausfahrt klein daneben.
            .overlay(alignment: .bottomTrailing) {
                if !state.arrived, let exit = state.roundaboutExit, size >= 20 {
                    Text(verbatim: "\(exit)")
                        .font(.system(size: size * 0.38, weight: .heavy))
                        .padding(.horizontal, 3)
                        .background(Brand.glow, in: Capsule())
                        .foregroundStyle(.black)
                        .offset(x: size * 0.2, y: size * 0.1)
                }
            }
    }
}

/** Kleines Tempolimit-Schild für die aufgezogene Dynamic Island. */
private struct IslandSpeedSign: View {
    let limit: Int

    var body: some View {
        Text(verbatim: "\(limit)")
            .font(.system(size: limit >= 100 ? 11 : 13, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: 30, height: 30)
            .background(Circle().fill(.white))
            .overlay(Circle().strokeBorder(.red, lineWidth: 3.5))
    }
}
