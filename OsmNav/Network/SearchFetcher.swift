import Foundation

/**
 * Ergänzt die Nominatim-Suche um eine POI-/Markennamensuche über Overpass — Nominatim findet
 * Kettenfilialen wie "McDonalds" oft gar nicht (`mcdonalds berlin` → 0 Treffer, obwohl Filialen
 * in OSM erfasst sind). Häufigstes Muster "<Marke> <Ort>": letztes Wort als Ort interpretieren
 * und nur in dessen Bounding Box suchen; sonst [near] als Fallback-Umkreis.
 */
enum PoiSearchClient {

    /** 8 km statt früher 50 km — eine ungefilterte Namens-Regex über eine große Fläche läuft
     *  beim öffentlichen Overpass-Server zuverlässig ins Timeout. */
    private static let fallbackRadiusMeters = 8_000.0
    private static let timeoutSeconds = 7.0

    static func search(_ query: String, near: LatLon?, typing: Bool = false) async -> [SearchResult] {
        await withTimeout(seconds: timeoutSeconds) { await searchInternal(SearchRanking.cleaned(query), near: near, typing: typing) } ?? []
    }

    /** Ort für „<Marke> <Ort>“: zuerst Photon, Nominatim nur bei ausdrücklicher Suche. */
    private static func findPlace(_ name: String, typing: Bool) async -> SearchResult? {
        if let place = (try? await PhotonClient.search(name, near: nil))?.first(where: { $0.boundingBox != nil }) { return place }
        if typing || Task.isCancelled { return nil }
        return (try? await NominatimClient.search(name))?.first { $0.boundingBox != nil }
    }

    private static func searchInternal(_ query: String, near: LatLon?, typing: Bool) async -> [SearchResult] {
        let words = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if words.count >= 2 {
            let brand = words.dropLast().joined(separator: " ")
            let placeName = words.last!
            if let place = await findPlace(placeName, typing: typing),
               let bbox = place.boundingBox,
               let results = try? await OverpassClient.searchByName(brand, bbox: bbox),
               !results.isEmpty {
                return SearchRanking.sorted(results.map(toSearchResult), near: near)
            }
        }
        guard let near else { return [] }
        let bbox = GeoUtils.bboxAround(near, radiusMeters: fallbackRadiusMeters)
        return SearchRanking.sorted(((try? await OverpassClient.searchByName(query, bbox: bbox)) ?? []).map(toSearchResult), near: near)
    }

    private static func toSearchResult(_ place: OverpassPlace) -> SearchResult {
        var displayName = place.locality.map { "\(place.name) (\($0))" } ?? place.name
        if let status = place.openStatusText { displayName += " · \(status)" }
        return SearchResult(displayName: displayName, lat: place.lat, lon: place.lon, boundingBox: nil)
    }
}

struct SearchFetchResult {
    let results: [SearchResult]
    let usedOfflineSearch: Bool
}

/**
 * Fragt Nominatim UND parallel die POI-Suche an; schlägt beides fehl (kein Internet), wird in der
 * lokalen Offline-Orte-Datenbank gesucht (befüllt beim Offline-Kartendownload).
 */
enum SearchFetcher {

    /** Suchtext mit Zahlwörtern als Ziffern („… sieben“/„… siben“ → „… 7“), nil = keine gefunden.
     *  Das erste Wort bleibt (sonst würde „Neue Straße“ zur „9 Straße“). */
    static func numericQuery(_ query: String) -> String? {
        let words = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var changed = false
        let converted = words.enumerated().map { index, word -> String in
            let normalized = OfflinePlacesStore.normalizedWords(word)
            guard index > 0, normalized.count == 1, let digits = OfflinePlacesStore.numberWord(normalized[0]) else { return word }
            changed = true
            return digits
        }
        return changed ? converted.joined(separator: " ") : nil
    }

    /**
     * Treffer in der Umgebung (≤ 75 km) zuerst, in ihrer Reihenfolge; weiter entfernte danach.
     * Reine Sortierung nach Entfernung stellte „Hauptstraße 120“ vor die gesuchte „Hauptstraße 12“.
     */
    static func nearFirst(_ results: [SearchResult], near: LatLon?) -> [SearchResult] {
        guard let near = near else { return results }
        let close = results.filter { GeoUtils.distanceMeters(near, $0.point) <= 75_000 }
        let far = results.filter { GeoUtils.distanceMeters(near, $0.point) > 75_000 }
        return close + far
    }

