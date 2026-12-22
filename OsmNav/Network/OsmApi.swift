import Foundation
import UIKit
import AuthenticationServices
import CommonCrypto
import Security

// MARK: - OpenStreetMap: Hinweise (Notes), Anmeldung, Tempolimit korrigieren
//
// Gleiche Datei in der iOS-16- und der iOS-12-Fassung: nur Rückruf-Funktionen (kein async/await),
// Antworten kommen immer auf dem Hauptthread. Hinweise anlegen geht ohne Konto; Kommentieren und
// Wege ändern brauchen eine OSM-Anmeldung (OAuth 2 mit PKCE, App-Eintrag des Nutzers auf
// openstreetmap.org → Client-ID). Änderungen sind öffentlich — die Oberfläche fragt vorher nach.

/** Live-Server oder Testserver (für Versuche, ändert die echte Karte nicht). */
enum OsmServer: String {
    case live, dev

    static var current: OsmServer {
        UserDefaults.standard.bool(forKey: "osm_dev_server") ? .dev : .live
    }

    var apiBase: String { self == .dev ? "https://master.apis.dev.openstreetmap.org" : "https://api.openstreetmap.org" }
    var webBase: String { self == .dev ? "https://master.apis.dev.openstreetmap.org" : "https://www.openstreetmap.org" }

    /** Client-ID des App-Eintrags (je Server eigener Eintrag nötig). */
    var clientId: String {
        get { UserDefaults.standard.string(forKey: "osm_client_id_\(rawValue)")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        nonmutating set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "osm_client_id_\(rawValue)") }
    }
}

/** Ein OSM-Hinweis mit Verlauf. */
struct OsmNote: Equatable {
    struct Comment: Equatable {
        let date: String
        let user: String?
        let text: String
        let action: String
    }

    let id: Int64
    let point: LatLon
    let status: String
    let comments: [Comment]

    var isOpen: Bool { status == "open" }
    var title: String { comments.first?.text.split(separator: "\n").first.map(String.init) ?? "#\(id)" }
    func webUrl(_ server: OsmServer = .current) -> URL? { URL(string: "\(server.webBase)/note/\(id)") }

    static let pinPrefix = "note:"
}

enum OsmError: LocalizedError {
    case notLoggedIn, noClientId, http(Int, String), parse, cancelled, conflict

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return L("Bitte zuerst mit OpenStreetMap anmelden.")
        case .noClientId: return L("Für die Anmeldung fehlt noch die Client-ID (OpenStreetMap-Einstellungen).")
        case .conflict: return L("Der Weg wurde inzwischen von jemand anderem geändert. Bitte noch einmal versuchen.")
        case .http(let code, let text): return L("OpenStreetMap meldet Fehler %lld: %@", code, text)
        case .parse: return L("Antwort von OpenStreetMap nicht lesbar.")
        case .cancelled: return L("Anmeldung abgebrochen.")
        }
    }
}

enum OsmApi {

    // MARK: Hilfen

