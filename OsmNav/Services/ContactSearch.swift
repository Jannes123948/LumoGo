import Contacts
import Foundation

/** Kontakt mit Postadresse als Suchtreffer. Name und Adressbuch bleiben auf dem Gerät. */
struct ContactHit: Identifiable, Hashable {
    let id: String
    let name: String
    let label: String?
    let address: String
}

enum ContactSearch {
    private static let lock = NSLock()
    private static var cache: (hits: [ContactHit], at: Date)?

    static var isAllowed: Bool {
        // „Eingeschränkter Zugriff“ (ab iOS 18) zählt auch: alles außer nicht gefragt/abgelehnt/gesperrt.
        ![.notDetermined, .denied, .restricted].contains(CNContactStore.authorizationStatus(for: .contacts))
    }

    static func requestAccess(_ completion: @escaping (Bool) -> Void) {
        CNContactStore().requestAccess(for: .contacts) { granted, _ in DispatchQueue.main.async { completion(granted) } }
    }

    /** Treffer nach Namen (jedes Wort muss einen Namensteil beginnen). Nicht auf dem Hauptthread rufen. */
    static func search(_ query: String) -> [ContactHit] {
        let words = normalized(query)
        guard isAllowed, !words.isEmpty else { return [] }
        return Array(all().filter { hit in
            let parts = normalized(hit.name)
            return words.allSatisfy { word in parts.contains { $0.hasPrefix(word) } }
        }.prefix(4))
    }

    private static func normalized(_ text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func all() -> [ContactHit] {
        lock.lock()
        defer { lock.unlock() }
        if let cache, Date().timeIntervalSince(cache.at) < 300 { return cache.hits }
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey, CNContactOrganizationNameKey,
                    CNContactPostalAddressesKey] as [CNKeyDescriptor]
        var hits: [ContactHit] = []
        try? CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { contact, _ in
            var name = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            if name.isEmpty { name = contact.organizationName }
            if !contact.nickname.isEmpty { name = name.isEmpty ? contact.nickname : "\(name) (\(contact.nickname))" }
            guard !name.isEmpty else { return }
            for (index, entry) in contact.postalAddresses.enumerated() {
                let value = entry.value
                let city = [value.postalCode, value.city].filter { !$0.isEmpty }.joined(separator: " ")
                let address = [value.street.replacingOccurrences(of: "\n", with: ", "), city].filter { !$0.isEmpty }.joined(separator: ", ")
                guard !address.isEmpty else { continue }
                hits.append(ContactHit(id: "\(contact.identifier)-\(index)", name: name,
                                       label: entry.label.map { CNLabeledValue<NSString>.localizedString(forLabel: $0) }, address: address))
            }
        }
        cache = (hits, Date())
        return hits
    }
}
