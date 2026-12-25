import AlertsCore
import Foundation
import Security

/// The token of alerts.in.ua in the Keychain of this Mac. It is stored nowhere else.
/// macOS may ask for a password first, and the call waits for the answer, so the app never calls it on the main thread.
nonisolated struct TokenStore: Sendable {
    /// The Debug build has another identifier, so it never touches the token of the installed app.
    var service = Bundle.main.bundleIdentifier ?? "io.github.pashkowskii.AlertsMap"
    private var query: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "alerts.in.ua"] }

    func load() -> TokenReading {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 } as CFDictionary, &result)
        return Self.reading(status, result as? Data)
    }

    static func reading(_ status: OSStatus, _ data: Data?) -> TokenReading {
        if status == errSecItemNotFound { return .missing }
        guard status == errSecSuccess, let data else { return .locked }
        return APIToken(String(decoding: data, as: UTF8.self)).map { .found($0) } ?? .missing
    }

    /// Also works for a token that another build of the app has saved: after it this build can read the token.
    func save(_ token: APIToken) -> Bool {
        let data: [CFString: Any] = [kSecValueData: Data(token.secret.utf8)]
        let status = SecItemUpdate(query as CFDictionary, data as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        let new = data.merging([kSecAttrLabel: "Alerts Map: alerts.in.ua token", kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        return SecItemAdd(query.merging(new) { $1 } as CFDictionary, nil) == errSecSuccess
    }

    func remove() { SecItemDelete(query as CFDictionary) }
}