    private static var userAgent: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        return "LumoGo/\(version) (iOS)"
    }

    static var createdBy: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        return "LumoGo \(version)"
    }

    private static func request(_ url: URL, method: String = "GET", body: Data? = nil, contentType: String? = nil,
                                token: String? = nil) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    private static func send(_ request: URLRequest, completion: @escaping (Result<Data, Error>) -> Void) {
        URLSession.shared.dataTask(with: request) { data, response, error in
            let result: Result<Data, Error>
            if let error {
                result = .failure(error)
            } else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                let text = data.flatMap { String(data: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                result = .failure(http.statusCode == 409 ? OsmError.conflict : OsmError.http(http.statusCode, String(text.prefix(160))))
            } else {
                result = .success(data ?? Data())
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }

    private static func form(_ values: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return values.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").data(using: .utf8) ?? Data()
    }

    private static func xmlEscape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    // MARK: Hinweise

    /** Offene Hinweise im Kartenausschnitt (höchstens 100). */
    static func notes(south: Double, west: Double, north: Double, east: Double,
                      server: OsmServer = .current, completion: @escaping ([OsmNote]?) -> Void) {
        let bbox = String(format: "%.5f,%.5f,%.5f,%.5f", west, south, east, north)
        guard let url = URL(string: "\(server.apiBase)/api/0.6/notes.json?bbox=\(bbox)&limit=100&closed=0") else { return completion(nil) }
        send(request(url)) { result in
            guard case .success(let data) = result,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let features = root["features"] as? [[String: Any]] else { return completion(nil) }
            completion(features.compactMap(parseNote))
        }
    }

    private static func parseNote(_ feature: [String: Any]) -> OsmNote? {
        guard let geometry = feature["geometry"] as? [String: Any],
              let coordinates = geometry["coordinates"] as? [Double], coordinates.count == 2,
              let properties = feature["properties"] as? [String: Any],
              let id = (properties["id"] as? NSNumber)?.int64Value else { return nil }
        let comments = (properties["comments"] as? [[String: Any]] ?? []).map { c in
            OsmNote.Comment(date: String((c["date"] as? String ?? "").prefix(16)),
                            user: c["user"] as? String,
                            text: c["text"] as? String ?? "",
                            action: c["action"] as? String ?? "")
        }
        return OsmNote(id: id, point: LatLon(coordinates[1], coordinates[0]),
                       status: properties["status"] as? String ?? "open", comments: comments)
    }

    /** Neuen Hinweis anlegen — mit Anmeldung unter dem eigenen Namen, sonst anonym. */
    static func createNote(at point: LatLon, text: String, server: OsmServer = .current,
                           completion: @escaping (Result<OsmNote, Error>) -> Void) {
        guard let url = URL(string: "\(server.apiBase)/api/0.6/notes.json") else { return }
        let body = form([("lat", String(format: "%.6f", point.latitude)), ("lon", String(format: "%.6f", point.longitude)), ("text", text)])
        send(request(url, method: "POST", body: body, contentType: "application/x-www-form-urlencoded",
                     token: OsmAccount.shared.token(server))) { result in
            switch result {
            case .failure(let error): completion(.failure(error))
            case .success(let data):
                guard let feature = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let note = parseNote(feature) else { return completion(.failure(OsmError.parse)) }
                completion(.success(note))
            }
        }
    }

    /** Kommentar zu einem Hinweis (nur angemeldet). */
    static func comment(noteId: Int64, text: String, server: OsmServer = .current,
                        completion: @escaping (Result<OsmNote, Error>) -> Void) {
        guard let token = OsmAccount.shared.token(server) else { return completion(.failure(OsmError.notLoggedIn)) }
        guard let url = URL(string: "\(server.apiBase)/api/0.6/notes/\(noteId)/comment.json") else { return }
        send(request(url, method: "POST", body: form([("text", text)]), contentType: "application/x-www-form-urlencoded", token: token)) { result in
            switch result {
            case .failure(let error): completion(.failure(error))
            case .success(let data):
                guard let feature = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let note = parseNote(feature) else { return completion(.failure(OsmError.parse)) }
                completion(.success(note))
            }
        }
    }

    // MARK: Wege (Tempolimit)

    /** Aktueller Stand eines Wegs: Version, Knoten, Tags. */
    struct Way {
        let id: Int64
        let version: Int
        let nodes: [Int64]
        var tags: [String: String]
    }

    static func way(_ id: Int64, server: OsmServer = .current, completion: @escaping (Result<Way, Error>) -> Void) {
        guard let url = URL(string: "\(server.apiBase)/api/0.6/way/\(id)") else { return }
        send(request(url)) { result in
            switch result {
            case .failure(let error): completion(.failure(error))
            case .success(let data):
                let parser = WayXmlParser(data: data)
                guard let way = parser.parse() else { return completion(.failure(OsmError.parse)) }
                completion(.success(way))
            }
        }
    }

    /**
     * Tempolimit eines Wegs setzen: Änderungssatz öffnen, Weg mit neuen Tags hochladen, schließen.
     * [forwardOnly] nil = beide Richtungen (`maxspeed`, Richtungs-Tags fallen weg), true/false = nur
     * in bzw. gegen die Wegrichtung (`maxspeed:forward`/`:backward`). Ergebnis: Nummer des Änderungssatzes.
     */
    static func setMaxspeed(wayId: Int64, value: String, forwardOnly: Bool?, comment: String,
                            server: OsmServer = .current, completion: @escaping (Result<Int64, Error>) -> Void) {
        guard let token = OsmAccount.shared.token(server) else { return completion(.failure(OsmError.notLoggedIn)) }
        way(wayId, server: server) { result in
            switch result {
            case .failure(let error): completion(.failure(error))
            case .success(var way):
                if let forward = forwardOnly {
                    way.tags[forward ? "maxspeed:forward" : "maxspeed:backward"] = value
                    // Allgemeines Limit bleibt für die Gegenrichtung als eigener Richtungswert erhalten.
                    if let general = way.tags["maxspeed"] {
                        let other = forward ? "maxspeed:backward" : "maxspeed:forward"
                        if way.tags[other] == nil { way.tags[other] = general }
                        way.tags["maxspeed"] = nil
                    }
                } else {
                    way.tags["maxspeed"] = value
                    way.tags["maxspeed:forward"] = nil
                    way.tags["maxspeed:backward"] = nil
                }
                openChangeset(comment: comment, token: token, server: server) { opened in
                    switch opened {
                    case .failure(let error): completion(.failure(error))
                    case .success(let changeset):
                        upload(way, changeset: changeset, token: token, server: server) { uploaded in
                            closeChangeset(changeset, token: token, server: server)
                            switch uploaded {
                            case .failure(let error): completion(.failure(error))
                            case .success: completion(.success(changeset))
                            }
                        }
                    }
                }
            }
        }
    }

    private static func openChangeset(comment: String, token: String, server: OsmServer,
                                      completion: @escaping (Result<Int64, Error>) -> Void) {
        guard let url = URL(string: "\(server.apiBase)/api/0.6/changeset/create") else { return }
        let xml = """
        <osm><changeset>\
        <tag k="created_by" v="\(xmlEscape(createdBy))"/>\
        <tag k="comment" v="\(xmlEscape(comment))"/>\
        <tag k="source" v="survey"/>\
        </changeset></osm>
        """
        send(request(url, method: "PUT", body: xml.data(using: .utf8), contentType: "text/xml", token: token)) { result in
            switch result {
            case .failure(let error): completion(.failure(error))
            case .success(let data):
                guard let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let id = Int64(text) else { return completion(.failure(OsmError.parse)) }
                completion(.success(id))
            }
        }
    }

    private static func upload(_ way: Way, changeset: Int64, token: String, server: OsmServer,
                               completion: @escaping (Result<Data, Error>) -> Void) {
        guard let url = URL(string: "\(server.apiBase)/api/0.6/way/\(way.id)") else { return }
        let nodes = way.nodes.map { "<nd ref=\"\($0)\"/>" }.joined()
        let tags = way.tags.keys.sorted().map { "<tag k=\"\(xmlEscape($0))\" v=\"\(xmlEscape(way.tags[$0] ?? ""))\"/>" }.joined()
        let xml = "<osm><way id=\"\(way.id)\" version=\"\(way.version)\" changeset=\"\(changeset)\">\(nodes)\(tags)</way></osm>"
        send(request(url, method: "PUT", body: xml.data(using: .utf8), contentType: "text/xml", token: token), completion: completion)
    }

    private static func closeChangeset(_ id: Int64, token: String, server: OsmServer) {
        guard let url = URL(string: "\(server.apiBase)/api/0.6/changeset/\(id)/close") else { return }
        send(request(url, method: "PUT", token: token)) { _ in }
    }

    /** OSM-Wert für ein Limit („50“, „none“). */
    static func maxspeedValue(_ limit: SpeedLimit) -> String {
        switch limit {
        case .kmh(let value): return "\(value)"
        case .unlimited: return "none"
        }
    }
}

/** Liest `<way>` aus der API-Antwort. */
private final class WayXmlParser: NSObject, XMLParserDelegate {
    private let parser: XMLParser
    private var id: Int64?
    private var version: Int?
    private var nodes: [Int64] = []
    private var tags: [String: String] = [:]
    private var inWay = false

    init(data: Data) {
        parser = XMLParser(data: data)
        super.init()
        parser.delegate = self
    }

    func parse() -> OsmApi.Way? {
        guard parser.parse(), let id, let version else { return nil }
        return OsmApi.Way(id: id, version: version, nodes: nodes, tags: tags)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        switch name {
        case "way":
            inWay = true
            id = attributes["id"].flatMap { Int64($0) }
            version = attributes["version"].flatMap { Int($0) }
        case "nd" where inWay:
            if let ref = attributes["ref"].flatMap({ Int64($0) }) { nodes.append(ref) }
        case "tag" where inWay:
            if let key = attributes["k"] { tags[key] = attributes["v"] ?? "" }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "way" { inWay = false }
    }
}

// MARK: - Anmeldung

/** OSM-Konto: OAuth 2 (PKCE) über das System-Anmeldefenster, Schlüssel im Schlüsselbund. */
final class OsmAccount: NSObject {
    static let shared = OsmAccount()
    static let changed = Notification.Name("OsmAccountChanged")
    static let redirectUri = "lumogo://osm-oauth"

    private var session: AnyObject?
    private weak var anchor: UIWindow?

    func token(_ server: OsmServer = .current) -> String? { Keychain.read("osm-token-\(server.rawValue)") }
    func userName(_ server: OsmServer = .current) -> String? { UserDefaults.standard.string(forKey: "osm_user_\(server.rawValue)") }
    func isLoggedIn(_ server: OsmServer = .current) -> Bool { token(server) != nil }

    func logout(_ server: OsmServer = .current) {
        Keychain.delete("osm-token-\(server.rawValue)")
        UserDefaults.standard.removeObject(forKey: "osm_user_\(server.rawValue)")
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    func login(from window: UIWindow?, server: OsmServer = .current, completion: @escaping (Result<String, Error>) -> Void) {
        let clientId = server.clientId
        guard !clientId.isEmpty else { return completion(.failure(OsmError.noClientId)) }
        let verifier = Self.randomVerifier()
        let challenge = Self.challenge(verifier)
        var components = URLComponents(string: "\(server.webBase)/oauth2/authorize")
        components?.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: Self.redirectUri),
            URLQueryItem(name: "scope", value: "read_prefs write_api write_notes"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        guard let url = components?.url else { return }
        anchor = window
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "lumogo") { [weak self] callback, error in
            DispatchQueue.main.async {
                self?.session = nil
                guard let callback, error == nil,
                      let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value else {
                    return completion(.failure(OsmError.cancelled))
                }
                self?.exchange(code: code, verifier: verifier, clientId: clientId, server: server, completion: completion)
            }
        }
        if #available(iOS 13.0, *) {
            session.presentationContextProvider = self
        }
        self.session = session
        session.start()
    }

    private func exchange(code: String, verifier: String, clientId: String, server: OsmServer,
                          completion: @escaping (Result<String, Error>) -> Void) {
        guard let url = URL(string: "\(server.webBase)/oauth2/token") else { return }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let values = [("grant_type", "authorization_code"), ("code", code), ("redirect_uri", Self.redirectUri),
                      ("client_id", clientId), ("code_verifier", verifier)]
        request.httpBody = values.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").data(using: .utf8)
        URLSession.shared.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            DispatchQueue.main.async {
                guard error == nil, (200..<300).contains(status), let token = json?["access_token"] as? String else {
                    let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? error?.localizedDescription ?? ""
                    return completion(.failure(OsmError.http(status, String(text.prefix(160)))))
                }
                Keychain.write("osm-token-\(server.rawValue)", token)
                self.fetchUserName(token: token, server: server) { name in
                    UserDefaults.standard.set(name, forKey: "osm_user_\(server.rawValue)")
                    NotificationCenter.default.post(name: Self.changed, object: nil)
                    completion(.success(name ?? ""))
                }
            }
        }.resume()
    }

    private func fetchUserName(token: String, server: OsmServer, completion: @escaping (String?) -> Void) {
        guard let url = URL(string: "\(server.apiBase)/api/0.6/user/details.json") else { return completion(nil) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        URLSession.shared.dataTask(with: request) { data, _, _ in
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let name = (json?["user"] as? [String: Any])?["display_name"] as? String
            DispatchQueue.main.async { completion(name) }
        }.resume()
    }

    private static func randomVerifier() -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var bytes = [UInt8](repeating: 0, count: 64)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return String(bytes.map { chars[Int($0) % chars.count] })
    }

    private static func challenge(_ verifier: String) -> String {
        let data = Data(verifier.utf8)
        var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &hash) }
        return Data(hash).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

@available(iOS 13.0, *)
extension OsmAccount: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor ?? UIApplication.shared.windows.first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}

