import CloudKit

// Cross-device server sync via the CloudKit private database (the Infuse approach) — the only
// iCloud channel tvOS gives third-party apps. Plain fields carry the address; the credential
// fields (token/salt/password) ride encryptedValues, which are end-to-end encrypted.
enum CloudServer {
    private static let container = CKContainer(identifier: "iCloud.com.ulm0.armpit")
    private static let recordID = CKRecord.ID(recordName: "primary-server")

    /// Phone side: push on every successful sign-in / server switch. Best-effort — no iCloud
    /// account, no sync. `all` = every configured server (full creds, E2E field) so the TV can
    /// offer switching; empty leaves the existing list untouched.
    /// false = not saved (fetch error other than "no record yet", or the save itself failed)
    @discardableResult
    static func push(_ server: Server, all: [Server] = [], password: String?) async -> Bool {
        let db = container.privateCloudDatabase
        // a fresh record only when none exists: on any other fetch error (offline, throttled) a
        // blank one would replace the stored server list with this single server
        let rec: CKRecord
        do { rec = try await db.record(for: recordID) }
        catch let e as CKError where e.code == .unknownItem { rec = CKRecord(recordType: "Server", recordID: recordID) }
        catch { return false }
        rec["url"] = server.url
        rec["urls"] = server.urls // failover mirrors ride along (nil clears)
        rec["name"] = server.name
        rec["username"] = server.username
        rec["selfSigned"] = server.selfSigned == true ? 1 : 0 // legacy single flag for older TVs; serversJson carries each one
        rec.encryptedValues["token"] = server.token
        rec.encryptedValues["salt"] = server.salt
        rec.encryptedValues["apiKey"] = server.apiKey // set or clear, E2E like the token
        // set OR CLEAR: reusing the record must not leave the previous server's password
        // paired with the new server's address
        if let password, !password.isEmpty { rec.encryptedValues["password"] = password }
        else { rec.encryptedValues["password"] = nil }
        if !all.isEmpty, let data = try? JSONEncoder().encode(all), let json = String(data: data, encoding: .utf8) {
            rec.encryptedValues["serversJson"] = json // tokens+salts inside — must stay E2E
        }
        // changedKeys: a phone/TV write racing ours must not fail the whole save on a stale tag
        guard let r = try? await db.modifyRecords(saving: [rec], deleting: [], savePolicy: .changedKeys),
              case .success? = r.saveResults[recordID] else { return false }
        return true
    }

    struct Fetched { let server: Server; let password: String? }
    /// TV side: pick up the phone's sign-in. nil = no record / no iCloud account.
    static func fetch() async -> Fetched? {
        guard let rec = try? await container.privateCloudDatabase.record(for: recordID) else { return nil }
        return primary(rec)
    }
    /// The record's apiKey field may be a leftover: a phone build without API keys rewrites url and
    /// token but never touches it, so a key for the PREVIOUS server would ride along to this one's
    /// URL. Trust it only when the server list (written in the same push) has it for this url.
    /// Matched on url AND username: two accounts on one URL each have their own key.
    static func vouchedKey(_ key: String?, url: String, user: String, serversJson: String?) -> String? {
        guard let key, let json = serversJson,
              let list = try? JSONDecoder().decode([Server].self, from: Data(json.utf8)),
              list.contains(where: { $0.url == url && $0.username == user && $0.apiKey == key }) else { return nil }
        return key
    }
    private static func primary(_ rec: CKRecord) -> Fetched? {
        guard let url = rec["url"] as? String, let user = rec["username"] as? String,
              let token = rec.encryptedValues["token"] as? String,
              let salt = rec.encryptedValues["salt"] as? String,
              !token.isEmpty, !salt.isEmpty else { return nil }
        let srv = Server(id: url, name: rec["name"] as? String ?? url, url: url,
                         username: user, token: token, salt: salt,
                         urls: rec["urls"] as? [String], selfSigned: (rec["selfSigned"] as? Int ?? 0) == 1,
                         apiKey: vouchedKey(rec.encryptedValues["apiKey"] as? String, url: url, user: user,
                                            serversJson: rec.encryptedValues["serversJson"] as? String))
        return Fetched(server: srv, password: rec.encryptedValues["password"] as? String)
    }

    /// TV side: every server the phone knows (for the switch-server screen). Empty = old phone
    /// app / no record; the TV falls back to the single primary from fetch().
    static func fetchAll() async -> [Server] {
        guard let rec = try? await container.privateCloudDatabase.record(for: recordID) else { return [] }
        guard let json = rec.encryptedValues["serversJson"] as? String,
              let list = try? JSONDecoder().decode([Server].self, from: Data(json.utf8)) else {
            return primary(rec).map { [$0.server] } ?? [] // same fetch: the single primary
        }
        // an older phone's list has no per-server flag: its single record flag applied to all
        let legacy = (rec["selfSigned"] as? Int ?? 0) == 1
        return list.filter { !$0.token.isEmpty }.map { $0.trusting(legacy: legacy) }
    }

    static func wipe() async {
        _ = try? await container.privateCloudDatabase.deleteRecord(withID: recordID)
    }

    /// Is this device signed into iCloud at all? (drives onboarding guidance on the TV)
    static func accountAvailable() async -> Bool {
        (try? await container.accountStatus()) == .available
    }
}
