import Foundation

// Navidrome NATIVE REST API — only for what Subsonic can't do: REAL smart playlists (NSP rules on
// the playlist record, evaluated live by the server). Auth is a JWT from /auth/login (requires the
// password; token+salt won't do). The server re-signs the JWT on every response in the
// X-ND-Authorization header — roll it forward, re-login once on 401.
enum Navidrome {
    /// Native API usable for the active server (a login succeeded at connect time).
    /// Cached per server: it was two Keychain reads on every evaluation (the create-list picker
    /// asks on each render). Cleared by login and by saving/removing a server; a "no" also expires
    /// after a minute — credentials can arrive later through iCloud Keychain with no event.
    static var available: Bool {
        guard let s = AppModel.shared.server else { return false }
        if let c = availableCache, c.id == s.id, c.value || Date().timeIntervalSince(c.at) < 60 { return c.value }
        let v = Credentials.ndToken(s.id) != nil || Credentials.password(s.id) != nil
        availableCache = (s.id, v, Date())
        return v
    }
    private static var availableCache: (id: String, value: Bool, at: Date)?
    static func forgetAvailability() { availableCache = nil }

    private struct LoginResp: Decodable { let token: String }

    /// Called from connect() where the password is in hand. Fails silently on non-Navidrome servers.
    @discardableResult
    static func login(_ server: Server, password: String) async -> Bool {
        let body = try? JSONSerialization.data(withJSONObject: ["username": server.username, "password": password])
        guard let (data, resp) = try? await firstReachable(server, "/auth/login", idempotent: true, { rq in
                  rq.httpMethod = "POST"; rq.setValue("application/json", forHTTPHeaderField: "Content-Type"); rq.httpBody = body
              }),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let tok = try? JSONDecoder().decode(LoginResp.self, from: data).token else { return false }
        Credentials.setNd(server.id, password: password, token: tok)
        availableCache = nil
        return true
    }

    /// The native API rides the Subsonic client's mirror failover: the last-known-good base first
    /// (server.url alone broke every native call while the primary was down), then the others on
    /// a transport error — for a non-idempotent call (creating a playlist) only one raised before
    /// the request was sent.
    private static func firstReachable(_ s: Server, _ path: String, idempotent: Bool, _ build: (inout URLRequest) -> Void) async throws -> (Data, URLResponse) {
        let bases = activeClient?.server.id == s.id ? activeClient!.basesInOrder : s.allURLs
        var lastErr: Error = SubsonicError.badURL
        for base in bases {
            guard let url = URL(string: base + path) else { continue }
            var rq = URLRequest(url: url); build(&rq)
            do { return try await Net.session.data(for: rq) }
            catch let e as URLError where e.code != .cancelled && (idempotent || SubsonicClient.isPreSend(e)) { lastErr = e }
        }
        throw lastErr
    }

    private static func send(_ method: String, _ path: String, _ body: [String: Any], retry: Bool = true) async throws -> Data {
        guard let s = AppModel.shared.server else { throw SubsonicError.api("No server") }
        guard let tok = Credentials.ndToken(s.id) else { throw SubsonicError.api("Navidrome login required") }
        let payload = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await firstReachable(s, path, idempotent: method == "GET") { rq in
            rq.httpMethod = method
            rq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            rq.setValue("Bearer \(tok)", forHTTPHeaderField: "X-ND-Authorization")
            rq.httpBody = payload
        }
        let http = resp as? HTTPURLResponse
        if let fresh = http?.value(forHTTPHeaderField: "X-ND-Authorization")?
            .replacingOccurrences(of: "Bearer ", with: ""), !fresh.isEmpty {
            Credentials.setNdToken(s.id, fresh) // rolling refresh — keeps the 48h JWT alive forever
        }
        if http?.statusCode == 401, retry, let pw = Credentials.password(s.id) {
            guard await login(s, password: pw) else { throw SubsonicError.http(401) }
            return try await send(method, path, body, retry: false)
        }
        guard let code = http?.statusCode, (200..<300).contains(code) else { throw SubsonicError.http(http?.statusCode ?? -1) }
        return data
    }

    private struct PlaylistResp: Decodable { let id: String }
    /// Create a live server-side smart playlist; returns its playlist id (visible over Subsonic too).
    static func createSmartPlaylist(name: String, rules: [String: Any]) async throws -> String {
        let data = try await send("POST", "/api/playlist", ["name": name, "public": false, "rules": rules])
        return try JSONDecoder().decode(PlaylistResp.self, from: data).id
    }
}
