import Foundation
import Security

protocol ParkedCarStoring: Sendable {
    func load() -> ParkedCar?
    /// false when it couldn't be saved.
    func save(_ car: ParkedCar?) -> Bool
}

/// One encrypted keychain item that the app and its widgets can both read. It never leaves this phone:
/// not in iCloud, and not in a backup moved to another one.
struct ParkedCarStore: ParkedCarStoring {
    private var query: [CFString: Any] {
        var q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "parked-car", kSecAttrAccount: "car"]
        if let group = Bundle.main.object(forInfoDictionaryKey: "SharedKeychainGroup") as? String { q[kSecAttrAccessGroup] = group }
        return q
    }

    func load() -> ParkedCar? {
        var found: CFTypeRef?
        let q = query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(q as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(ParkedCar.self, from: data)
    }

    func save(_ car: ParkedCar?) -> Bool {
        guard let car else {
            let result = SecItemDelete(query as CFDictionary)
            return result == errSecSuccess || result == errSecItemNotFound
        }
        guard let data = try? JSONEncoder().encode(car) else { return false }
        let result = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        guard result == errSecItemNotFound else { return result == errSecSuccess }
        // Widgets are drawn while the phone is locked, so: readable once it has been unlocked since a restart.
        let new = query.merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }
}
