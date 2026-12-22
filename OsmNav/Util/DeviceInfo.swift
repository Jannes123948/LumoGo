import UIKit

/**
 * Welches iPhone? — für Einstellungen, die es nur auf manchen Geräten gibt (Dynamic Island).
 * Bekannte Modelle über die Gerätekennung (`iPhone15,2` …), unbekannte neuere über die Höhe des
 * oberen Rands: Dynamic Island ≥ 59 pt, Notch ≤ 50 pt.
 */
enum DeviceInfo {
    /** Gerätekennung wie „iPhone16,1“ (im Simulator die des simulierten Modells). */
    static let modelIdentifier: String = {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }()

    /** Modelle mit Dynamic Island und ihre Namen. */
    private static let islandModels: [String: String] = [
        "iPhone15,2": "iPhone 14 Pro", "iPhone15,3": "iPhone 14 Pro Max",
        "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus",
        "iPhone16,1": "iPhone 15 Pro", "iPhone16,2": "iPhone 15 Pro Max",
        "iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max",
        "iPhone17,3": "iPhone 16", "iPhone17,4": "iPhone 16 Plus",
        "iPhone18,1": "iPhone 17 Pro", "iPhone18,2": "iPhone 17 Pro Max",
        "iPhone18,3": "iPhone 17", "iPhone18,4": "iPhone Air",
    ]

    /** Bekannte Modelle ohne Dynamic Island (Notch oder Home-Taste). */
    private static let otherModels: [String: String] = [
        // Bis iPhone 7: laufen nicht mit iOS 16 (dafür gibt es die iOS-12-Ausgabe) — nur der Vollständigkeit halber.
        "iPhone7,2": "iPhone 6", "iPhone7,1": "iPhone 6 Plus", "iPhone8,1": "iPhone 6s", "iPhone8,2": "iPhone 6s Plus",
        "iPhone8,4": "iPhone SE", "iPhone9,1": "iPhone 7", "iPhone9,3": "iPhone 7", "iPhone9,2": "iPhone 7 Plus", "iPhone9,4": "iPhone 7 Plus",
        "iPhone10,1": "iPhone 8", "iPhone10,4": "iPhone 8", "iPhone10,2": "iPhone 8 Plus", "iPhone10,5": "iPhone 8 Plus",
        "iPhone10,3": "iPhone X", "iPhone10,6": "iPhone X",
        "iPhone11,2": "iPhone XS", "iPhone11,4": "iPhone XS Max", "iPhone11,6": "iPhone XS Max", "iPhone11,8": "iPhone XR",
        "iPhone12,1": "iPhone 11", "iPhone12,3": "iPhone 11 Pro", "iPhone12,5": "iPhone 11 Pro Max", "iPhone12,8": "iPhone SE",
        "iPhone13,1": "iPhone 12 mini", "iPhone13,2": "iPhone 12", "iPhone13,3": "iPhone 12 Pro", "iPhone13,4": "iPhone 12 Pro Max",
        "iPhone14,4": "iPhone 13 mini", "iPhone14,5": "iPhone 13", "iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max",
        "iPhone14,6": "iPhone SE", "iPhone14,7": "iPhone 14", "iPhone14,8": "iPhone 14 Plus",
        "iPhone17,5": "iPhone 16e",
        // 17e: Kennung vermutlich „iPhone18,5“ — sonst erkennt es der obere Rand (Notch).
        "iPhone18,5": "iPhone 17e",
    ]

    /** Name des Modells, falls bekannt (sonst die Kennung). */
    static var modelName: String {
        islandModels[modelIdentifier] ?? otherModels[modelIdentifier] ?? modelIdentifier
    }

    /** Hat dieses iPhone eine Dynamic Island? */
    static let hasDynamicIsland: Bool = {
        let id = modelIdentifier
        if islandModels[id] != nil { return true }
        if otherModels[id] != nil || !id.hasPrefix("iPhone") { return false }
        // Unbekannt (neueres Modell): am oberen Rand erkennen.
        let top = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first?.safeAreaInsets.top }
            .first ?? 0
        return top >= 51
    }()
}