/** Kleiner Schlüsselbund-Zugriff (nur für den OSM-Schlüssel). */
private enum Keychain {
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.jannehorst.osmnav.osm",
         kSecAttrAccount as String: key]
    }

    static func read(_ key: String) -> String? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ key: String, _ value: String) {
        delete(key)
        var q = query(key)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }

    static func delete(_ key: String) {
        SecItemDelete(query(key) as CFDictionary)
    }
}

// MARK: - Tempolimits zum Prüfen

/** Während der Fahrt angetipptes Tempolimit — wird erst im Stand korrigiert (nicht beim Fahren tippen). */
struct SpeedFixCandidate: Codable, Equatable, Identifiable {
    let id: String
    let wayId: Int64
    let name: String
    /** Fahrtrichtung entlang des Wegs (für Richtungs-Limits). */
    let forward: Bool
    /** Angezeigtes Limit als OSM-Wert („50“, „none“) oder leer. */
    let shown: String
    let lat: Double
    let lon: Double
    let date: Date

    var point: LatLon { LatLon(lat, lon) }
}

enum SpeedFixStore {
    private static let key = "osm_speed_fixes"
    static let changed = Notification.Name("SpeedFixStoreChanged")

    static func list() -> [SpeedFixCandidate] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let items = try? JSONDecoder().decode([SpeedFixCandidate].self, from: data) else { return [] }
        return items
    }

    static func add(_ item: SpeedFixCandidate) {
        var items = list().filter { $0.wayId != item.wayId }
        items.insert(item, at: 0)
        save(Array(items.prefix(50)))
    }

    static func remove(id: String) { save(list().filter { $0.id != id }) }

    private static func save(_ items: [SpeedFixCandidate]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: key)
        NotificationCenter.default.post(name: changed, object: nil)
    }
}
