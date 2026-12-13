import SwiftUI

// Edit the connected server without re-onboarding: rename, move URL/user, optional new password
// (blank keeps the stored token — rename-only never asks for it), self-signed trust.
// Save = ping-validate → TVCreds.store (keychain + active client + trust) → CloudServer.push
// so the phone and other devices pick the change up.

struct TVServerEdit: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var url: String
    @State private var username: String
    @State private var password = ""
    @State private var selfSigned: Bool
    @State private var busy = false
    @State private var error = ""
    @State private var editing: Field?
    private enum Field: Hashable { case name, url, user, pass }
    private let current: Server // full record (token+salt attached) — reused when the password stays blank

    init() {
        let stored = (UserDefaults.standard.data(forKey: "server").flatMap { try? JSONDecoder().decode(Server.self, from: $0) })
            ?? activeClient?.server
            ?? Server(id: "tv", name: "", url: "", username: "", token: "", salt: "")
        let full = TVCreds.migrated(Credentials.attach(stored))
        current = full
        _name = State(initialValue: full.name)
        _url = State(initialValue: full.url)
        _username = State(initialValue: full.username)
        _selfSigned = State(initialValue: full.selfSigned == true)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                TVTitle("Server", "edit")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 20)

                field("Name", text: $name, id: .name)
                field("Server URL", text: $url, isURL: true, id: .url)
                field("Username", text: $username, id: .user)
                field("Password (blank keeps current)", text: $password, secure: true, id: .pass)

                // flat TE toggle row: label + square marker + ON/OFF (no system capsule)
                Button { selfSigned.toggle() } label: {
                    HStack {
                        Text("Allow self-signed certificate")
                            .font(.system(size: 28))
                            .foregroundStyle(TE.ink)
                        Spacer(minLength: 0)
                        HStack(spacing: 12) {
                            Rectangle().fill(selfSigned ? TE.accent : TE.hair).frame(width: 10, height: 10)
                            Text(verbatim: selfSigned ? "ON" : "OFF")
                                .font(tvMono(22))
                                .foregroundStyle(selfSigned ? TE.accentText : TE.muted)
                        }
                    }
                    .padding(.horizontal, 24)
                    .frame(height: 72)
                }
                .buttonStyle(TEButtonStyle(scale: 1.02))

                Button(action: save) {
                    Group {
                        if busy {
                            ProgressView().tint(TE.onAccent)
                        } else {
                            Text("Save")
                                .font(tvMono(22)).textCase(.uppercase)
                                .foregroundStyle(TE.onAccent)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 68)
                }
                .buttonStyle(TEAccentButtonStyle())
                .disabled(busy)
                .padding(.top, 12)

                if !error.isEmpty {
                    Text(verbatim: error)
                        .font(tvMono(22))
                        .foregroundStyle(TE.danger)
                        .padding(.top, 12)
                }
            }
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        }
        .scrollClipDisabled()
        .teScreen()
    }

    private func field(_ placeholder: String, text: Binding<String>, secure: Bool = false,
                       isURL: Bool = false, id: Field) -> some View {
        TEField(placeholder: placeholder, text: text, secure: secure, isURL: isURL, id: id, editing: $editing)
    }

    private func save() {
        guard !busy else { return }
        guard let clean = sanitizedServerURL(url) else { error = String(localized: "Enter a valid server URL"); return }
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty else { error = String(localized: "Enter username and password"); return }
        // the stored token is derived from the OLD user's password — a new username needs its password
        guard user == current.username || !password.isEmpty else {
            error = String(localized: "New username — enter its password"); return
        }
        busy = true; error = ""
        let (salt, token) = password.isEmpty ? (current.salt, current.token) : makeToken(password)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let srv = Server(id: current.id.isEmpty ? "tv" : current.id,
                         name: trimmed.isEmpty ? (URL(string: clean)?.host ?? clean) : trimmed,
                         url: clean, username: user, token: token, salt: salt,
                         // keep the phone-pushed failover mirrors unless the URL moved (stale then)
                         urls: clean == current.url ? current.urls : nil, selfSigned: selfSigned,
                         // the phone-set API key belongs to this url+user; a TV edit must not silently drop it
                         apiKey: clean == current.url && user == current.username ? current.apiKey : nil)
        Net.updateTrust(host: URL(string: clean)?.host, allow: selfSigned)
        Net.resetPins(srv) // saving the server accepts its (possibly regenerated) cert
        Task {
            do {
                try await SubsonicClient(srv).ping()
                TVCreds.store(srv)
                await CloudServer.push(srv, password: password.isEmpty ? nil : password)
                dismiss()
            } catch {
                Net.updateTrust(server: current) // roll back the speculative trust (every mirror, its own flag)
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}
