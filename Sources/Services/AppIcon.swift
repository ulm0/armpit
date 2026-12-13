import UIKit

// Port of src/services/appIcon.ts — dynamic alternate app icon by (accent, theme).
// Orange+Light is the primary icon (nil). Alert suppression handled by IconAlertShim.

enum AppIcon {
    static func iconName(accentHex: String, theme: String) -> String? {
        let name = ACCENTS.first { $0.hex.lowercased() == accentHex.lowercased() }?.name ?? "Orange"
        let t = theme == "dark" ? "Dark" : "Light"
        if name == "Orange" && t == "Light" { return nil } // primary AppIcon
        return "AppIcon-\(name)\(t)"
    }

    static func apply(accentHex: String, theme: String) {
        guard UIApplication.shared.supportsAlternateIcons else { return }
        let target = iconName(accentHex: accentHex, theme: theme)
        if UIApplication.shared.alternateIconName == target { return } // already active → no alert
        // armed BEFORE the call: UIKit may present its notice before this completion runs
        IconAlertShim.suppressNext()
        UIApplication.shared.setAlternateIconName(target) { err in
            if err != nil { Task { @MainActor in IconAlertShim.disarm() } } // failed: no notice is coming
        }
    }
}
