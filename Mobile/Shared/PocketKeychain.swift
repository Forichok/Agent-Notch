import Foundation
import Security

extension Pocket {
    static let shared = Pocket(vault: SharedKeychain())
}

/// Both targets have the same explicit Keychain Sharing entitlement.
/// A first unlock after restart is required, including for the widget.
struct SharedKeychain: PocketVault {
    let account: String
    init(account: String = "current") { self.account = account }

    private func query() throws -> [String: Any] {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "MobileKeychainGroup") as? String,
              group.hasSuffix("com.forichok.agentnotch.mobile.shared"), !group.contains("$")
        else { throw MobileTransportError.storage }
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccessGroup as String: group,
            kSecAttrService as String: "com.forichok.agentnotch.mobile.pocket.v1",
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false
        ]
    }

    func read() throws -> SafeRecord? {
        var request = try query()
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        request[kSecReturnAttributes as String] = true
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let fields = item as? [String: Any],
              let stamp = fields[kSecAttrGeneric as String] as? Data,
              let data = fields[kSecValueData as String] as? Data else { throw MobileTransportError.storage }
        return SafeRecord(stamp: stamp, data: data)
    }

    func write(_ data: Data, replacing stamp: Data?) throws -> Bool {
        var request = try query()
        let changes: [String: Any] = [
            kSecAttrGeneric as String: Data(UUID().uuidString.utf8),
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status: OSStatus
        if let stamp {
            request[kSecAttrGeneric as String] = stamp
            status = SecItemUpdate(request as CFDictionary, changes as CFDictionary)
            if status == errSecItemNotFound { return false }
        } else {
            request.merge(changes) { _, rhs in rhs }
            status = SecItemAdd(request as CFDictionary, nil)
            if status == errSecDuplicateItem { return false }
        }
        guard status == errSecSuccess else { throw MobileTransportError.storage }
        return true
    }
}
