import UIKit
import ObjectiveC

// Port of the ArmpitIcon.m alert-suppression swizzle: swallow the system "You've changed the
// icon" alert when icon-sync is on. Scoped by a one-shot flag reset shortly after.

enum IconAlertShim {
    private static var armed = false
    private static var installed = false

    static func suppressNext() {
        // arm for EVERY programmatic icon change (the original ArmpitIcon.m did): the reset back to
        // the default icon when iconSync turns off also triggers the system alert
        install()
        armed = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { armed = false }
    }

    private static func install() {
        guard !installed else { return }
        installed = true
        let cls = UIViewController.self
        let original = #selector(UIViewController.present(_:animated:completion:))
        let swizzled = #selector(UIViewController.armpit_present(_:animated:completion:))
        if let o = class_getInstanceMethod(cls, original), let s = class_getInstanceMethod(cls, swizzled) {
            method_exchangeImplementations(o, s)
        }
    }

    static var isArmed: Bool { armed }
    static func disarm() { armed = false }

    /// The system's icon-change notice, not just any alert raised in the window: a plain alert
    /// (at most one action) whose title/message names this app ("You have changed the icon for
    /// “Armpit”." in every locale). The app's own alerts never name the app.
    static func isIconAlert(_ a: UIAlertController) -> Bool {
        let name = (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? "Armpit"
        return isIconAlert(title: a.title, message: a.message, style: a.preferredStyle, actions: a.actions.count, appName: name)
    }
    nonisolated static func isIconAlert(title: String?, message: String?, style: UIAlertController.Style,
                                        actions: Int, appName: String) -> Bool {
        guard style == .alert, actions <= 1, !appName.isEmpty else { return false }
        return (title ?? "").contains(appName) || (message ?? "").contains(appName)
    }
}

extension UIViewController {
    @objc func armpit_present(_ vc: UIViewController, animated: Bool, completion: (() -> Void)?) {
        // swallow ONLY the icon-change alert while armed (matched, not just any UIAlertController),
        // and disarm on that swallow
        if IconAlertShim.isArmed, let a = vc as? UIAlertController, IconAlertShim.isIconAlert(a) {
            IconAlertShim.disarm(); completion?(); return
        }
        armpit_present(vc, animated: animated, completion: completion) // calls original (swapped)
    }
}
