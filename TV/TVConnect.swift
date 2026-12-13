import SwiftUI

// Sign-in screen — creds are entered once on the TV (no companion app, no iCloud Keychain for
// third-party tvOS apps).
struct TVConnect: View {
    var onConnected: () -> Void
    var autoCloud = true // false after an explicit sign-out — don't instantly reconnect from iCloud

    @State private var url = ""
    @State private var username = ""
    @State private var password = ""
    @State private var selfSigned = false
    @State private var busy = false
    @State private var error = ""
    @State private var editing: Field?
    private enum Field: Hashable { case url, user, pass }

    private enum Step { case welcome, form }
    @State private var step: Step = .welcome
    @State private var cloudStatus = ""
    @State private var cloud: CloudServer.Fetched?

    var body: some View {
        VStack(spacing: 0) {
            if step == .welcome { welcome } else { formHeader; form }

            if !error.isEmpty {
                Text(error)
                    .font(.custom("JetBrainsMono-Regular", size: 22))
                    .foregroundStyle(TE.danger)
                    .padding(.top, 24)
            }
        }
        .frame(maxWidth: 900)
        .teScreen()
        // Menu on the form used to quit the app mid-typing (no NavigationStack above this view).
        // Conditional on purpose: swallowing Menu on the welcome step too would trap the user.
        .onExitCommand(perform: step == .form ? { error = ""; step = .welcome } : nil)
        .task { if autoCloud { await checkCloud() } else { cloudStatus = String(localized: "signed out — check iCloud again or connect manually") } }
    }

    private var formHeader: some View {
        VStack(spacing: 0) {
            Text(verbatim: "ARMPIT")
                .font(.custom("JetBrainsMono-Regular", size: 54))
                .foregroundStyle(TE.ink)
            Rectangle().fill(TE.accent).frame(width: 56, height: 6)
                .padding(.top, 14)
            Text("Connect to your server")
                .font(.custom("JetBrainsMono-Regular", size: 22))
                .textCase(.uppercase)
                .foregroundStyle(TE.muted)
                .padding(.top, 18)
        }
    }

