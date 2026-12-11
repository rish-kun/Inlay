import Annotations
import CoreGraphics
import Imaging
import Layouts

/// The layout window's Devices mode: the images shown on devices (a laptop and a phone, phones side
/// by side…) by `DeviceScene`, instead of laid out as tiles. The background, aspect and shadow are
/// the layout's own, so switching modes keeps them.
struct LayoutDeviceOptions: Hashable, Sendable {
    /// Devices was picked in the layout-type picker.
    var on = false
    var preset: DeviceScene.Preset = .auto
    /// One turn for every device, so they recede together, as if photographed from one side.
    var perspective: DeviceScene.Perspective = .none
}

/// One image's device, chosen by selecting it in the tray.
struct LayoutDeviceChoice: Hashable, Sendable {
    /// nil: from the picture's shape (`LayoutDevices.suggestedKind`).
    var kind: DeviceFrame.Kind?
    var finish: DeviceFrame.Finish = .silver
    /// Degrees, clockwise.
    var tilt: CGFloat = 0
}

enum LayoutDevices {
    /// More than this many devices make a crowd, not a picture (as `inlay mockup`'s limit); the
    /// rest of the images wait in the tray.
    static let maxImages = 6

    /// The scenes in the picker, in its order.
    static let presets: [DeviceScene.Preset] = [.auto, .single, .laptopPhone, .tabletPhone, .laptopTabletPhone, .sideBySide, .staircase, .rise]

    static func title(_ p: DeviceScene.Preset) -> String {
        switch p {
        case .auto: "Auto"
        case .single: "Single"
        case .laptopPhone: "Laptop and phone"
        case .tabletPhone: "Tablet and phone"
        case .laptopTabletPhone: "Laptop, tablet and phone"
        case .sideBySide: "Side by side"
        case .staircase: "Staircase"
        case .rise: "Rise"
        }
    }

    /// The device a picture of `size` looks like: a tall one a phone, a 3:4 one a tablet, else a
    /// laptop. The same thresholds as `inlay mockup --device auto`, so the two agree.
    static func suggestedKind(_ size: CGSize) -> DeviceFrame.Kind {
        let a = size.width / max(size.height, 1)
        if a < 0.62 { return .phone }
        if a < 0.85 { return .tablet }
        return .laptop
    }

    static func kind(_ choice: LayoutDeviceChoice, for image: CGImage) -> DeviceFrame.Kind {
        choice.kind ?? suggestedKind(CGSize(width: image.width, height: image.height))
    }

    /// The scene for `images` (at most `maxImages` are used), each on its chosen device.
    static func scene(_ images: [LayoutImage], choices: [LayoutDeviceChoice], devices: LayoutDeviceOptions, options: LayoutOptions) -> DeviceScene {
        let shots = zip(images, choices).prefix(maxImages).map { img, c in
            DeviceScene.Shot(image: img.image, device: DeviceFrame(kind(c, for: img.image), finish: c.finish),
                             pose: DeviceScene.Pose(tilt: c.tilt, perspective: devices.perspective), pointScale: img.scale)
        }
        let background: DeviceScene.Background = if case .fill(let f) = options.background { .fill(f) } else { .transparent }
        return DeviceScene(shots: shots, preset: devices.preset, background: background, aspect: options.aspect.ratio, shadow: options.shadow)
    }

    /// The finished picture's pixels per point: the sharpest of the images' (as `inlay mockup`).
    static func scale(_ images: [LayoutImage]) -> CGFloat {
        max(1, images.prefix(maxImages).map(\.scale).max() ?? 1)
    }

    /// `scene` drawn no larger than `fit` pixels on its long side, for the live preview.
    static func preview(_ scene: DeviceScene, fit: CGFloat) -> CGImage? {
        var s = scene
        let canvas = s.layout().canvas
        let k = min(1, fit / max(canvas.width, canvas.height, 1))
        s.width = max(1, Int((canvas.width * k).rounded()))
        return s.render()?.image
    }
}
