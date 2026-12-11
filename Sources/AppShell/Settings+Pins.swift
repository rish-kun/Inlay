import Foundation
import Pin

/// Settings ▸ Capture ▸ Pins: how a new pin starts. Each pin then keeps its own opacity and
/// click-through for as long as it is on screen.
extension Settings {
    /// A new pin's opacity, in percent (10–100).
    public var pinOpacity: Int {
        get {
            let v = store.object(forKey: "pinOpacity") as? Int ?? 100
            return min(max(v, 10), 100)
        }
        set { store(min(max(newValue, 10), 100), forKey: "pinOpacity") }
    }

    /// New pins let clicks through to the app under them.
    public var pinClickThrough: Bool {
        get { store.object(forKey: "pinClickThrough") as? Bool ?? false }
        set { store(newValue, forKey: "pinClickThrough") }
    }

    var pinDefaults: PinOptions { PinOptions(opacity: CGFloat(pinOpacity) / 100, clickThrough: pinClickThrough) }
}