    // the phone's welcome screen, scaled for the room: accent play square, mono eyebrow,
    // light hero type, then the same two choices (connect / restore from iCloud)
    private var welcome: some View {
        VStack(alignment: .leading, spacing: 0) {
            RoundedRectangle(cornerRadius: 5).fill(TE.accent).frame(width: 108, height: 108) // ≤5pt: DESIGN Small Corner Rule
                .overlay(Icon(name: "play", size: 44, color: TE.onAccent))
                .accessibilityHidden(true)
                .padding(.bottom, 40)
            Text(verbatim: "ARMPIT")
                .font(.custom("JetBrainsMono-Regular", size: 22)).tracking(6)
                .foregroundStyle(TE.accentText).padding(.bottom, 14)
            Text("your music,\nyour rules.")
                .font(.system(size: 72, weight: .light)).tracking(-2)
                .foregroundStyle(TE.ink).padding(.bottom, 22)
            Text("A clean, fast music player. Stream and scrobble your whole library — on the big screen.")
                .font(.system(size: 26)).foregroundStyle(TE.muted)
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.bottom, 48)

            VStack(spacing: 16) {
                Button { error = ""; step = .form } label: {
                    Text("Connect a server")
                        .font(.custom("JetBrainsMono-Regular", size: 22)).textCase(.uppercase)
                        .foregroundStyle(TE.onAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 72)
                }
                .buttonStyle(TEAccentButtonStyle())

                Button { restoreFromCloud() } label: {
                    VStack(spacing: 6) {
                        Group {
                            if busy { ProgressView().tint(TE.accentText) }
                            else {
                                HStack(spacing: 12) {
                                    Icon(name: "cloud", size: 28, color: TE.accentText).accessibilityHidden(true)
                                    Text("Restore from iCloud")
                                        .font(.custom("JetBrainsMono-Regular", size: 22)).textCase(.uppercase)
                                        .foregroundStyle(TE.ink)
                                }
                            }
                        }
                        Text(cloudStatus.isEmpty ? String(localized: "checking iCloud…") : cloudStatus)
                            .font(tvMono(22))
                            .foregroundStyle(TE.muted)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 92)
                }
                .buttonStyle(TEButtonStyle(scale: 1.02))
                .disabled(busy)
            }
        }
    }

    private func checkCloud() async {
        guard await CloudServer.accountAvailable() else {
            cloudStatus = String(localized: "this Apple TV isn't signed into iCloud"); return
        }
        if let f = await CloudServer.fetch() {
            cloud = f
            cloudStatus = String(localized: "found \(f.server.name) · \(f.server.username)")
        } else {
            cloudStatus = String(localized: "no server in iCloud yet — sign in on your iPhone first")
        }
    }

    private func restoreFromCloud() {
        guard !busy else { return }
        busy = true // before the await: a second press must not start a second restore
        Task {
            cloud = nil
            await checkCloud() // the phone may have switched server since this screen opened
            guard let f = cloud else { busy = false; return } // status line already explains why
            error = ""
            Net.updateTrust(server: f.server)
            Net.resetPins(f.server) // signing in is the user's go to accept the server's current cert
            do {
                try await SubsonicClient(f.server).ping()
                TVCreds.store(f.server)
                onConnected()
            } catch {
                Net.updateTrust(host: nil, allow: false)
                self.error = String(localized: "Found your server in iCloud but couldn't reach it") + " — " + error.localizedDescription
            }
            busy = false
        }
    }

    private var form: some View {
            VStack(spacing: 16) {
                teField("Server URL", text: $url, isURL: true, id: .url)
                teField("Username", text: $username, id: .user)
                teField("Password", text: $password, secure: true, id: .pass)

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
                                .font(.custom("JetBrainsMono-Regular", size: 22))
                                .foregroundStyle(selfSigned ? TE.accentText : TE.muted)
                        }
                    }
                    .padding(.horizontal, 24)
                    .frame(height: 72)
                }
                .buttonStyle(TEButtonStyle(scale: 1.02))

                Button(action: connect) {
                    Group {
                        if busy {
                            ProgressView().tint(TE.onAccent)
                        } else {
                            Text("Connect")
                                .font(.custom("JetBrainsMono-Regular", size: 22))
                                .textCase(.uppercase)
                                .foregroundStyle(TE.onAccent)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 68)
                }
                .buttonStyle(TEAccentButtonStyle())
                .disabled(busy)
                .padding(.top, 12)

                Button { error = ""; step = .welcome } label: {
                    Text("Back")
                        .font(.custom("JetBrainsMono-Regular", size: 22)).textCase(.uppercase)
                        .foregroundStyle(TE.muted)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                }
                .buttonStyle(TEButtonStyle(scale: 1.01))
            }
            .padding(.top, 44)
    }

    private func teField(_ placeholder: String, text: Binding<String>, secure: Bool = false,
                         isURL: Bool = false, id: Field) -> some View {
        TEField(placeholder: placeholder, text: text, secure: secure, isURL: isURL, id: id, editing: $editing)
    }

    private func connect() {
        guard !busy else { return }
        guard let clean = sanitizedServerURL(url) else { error = String(localized: "Enter a valid server URL"); return }
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty, !password.isEmpty else { error = String(localized: "Enter username and password"); return }
        busy = true; error = ""
        let (salt, token) = makeToken(password) // password never stored — only the derived token+salt
        // fixed id: single-server app; re-connecting overwrites the same keychain item
        let srv = Server(id: "tv", name: URL(string: clean)?.host ?? clean, url: clean, username: user, token: token, salt: salt,
                         selfSigned: selfSigned)
        Net.updateTrust(host: URL(string: clean)?.host, allow: selfSigned)
        Net.resetPins(srv)
        Task {
            do {
                try await SubsonicClient(srv).ping()
                TVCreds.store(srv)
                onConnected()
            } catch {
                Net.updateTrust(host: nil, allow: false) // roll back the speculative trust
                self.error = error.localizedDescription
            }
            busy = false
        }
    }

}

/// normalize user-typed server URLs: trim, default https://, drop trailing slashes (TVServerEdit too)
func sanitizedServerURL(_ raw: String) -> String? {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !s.isEmpty else { return nil }
    if !s.contains("://") { s = "https://" + s }
    while s.hasSuffix("/") { s.removeLast() }
    guard let u = URL(string: s), u.host != nil else { return nil }
    return s
}

/// Flat TE field: tvOS draws an unremovable system lozenge (white capsule when focused) for both
/// SwiftUI TextField and UIKit UITextField, so the visible field is a flat TE button row — focus =
/// accent border via TEButtonStyle — and a 1pt invisible text field summons the fullscreen keyboard.
/// Shared by TVConnect and TVServerEdit.
struct TEField<ID: Hashable>: View {
    let placeholder: String
    @Binding var text: String
    var secure = false
    var isURL = false
    let id: ID
    @Binding var editing: ID?

    var body: some View {
        let name = NSLocalizedString(placeholder, comment: "")
        // DESIGN Inputs: a persistent mono label above the field — the placeholder vanished once typed
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: name).font(tvMono(22)).textCase(.uppercase).tracking(1.5).foregroundStyle(TE.muted)
                .accessibilityHidden(true) // the field carries it as its label
            field(name)
        }
    }

    private func field(_ name: String) -> some View {
        Button { editing = id } label: {
            HStack {
                if text.isEmpty {
                    Text(verbatim: name).foregroundStyle(TE.muted)
                } else {
                    Text(verbatim: secure ? String(repeating: "•", count: text.count) : text)
                        .foregroundStyle(TE.ink)
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 28))
            .lineLimit(1)
            .padding(.horizontal, 24)
            .frame(height: 72)
        }
        .buttonStyle(TEButtonStyle(scale: 1.02))
        .accessibilityLabel(Text(verbatim: name))
        // a secure field never reads back its bullets; others read the typed value
        .accessibilityValue(Text(verbatim: secure ? "" : text))
        .background(
            HiddenEntry(label: placeholder, text: $text, secure: secure, isURL: isURL,
                        editing: Binding(get: { editing == id }, set: { editing = $0 ? id : nil }))
                .frame(width: 1, height: 1)
                .opacity(0.02)
        )
    }
}

