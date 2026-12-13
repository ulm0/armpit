import SwiftUI

// Port of src/screens/Onboarding.tsx — Welcome + Connect.

struct OnboardingView: View {
    private var m: AppModel { AppModel.shared }
    var body: some View {
        Group { if m.obStep == .welcome { WelcomeView() } else { ConnectView() } }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1) // same ceiling as the main shell (see MainView)
    }
}

private let SPECS = [("Sync", "iCloud"), ("Formats", "All"), ("Offline", "Yes")]

private struct WelcomeView: View {
    private var m: AppModel { AppModel.shared }
    var body: some View {
        let th = m.theme0
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                RoundedRectangle(cornerRadius: 5).fill(th.accent).frame(width: 64, height: 64)
                    .overlay(Icon(name: "play", size: 26, color: th.onAccent)).padding(.bottom, 28)
                mono("Armpit", 10, tracking: 3).foregroundStyle(th.accentText).padding(.bottom, 9)
                Text("your music,\nyour rules.").dataFont(40, weight: .light).tracking(-1.5)
                    .foregroundStyle(th.T.ink).padding(.bottom, 16)
                Text("A clean, fast music player. Stream, download, and scrobble your whole library — anywhere you go.")
                    .dataFont(15).foregroundStyle(th.T.muted).frame(maxWidth: 280, alignment: .leading)
                Spacer()
            }
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(SPECS, id: \.0) { sp in
                        VStack(alignment: .leading, spacing: 4) {
                            mono(sp.0, 9, tracking: 1.5).foregroundStyle(th.T.muted)
                            mono(sp.1, 11, tracking: 1).foregroundStyle(th.T.ink)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12).padding(.horizontal, 10)
                        .background(RoundedRectangle(cornerRadius: 3).fill(th.T.panel))
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.keyBorder, lineWidth: 1))
                    }
                }.padding(.bottom, 6)
                Button { m.obNext() } label: {
                    mono("Connect a server", 12, tracking: 2).foregroundStyle(th.onAccent)
                        .frame(maxWidth: .infinity).frame(height: 54).background(RoundedRectangle(cornerRadius: 3).fill(th.accent))
                }.buttonStyle(.plain)
                Button { ICloud.restoreFromCloud() } label: {
                    HStack(spacing: 9) { Icon(name: "cloud", size: 19, color: th.accentText); mono("Restore from iCloud", 12, tracking: 2).foregroundStyle(th.T.ink) }
                        .frame(maxWidth: .infinity).frame(height: 54)
                        .background(RoundedRectangle(cornerRadius: 3).fill(th.T.panel))
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.keyBorder, lineWidth: 1))
                }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 30).padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(th.T.screenBg.ignoresSafeArea())
    }
}

private struct ConnectView: View {
    private var m: AppModel { AppModel.shared }
    @State private var name = ""
    @State private var url = ""
    @State private var user = ""
    @State private var pass = ""
    var body: some View {
        let th = m.theme0
        let canConnect = !url.trimmingCharacters(in: .whitespaces).isEmpty && !user.trimmingCharacters(in: .whitespaces).isEmpty && !m.connecting
        // scrollable: ~570pt of incompressible form does not fit an iPad landscape window once the
        // keyboard takes ~370pt, and "Test & connect" ended up under it. minHeight = the container so
        // the Spacer still pins the button to the bottom when everything DOES fit.
        GeometryReader { geo in
        ScrollView { VStack(alignment: .leading, spacing: 0) {
            Button { m.obBack() } label: {
                Text("‹").dataFont(20).foregroundStyle(th.T.ink).frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 3).fill(th.T.panel)).overlay(RoundedRectangle(cornerRadius: 3).stroke(th.T.keyBorder, lineWidth: 1))
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(Text("Back"))
            displayText("connect", 34).padding(.top, 22).foregroundStyle(th.T.ink).padding(.bottom, 24)
            field("Display name", $name, ph: "optional", th: th)
            field("Server URL", $url, ph: "https://music.example.net", th: th)
            httpWarning(url, th).padding(.top, -7).padding(.bottom, 13)
            field("Username", $user, ph: "username", th: th)
            field("Password", $pass, ph: "password", secure: true, th: th)
            // AddServerSheet is unreachable until onboarding completes: without this a self-signed
            // instance is a dead end — the TLS failure has no cure on this screen
            selfSignedRow(th).padding(.bottom, 6)
            if !m.connectError.isEmpty {
                mono(m.connectError, 9.5, tracking: 0.5, upper: false, verbatim: true).foregroundStyle(th.danger).padding(.top, 2)
            }
            Spacer(minLength: 24)
            Button {
                if canConnect { Task { await m.connect(url: url, username: user, password: pass, name: name) } }
            } label: {
                mono(m.connecting ? "Connecting…" : "Test & connect", 12, tracking: 2).foregroundStyle(th.onAccent)
                    .frame(maxWidth: .infinity).frame(height: 54).background(RoundedRectangle(cornerRadius: 3).fill(th.accent)).opacity(canConnect ? 1 : 0.5)
            }.buttonStyle(.plain).padding(.bottom, 10)
                .disabled(!canConnect) // faking it with opacity announced as a normal button to VoiceOver
        }
        // type-credentials-then-return dead-ended at keyboard dismissal
        .onSubmit { if canConnect { Task { await m.connect(url: url, username: user, password: pass, name: name) } } }
        .padding(.horizontal, 30).padding(.top, 16).padding(.bottom, 24)
        .frame(maxWidth: .infinity, minHeight: geo.size.height)
        }
        }
        .background(th.T.screenBg.ignoresSafeArea())
    }

    @ViewBuilder private func field(_ label: String, _ value: Binding<String>, ph: String, secure: Bool = false, th: Theme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            mono(label, 9, tracking: 1.5).foregroundStyle(th.T.muted)
            Group {
                if secure { SecureField(NSLocalizedString(ph, comment: ""), text: value) } else { TextField(NSLocalizedString(ph, comment: ""), text: value) }
            }
            .accessibilityLabel(NSLocalizedString(label, comment: ""))
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .keyboardType(label == "Server URL" ? .URL : .default)
            // without these the password manager never offers saved Subsonic credentials
            .textContentType(label == "Server URL" ? UITextContentType.URL : label == "Username" ? .username : secure ? .password : nil)
            .dataFont(15).foregroundStyle(th.T.ink).tint(th.accentText)
            .padding(.horizontal, 14).frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 3).fill(th.T.panel))
        }.padding(.bottom, 13)
    }
}
