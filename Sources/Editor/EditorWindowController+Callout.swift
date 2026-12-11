import AppKit
import Annotations
import CoreGraphics

extension EditorWindowController {
    /// The base image's busyness, built once per image (a turn or rasterize makes a new one).
    public var calloutMap: DetailMap? {
        let id = ObjectIdentifier(baseImage)
        if let cache = calloutMapCache, cache.image == id { return cache.map }
        guard let map = DetailMap(baseImage) else { return nil }
        calloutMapCache = (id, map)
        return map
    }

    /// ⌥-scrolling with a magnifier selected: its zoom follows the scroll, finely on a trackpad and a
    /// notch at a time on a wheel, within its range (`MagnifierCallout.zoomed`). One gesture is one
    /// undo step: a trackpad's from touch to lift, a wheel's notches while they keep coming. The
    /// momentum after the fingers lift is ignored, so the zoom stops where the user left it.
    /// False when nothing that zooms is selected: then the canvas scrolls as usual.
    @discardableResult
    func zoomSelectedMagnifier(delta: CGFloat, precise: Bool, phase: NSEvent.Phase, momentum: NSEvent.Phase, time: TimeInterval) -> Bool {
        guard textEditor == nil, gesture == nil, let a = selected, case .magnifier = a.shape else { return false }
        if !momentum.isEmpty { return true }
        if phase.contains(.ended) || phase.contains(.cancelled) { calloutZoomGesture = nil; return true }
        var g = calloutZoomGesture
        let continuing = g.map { $0.id == a.id && !phase.contains(.began) && (phase.contains(.changed) || time - $0.last < 0.5) } ?? false
        if !continuing { g = (a.id, time, false) }
        g?.last = time
        calloutZoomGesture = g
        guard delta != 0, let shape = MagnifierCallout.zoomed(a.shape, by: exp(delta * (precise ? 0.01 : 0.08))) else { return true }
        var b = a
        b.shape = shape
        if g?.stepped == true {
            editorDocument.amendLastUpdate(to: b)
            documentChanged()
        } else {
            calloutZoomGesture?.stepped = true
            apply(.update(old: a, new: b))
        }
        return true
    }

    /// A magnifier after the options bar changed: its kind (callout, lift or loupe), its lens and
    /// its zoom live in the shape, so they follow the style here. Switching kind keeps the detail
    /// in view; a new zoom keeps a callout's lens its size (it shows more or less, like a loupe)
    /// and a lift's detail (the card grows or shrinks off the page).
    static func restyledMagnifier(_ shape: Shape, from old: AnnotationStyle, to new: AnnotationStyle, canvas: CGRect, scale: CGFloat,
                                  map: DetailMap? = nil, base: CGImage? = nil) -> Shape {
        guard case .magnifier(let c, let r, let z, let k) = shape else { return shape }
        let was = old.magnifier.matching(shape), o = new.magnifier
        let stepChanged = new.sizeStep != old.sizeStep
        guard o != was || stepChanged else { return shape }
        switch o.mode {
        case .loupe:
            let zoom = stepChanged || k != nil ? new.magnifierZoom : z
            // The lens stays where it is and shows what's under it.
            return .magnifier(center: c, radius: r, zoom: zoom)
        case .callout, .lift:
            let lift = o.mode == .lift
            var callout = k ?? MagnifierCallout(source: c)   // a loupe shows what it's over, in place
            let kindChanged = k == nil || (callout.look == .lift) != lift
            var zoom = stepChanged || kindChanged ? (lift ? new.liftZoom : new.magnifierZoom) : z
            var radius = r
            if kindChanged || lift {
                // Same detail at the new zoom: the lens grows or shrinks around it.
                radius = r * zoom / max(z, 0.01)
            }
            zoom = MagnifierCallout.clampZoom(zoom)
            if lift {
                if callout.lens == .circle { callout.aspect = 1 }
                callout.lens = .rounded
                callout.connector = .none
                callout.look = .lift
                if kindChanged, let base { callout.corner = MagnifierCallout.measuredCorner(of: callout.sourceRect(radius: radius, zoom: zoom), in: base) }
                return .magnifier(center: callout.source, radius: radius, zoom: zoom, callout: callout)
            }
            if callout.lens != o.lens, o.lens == .rounded { callout.aspect = 1 }
            callout.lens = o.lens
            callout.connector = o.connector
            callout.look = o.glass ? .glass : .ring
            callout.corner = nil   // a card's corner suits only its lift
            var center = c
            if kindChanged {
                // Out of a lift or a loupe, the lens moves off its detail to sit beside it.
                let size = MagnifierCallout.lensRect(center: .zero, radius: radius, callout: callout).size
                center = MagnifierCallout.place(lens: size, beside: callout.sourceRect(radius: radius, zoom: zoom), in: canvas, scale: scale, map: map)
            }
            return .magnifier(center: center, radius: radius, zoom: zoom, callout: callout)
        }
    }
}