// Invisible 1pt UITextField that programmatically summons the tvOS fullscreen keyboard.
// It never joins the focus system (canBecomeFocused = false) so it can't paint the white capsule;
// `editing` flips true → becomeFirstResponder → system keyboard; end of editing writes back `text`.
// Internal: TVSearch reuses it for the search field.
struct HiddenEntry: UIViewRepresentable {
    let label: String
    @Binding var text: String
    var secure = false
    var isURL = false
    @Binding var editing: Bool

    func makeUIView(context: Context) -> UITextField {
        let tf = NonFocusableTextField()
        tf.isSecureTextEntry = secure
        tf.autocorrectionType = .no
        tf.autocapitalizationType = .none
        if isURL { tf.keyboardType = .URL; tf.textContentType = .URL }
        tf.placeholder = NSLocalizedString(label, comment: "")
        tf.delegate = context.coordinator
        return tf
    }

    func updateUIView(_ tf: UITextField, context: Context) {
        context.coordinator.parent = self
        if editing, !tf.isFirstResponder {
            tf.text = text
            DispatchQueue.main.async { tf.becomeFirstResponder() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: HiddenEntry
        init(_ p: HiddenEntry) { parent = p }
        func textFieldDidEndEditing(_ tf: UITextField) {
            parent.text = tf.text ?? ""
            parent.editing = false
        }
    }
}

private final class NonFocusableTextField: UITextField {
    override var canBecomeFocused: Bool { false }
}

// Credentials for standalone TV playback (mirror of WatchCreds): token+salt in the Keychain,
// the sanitized server record in UserDefaults — tvOS defaults quota is ~500KB, so ONLY this
// small record goes there, nothing else.
enum TVCreds {
    /// The server's own selfSigned flag rides in the stored record (per server).
    static func store(_ srv: Server) {
        // the id changed ("tv" → url, or a switch to another server): the previous id's local
        // credential would otherwise linger in the keychain forever
        let prev = UserDefaults.standard.data(forKey: "server").flatMap { try? JSONDecoder().decode(Server.self, from: $0) }
        Credentials.store(srv)
        // only once the new credential reads back: a failed store keeps the old item for a retry
        if let prev, prev.id != srv.id, let bare = Credentials.sanitized(srv), !Credentials.attach(bare).token.isEmpty {
            Credentials.delete(prev)
        }
        UserDefaults.standard.set(try? JSONEncoder().encode(Credentials.sanitized(srv)), forKey: "server")
        TVPrefs.shared.server = Credentials.sanitized(srv)
        UserDefaults.standard.removeObject(forKey: "selfSigned") // legacy global: the record carries it now
        mirrorToGroup(srv)
        apply(srv)
    }
    /// legacy global flag (before per-server): a stored record without its own flag takes it
    static func migrated(_ srv: Server) -> Server { srv.trusting(legacy: UserDefaults.standard.bool(forKey: "selfSigned")) }

    static func hydrate() {
        guard let data = UserDefaults.standard.data(forKey: "server"),
              let srv = try? JSONDecoder().decode(Server.self, from: data) else { return }
        let full = migrated(Credentials.attach(srv))
        mirrorToGroup(full)
        apply(full)
    }

    // Top Shelf hand-off: the server record WITHOUT token+salt goes to the shared app-group
    // defaults (a plain plist); the extension reads the credential from the keychain item in the
    // same group (Credentials.attach). Overwrites the full record older builds stored here.
    private static func mirrorToGroup(_ srv: Server) {
        guard !srv.token.isEmpty, let g = UserDefaults(suiteName: "group.com.ulm0.armpit.tv") else { return }
        g.set(try? JSONEncoder().encode(Credentials.sanitized(srv)), forKey: "server")
        g.removeObject(forKey: "selfSigned") // legacy global: the record carries it now
    }

    private static func apply(_ srv: Server) {
        guard !srv.token.isEmpty else { return }
        setActiveClient(srv)
        Net.updateTrust(server: srv)
    }

    /// Sign out: delete the keychain credential + defaults record, drop the client and trust.
    static func wipe() {
        if let data = UserDefaults.standard.data(forKey: "server"),
           let srv = try? JSONDecoder().decode(Server.self, from: data) {
            // local item only: a legacy synchronizable item is left on purpose — if tvOS synced it, it
            // is the phone's credential; markLocal (in delete) already stops it from migrating back
            Credentials.delete(srv)
        }
        UserDefaults.standard.removeObject(forKey: "server")
        TVPrefs.shared.server = nil
        UserDefaults.standard.removeObject(forKey: "selfSigned")
        if let g = UserDefaults(suiteName: "group.com.ulm0.armpit.tv") {
            g.removeObject(forKey: "server"); g.removeObject(forKey: "selfSigned")
        }
        activeClient = nil
        Net.updateTrust(host: nil, allow: false)
    }
}
