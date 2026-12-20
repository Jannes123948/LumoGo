import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/**
 * Head-up-Anzeige: schwarzer Bildschirm mit großem Pfeil, Entfernung, Anweisung und Tempo. Nachts
 * flach aufs Armaturenbrett gelegt (Oberkante zur Scheibe) spiegelt sie sich in der Windschutzscheibe —
 * „gespiegelt“ dreht den Inhalt oben/unten, damit das Spiegelbild richtig herum lesbar ist.
 * Antippen zeigt die Knöpfe (Spiegeln, Schließen); sie verschwinden nach 4 s wieder.
 *
 * Als **Ruhe-Bildschirm** (`.rest`, wie die Vollbild-Navi von Apple Karten): erscheint nach einigen Sekunden
 * ohne Tippen bzw. nach dem Entsperren, nie gespiegelt, weiße Schrift, gedimmt; vor dem nächsten Manöver
 * (< 400 m) oder einer Warnung wieder hell. Ein Tippen irgendwo bringt die Karte zurück.
 */
struct HeadUpView: View {
    enum Style { case headUp, rest }

    let style: Style
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var controlsShown = true
    @State private var hideTask: Task<Void, Never>?
    @State private var savedBrightness: CGFloat?
    @State private var isBright: Bool?

    private static let green = Color(red: 0.3, green: 1, blue: 0.45)
    private static let amber = Color(red: 1, green: 0.75, blue: 0.1)
    private static let red = Color(red: 1, green: 0.3, blue: 0.3)

    private var warning: String? {
        if let hazard = model.hazardAhead { return "\(hazard.kind.label) \(hazard.distanceText)" + (hazard.detail.map { " · \($0)" } ?? "") }
        if model.sunGlare { return L("Tief stehende Sonne") }
        return nil
    }

    private var mirrored: Bool { style == .headUp && settings.headUpMirror }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 500
            ZStack {
                Color.black.ignoresSafeArea()
                content(compact: compact)
                    .padding(20)
                    .scaleEffect(x: 1, y: mirrored ? -1 : 1)
                if controlsShown { controls.transition(.opacity) }
            }
            .contentShape(Rectangle())
            .onTapGesture { tapped() }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .animation(.easeInOut(duration: 0.25), value: controlsShown)
        .onAppear {
            applyBrightness()
            UIApplication.shared.isIdleTimerDisabled = true
            showControls()
        }
        .onDisappear {
            restoreBrightness()
            hideTask?.cancel()
            UIApplication.shared.isIdleTimerDisabled = model.navigationActive && settings.keepScreenOn
        }
        // Helligkeit gilt systemweit: beim Verlassen der App zurückstellen, beim Zurückkommen neu setzen.
        .onChange(of: scenePhase) { phase in
            if phase == .active { applyBrightness() } else { restoreBrightness() }
        }
        // Navigation beendet (Ziel erreicht, Siri …) → Anzeige schließen.
        .onChange(of: model.navigationActive) { active in
            if !active { dismiss() }
        }
        .onChange(of: model.hud.distanceMeters) { _ in updateRestBrightness() }
        .onChange(of: warning) { _ in updateRestBrightness() }
    }

    private func content(compact: Bool) -> some View {
        let main = style == .rest ? Color.white : Self.green
        let hud = model.hud
        return VStack(spacing: 14) {
            VStack(spacing: 4) {
                ManeuverIcon(icon: hud.icon, size: compact ? 56 : 110)
                    .foregroundStyle(main)
                Text(hud.distanceText)
                    .font(.system(size: compact ? 48 : 64, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(main)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
            }
            Text(hud.instruction)
                .font(.system(size: compact ? 22 : 26, weight: .semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(compact ? 1 : 2)
                .minimumScaleFactor(0.6)
            if style == .rest, !compact, let road = hud.roadName, !road.isEmpty {
                Text(road)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Color(white: 0.65))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            if let warning {
                Text(warning)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Self.amber)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(model.speedKmh.map { "\($0)" } ?? "–")
                    .font(.system(size: compact ? 36 : 44, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(model.isSpeeding ? Self.red : .white)
                if let limit = model.speedLimit?.kmhValue {
                    Text(verbatim: "/ \(limit)")
                        .font(.system(size: 30, weight: .heavy, design: .rounded))
                        .foregroundStyle(Self.red)
                }
                Spacer()
                Text(hud.etaText)
                    .font(.system(size: 24, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color(white: 0.8))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var controls: some View {
        HStack(spacing: 4) {
            if style == .headUp {
                Button {
                    settings.headUpMirror.toggle()
                    scheduleHide()
                } label: {
                    Label(settings.headUpMirror ? "Gespiegelt" : "Normal",
                          systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down")
                }
            }
            Button { dismiss() } label: {
                Label(style == .rest ? "Zur Karte" : "Schließen", systemImage: "xmark")
            }
        }
        .font(.headline)
        .foregroundStyle(.white)
        .buttonStyle(HeadUpButtonStyle())
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Color(white: 0.15, opacity: 0.9), in: Capsule())
    }

    private func tapped() {
        // Ruhe-Bildschirm: jedes Tippen bringt die Karte zurück.
        if style == .rest { dismiss(); return }
        if controlsShown { hideTask?.cancel(); controlsShown = false } else { showControls() }
    }

    private func showControls() {
        controlsShown = true
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { controlsShown = false }
        }
    }

    // MARK: Helligkeit

    private func applyBrightness() {
        guard savedBrightness == nil else { return }
        savedBrightness = UIScreen.main.brightness
        // Spiegelung in der Scheibe braucht volle Helligkeit.
        if style == .headUp { UIScreen.main.brightness = 1 }
        isBright = nil
        updateRestBrightness()
    }

    private func restoreBrightness() {
        guard let saved = savedBrightness else { return }
        UIScreen.main.brightness = saved
        savedBrightness = nil
        isBright = nil
    }

    /** Ruhe-Bildschirm: gedimmt, kurz vor dem Manöver/einer Warnung so hell wie vorher. */
    private func updateRestBrightness() {
        guard style == .rest, let saved = savedBrightness else { return }
        let near = model.hud.distanceMeters < 400 || warning != nil
        guard near != isBright else { return }
        isBright = near
        UIScreen.main.brightness = near ? max(saved, 0.5) : min(saved, max(saved * 0.25, 0.05))
    }
}

private struct HeadUpButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/**
 * Meldet jede Berührung im Fenster, ohne selbst etwas zu erkennen oder andere Gesten zu stören —
 * für den Ruhe-Bildschirm (Zeit seit dem letzten Tippen).
 */
final class TouchWatcher: UIGestureRecognizer {
    static var lastTouch = Date()
    private static weak var installed: UIWindow?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        Self.lastTouch = Date()
        state = .failed
    }

    /** Einmal am Hauptfenster anbringen. */
    static func install() {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first, installed !== window else { return }
        let watcher = TouchWatcher(target: nil, action: nil)
        watcher.cancelsTouchesInView = false
        watcher.delaysTouchesBegan = false
        watcher.delaysTouchesEnded = false
        window.addGestureRecognizer(watcher)
        installed = window
        lastTouch = Date()
    }
}
