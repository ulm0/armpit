import Foundation
import Security

// Server credentials (token+salt are a permanent password-equivalent) live in the Keychain, not in
// UserDefaults / iCloud KVS. The item is marked synchronizable (iCloud Keychain), so "Restore from
// iCloud" still yields a working connection on a new device even though the synced KVS record now
// carries the server with the credential stripped.
enum Credentials {
    private static let service = "com.ulm0.armpit.server"

    private static func baseQuery(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: kSecAttrSynchronizableAny]
    }

    #if os(tvOS) || os(watchOS)
    // tvOS/watchOS: device-local items only (on tvOS in the app group the Top Shelf extension shares;
    // it reads token+salt here instead of from the group's plist). Never synchronizable: TV and watch
    // sign into the phone's servers under the phone's ids, so a synced item is the phone's, and
    // rewriting or deleting it here would reach the phone through iCloud Keychain.
    private static let tvGroup = "group.com.ulm0.armpit.tv"
    private static func localQuery(_ account: String) -> [String: Any] {
        var q = baseQuery(account)
        q[kSecAttrSynchronizable as String] = false
        #if os(tvOS)
        q[kSecAttrAccessGroup as String] = tvGroup
        #endif
        return q
    }
    // set once the local item is authoritative for an id (written, migrated or deleted): from then on
    // a local miss means signed out, and the legacy synced item must not come back. In the app
    // group so the Top Shelf extension honours it too.
    #if os(tvOS)
    private static let localMarks = UserDefaults(suiteName: tvGroup) ?? .standard
    #else
    private static let localMarks = UserDefaults.standard
    #endif
    private static func markLocal(_ id: String) { localMarks.set(true, forKey: "kcLocal.\(id)") }
    private static func isLocal(_ id: String) -> Bool { localMarks.bool(forKey: "kcLocal.\(id)") }
    #endif

    static func store(_ server: Server) {
        guard !server.token.isEmpty, !server.salt.isEmpty else { return }
        var kv = readKV(server.id) ?? [:] // keep p/nd (Navidrome native creds) across re-stores
        kv["t"] = server.token; kv["s"] = server.salt
        kv["k"] = server.apiKey.flatMap { $0.isEmpty ? nil : $0 } // nil removes a dropped key
        writeKV(server.id, kv)
    }

    private static func readKV(_ id: String) -> [String: String]? {
        #if os(tvOS) || os(watchOS)
        if let kv = copyKV(localQuery(id)) { return kv }
        // one-time migration: older builds wrote a synchronizable item. Copy it into the local one
        // (read only, never modified or deleted: it may be the phone's)
        guard !isLocal(id), let legacy = copyKV(baseQuery(id)) else { return nil }
        writeKV(id, legacy)
        return legacy
        #else
        return copyKV(baseQuery(id))
        #endif
    }
    private static func copyKV(_ query: [String: Any]) -> [String: String]? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode([String: String].self, from: data)
    }
    private static func writeKV(_ id: String, _ kv: [String: String]) {
        guard let data = try? JSONEncoder().encode(kv) else { return }
        #if os(tvOS) || os(watchOS)
        // update-then-add: no window where the item is missing (Top Shelf may read concurrently)
        let attrs: [String: Any] = [kSecValueData as String: data,
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        var st = SecItemUpdate(localQuery(id) as CFDictionary, attrs as CFDictionary)
        if st == errSecItemNotFound { st = SecItemAdd(localQuery(id).merging(attrs) { $1 } as CFDictionary, nil) }
        // only a stored item is authoritative: marking after a failed write (e.g. -34018, missing
        // entitlement) would block the legacy fallback with nothing stored — the credential lost
        if st == errSecSuccess { markLocal(id) }
        #else
        // update in place: delete-then-add lost the credential whenever the add failed (locked
        // device, keychain error) — the next launch came up signed out
        let st = SecItemUpdate(baseQuery(id) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard st == errSecItemNotFound else { return }
        var add = baseQuery(id)
        add[kSecAttrSynchronizable as String] = true
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
        #endif
    }

    // Navidrome NATIVE API credentials: the password (needed for /auth/login — token+salt can't
    // authenticate the native API) and the rolling JWT. Same synchronizable item as token+salt.
    static func setNd(_ id: String, password: String, token: String) {
        var kv = readKV(id) ?? [:]; kv["p"] = password; kv["nd"] = token; writeKV(id, kv)
    }
    static func setNdToken(_ id: String, _ token: String) {
        // called on every native response (rolling JWT) — most carry the same token: skip the write
        var kv = readKV(id) ?? [:]
        guard kv["nd"] != token else { return }
        kv["nd"] = token; writeKV(id, kv)
    }
    static func password(_ id: String) -> String? { readKV(id)?["p"] }
    static func ndToken(_ id: String) -> String? { readKV(id)?["nd"] }

    /// Fill token/salt from the Keychain when the persisted/synced record was sanitized.
    static func attach(_ server: Server) -> Server {
        guard server.token.isEmpty || server.salt.isEmpty else { return server }
        guard let kv = readKV(server.id) else { return server }
        var s = server
        s.token = kv["t"] ?? ""
        s.salt = kv["s"] ?? ""
        s.apiKey = kv["k"]
        return s
    }

    static func delete(_ server: Server?) {
        guard let server else { return }
        #if os(tvOS) || os(watchOS)
        SecItemDelete(localQuery(server.id) as CFDictionary) // local only: see localQuery
        markLocal(server.id) // signed out: the legacy synced item must not be migrated back
        #else
        SecItemDelete(baseQuery(server.id) as CFDictionary)
        #endif
    }

    /// What gets written to UserDefaults / iCloud KVS: the server minus its credential.
    static func sanitized(_ server: Server?) -> Server? {
        guard var s = server else { return nil }
        s.token = ""; s.salt = ""; s.apiKey = nil
        return s
    }
}