    /** Die POI-Ergänzung (ohne SLA) darf Nominatim nicht blockieren — die Gnadenfrist gilt ab
     *  Suchbeginn, nicht erst ab Nominatims Antwort (sonst summieren sich beide Wartezeiten). */
    private static let poiGracePeriodSeconds = 2.0

    /**
     * Mit [onPartial] erscheinen Nominatims Treffer SOFORT (~0,4 s), die POI-Ergänzung kommt
     * danach (bis zu 7 s, eigenes Limit im [PoiSearchClient]) im Endergebnis dazu — vorher wartete
     * jede Eingabe bis zu 2 s auf Overpass, bevor überhaupt etwas zu sehen war. Ohne [onPartial]
     * gilt weiter die 2-s-Gnadenfrist. [typing] = Vorschläge während der Eingabe: dann ohne Nominatim,
     * dessen Nutzungsrichtlinie das verbietet (erst bei „Suchen“ auf der Tastatur).
     */
    static func search(_ query: String, near: LatLon?, typing: Bool = false,
                       onPartial: (@MainActor ([SearchResult]) -> Void)? = nil) async throws -> SearchFetchResult {
        let start = Date()
        let poiTask = Task { await PoiSearchClient.search(query, near: near, typing: typing) }
        func poiResults(waitFully: Bool) async -> [SearchResult] {
            if waitFully { return await poiTask.value }
            let remaining = max(0, poiGracePeriodSeconds - Date().timeIntervalSince(start))
            let result = await withTimeout(seconds: remaining) { await poiTask.value }
            if result == nil { poiTask.cancel() }
            return result ?? []
        }

        let onlineError: Error
        do {
            // Zuerst Photon: findet Wortanfänge („Ratze“ → Ratzeburg) und bevorzugt die Nähe.
            // Nichts gefunden oder nicht erreichbar → Nominatim wie bisher.
            var nominatim = (try? await PhotonClient.search(query, near: near)) ?? []
            if Task.isCancelled { poiTask.cancel(); throw CancellationError() }
            if nominatim.isEmpty, !typing {
                nominatim = try await NominatimClient.search(query, near: near)
            }
            // „Robert-Bosch-Straße siben“: Nominatim kennt keine Zahlwörter → einmal mit Ziffern nachfragen.
            if nominatim.isEmpty, !typing, let numeric = numericQuery(query) {
                try await Task.sleep(nanoseconds: 1_000_000_000) // Nominatim: max. 1 Anfrage/Sekunde
                nominatim = try await NominatimClient.search(numeric, near: near)
            }
            if let onPartial {
                if Task.isCancelled { poiTask.cancel(); throw CancellationError() }
                await onPartial(nearFirst(nominatim, near: near))
            }
            let poi = await withTaskCancellationHandler {
                await poiResults(waitFully: onPartial != nil)
            } onCancel: {
                poiTask.cancel()
            }
            let online = nearFirst(SearchRanking.merged(poi, nominatim), near: near)
            // Nominatim verzeiht keine Tippfehler/Zusammenschreibung („rober bosch straße 7“,
            // „robertboschstraße siben“ → leere Antwort, KEIN Fehler) — dann die Offline-Daten fragen,
            // die das abfangen (Nutzermeldung: Adresse existiert, Suche fand nichts).
            if online.isEmpty {
                let offline = OfflinePlacesStore.shared.search(query, near: near)
                if !offline.isEmpty { return SearchFetchResult(results: offline, usedOfflineSearch: true) }
            }
            return SearchFetchResult(results: online, usedOfflineSearch: false)
        } catch {
            if Task.isCancelled { poiTask.cancel(); throw error }
            onlineError = error
        }
        let poi = await poiResults(waitFully: false)
        if !poi.isEmpty { return SearchFetchResult(results: poi, usedOfflineSearch: false) }

        // Sortiert selbst: erst Trefferqualität, dann Entfernung (reine Entfernung stellte
        // „Hauptstraße 120“ vor die gesuchte „Hauptstraße 12“).
        let offline = OfflinePlacesStore.shared.search(query, near: near)
        if !offline.isEmpty { return SearchFetchResult(results: offline, usedOfflineSearch: true) }
        throw onlineError
    }
}
