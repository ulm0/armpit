import SwiftUI
import AVKit

// Native AirPlay / output route picker (AVRoutePickerView). Its tappable area is just the glyph,
// so we keep a hidden instance and fire its button's action programmatically — any SwiftUI control
// can then open the system picker.
struct RoutePickerTrigger: UIViewRepresentable {
    @Binding var fire: Bool
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView(frame: .zero)
        v.prioritizesVideoDevices = false
        // invisible for real: a SwiftUI zero frame doesn't stop the UIKit button from drawing at
        // intrinsic size (the stray glyph in the sheet corner). Programmatic sendActions still works.
        v.alpha = 0
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {
        guard fire else { return }
        DispatchQueue.main.async {
            fire = false
            for sub in v.subviews { (sub as? UIButton)?.sendActions(for: .touchUpInside) }
        }
    }
}
