import AppKit
import Annotations
import ImageIO
import SnaplineUI

/// A finish chip in the backgrounds grid: the background in use, in that finish (the first, the
/// background as it is). Small renders of the finish itself, so each chip shows its texture.
@MainActor
final class FinishSwatch: SLControl {
    /// Nil: no finish.
    let kind: BackgroundFinish.Kind?
    var image: CGImage? { didSet { needsDisplay = true } }
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }

    init(kind: BackgroundFinish.Kind?) {
        self.kind = kind
        super.init(frame: .zero)
        toolTip = spokenTitle
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Its name beside the Finish title.
    var title: String { kind?.title ?? "None" }
    /// Its name on its own (tooltip, VoiceOver).
    var spokenTitle: String { kind?.title ?? "No Finish" }

    /// The pointer came onto the chip (true) or left it.
    var onHover: ((Bool) -> Void)?

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHover?(false)
    }

    override var accessibilityKind: NSAccessibility.Role? { .radioButton }
    override func accessibilityLabel() -> String? { spokenTitle }
    override func accessibilityValue() -> Any? { NSNumber(value: isSelected) }
    override func isAccessibilitySelected() -> Bool { isSelected }

    /// The pixel size each chip's picture is drawn at (twice the chip, for Retina).
    static let thumbSize = (width: 96, height: 66)

    /// Gives every chip its picture of `background`: the background drawn small once, then each
    /// finish over it. Tiny renders, so this is quick enough to do as the grid opens.
    static func render(_ chips: [FinishSwatch], background: Backdrop.Fill) {
        guard let base = baseThumbnail(background) else { return }
        for c in chips {
            c.image = c.kind.map { BackgroundFinisher.apply(BackgroundFinish($0), to: base) ?? base } ?? base
        }
    }

    /// The background `thumbSize` big. The desktop picture (not read here) is stood in for by a scene.
    static func baseThumbnail(_ fill: Backdrop.Fill) -> CGImage? {
        let w = thumbSize.width, h = thumbSize.height
        switch fill {
        case .builtin(let name):
            return BackgroundPicture.scenery(BackgroundPicture.scene(name), width: w, height: h)
        case .wallpaper:
            return BackgroundPicture.scenery(.ridges, width: w, height: h)
        case .photo, .image:
            let picture: CGImage?
            if case .photo(let p) = fill {
                picture = BackgroundStore.standard.load(p, maxSide: 2 * w)
            } else if case .image(let path) = fill {
                let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2 * w,
                                             kCGImageSourceCreateThumbnailWithTransform: true]
                picture = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)
                    .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, opts as CFDictionary) }
            } else {
                picture = nil
            }
            guard let picture else { return BackgroundPicture.scenery(.paper, width: w, height: h) }
            return draw(w, h) { ctx, r in
                ctx.interpolationQuality = .high
                ctx.draw(picture, in: BackdropRenderer.aspectFill(CGSize(width: picture.width, height: picture.height), in: r))
            }
        default:
            return draw(w, h) { ctx, r in
                ctx.translateBy(x: 0, y: r.height)
                ctx.scaleBy(x: 1, y: -1)
                BackdropRenderer.drawFill(Backdrop(fill: fill), layout: BackdropLayout(canvas: r.size, content: r), scale: 1, wallpaper: nil, in: ctx)
            }
        }
    }

    private static func draw(_ w: Int, _ h: Int, _ body: (CGContext, CGRect) -> Void) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        body(ctx, CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        // As the preset chips: hovered, the picture lifts a little inside its ring's room.
        let grow: CGFloat = isHovered && !isSelected ? 0 : 1
        let r = bounds.insetBy(dx: 2 + grow, dy: 2 + grow)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil))
        ctx.clip()
        if let image {
            ctx.interpolationQuality = .high
            ctx.draw(image, in: BackdropRenderer.aspectFill(CGSize(width: image.width, height: image.height), in: r))
        } else {
            ctx.setFillColor(SLTheme.cgColor(SLTheme.controlFill, in: self))
            ctx.fill(r)
        }
        ctx.restoreGState()
        ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 4.5, cornerHeight: 4.5, transform: nil))
        ctx.setLineWidth(1)
        ctx.setStrokeColor(SLTheme.cgColor(SLTheme.separator, in: self))
        ctx.strokePath()
        if showsKeyFocus {
            ctx.addPath(CGPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 6.5, cornerHeight: 6.5, transform: nil))
            ctx.setLineWidth(3)
            ctx.setStrokeColor(SLTheme.cgColor(SLTheme.focusRing, in: self))
            ctx.strokePath()
        }
        if isSelected {
            ctx.addPath(CGPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), cornerWidth: 7.5, cornerHeight: 7.5, transform: nil))
            ctx.setLineWidth(1.5)
            ctx.setStrokeColor(SLTheme.cgColor(SLTheme.accent, in: self))
            ctx.strokePath()
        }
    }
}

/// A picture source in the backgrounds grid: an icon over a short name in a tile as tall as a
/// chip and a half, three to a row (the desktop picture, Image File…, Unsplash…). The source of
/// the background in use is ringed, as a chip is. The desktop picture is a choice in the grid's
/// radio group; the other two open a file panel or the Unsplash browser.
@MainActor
final class BackdropPictureTile: SLControl {
    let icon: SLIcon
    let title: String
    private let label: String
    /// A choice (radio button) rather than a button that opens something.
    private let choice: Bool
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }

    init(icon: SLIcon, title: String, label: String, choice: Bool) {
        self.icon = icon
        self.title = title
        self.label = label
        self.choice = choice
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var accessibilityKind: NSAccessibility.Role? { choice ? .radioButton : .button }
    override func accessibilityLabel() -> String? { label }
    override func accessibilityValue() -> Any? { choice ? NSNumber(value: isSelected) : nil }
    override func isAccessibilitySelected() -> Bool { isSelected }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        // The same room for the rings as the chips: the face 2 pt in, lifting 1 pt on hover.
        let grow: CGFloat = isHovered && !isSelected ? 0 : 1
        let face = bounds.insetBy(dx: 2 + grow, dy: 2 + grow)
        let path = CGPath(roundedRect: face, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.addPath(path)
        ctx.setFillColor(SLTheme.cgColor(isPressed ? SLTheme.controlPressed : SLTheme.controlFill, in: self))
        ctx.fillPath()
        ctx.addPath(CGPath(roundedRect: face.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 5.5, cornerHeight: 5.5, transform: nil))
        ctx.setLineWidth(1)
        ctx.setStrokeColor(SLTheme.cgColor(SLTheme.separator, in: self))
        ctx.strokePath()
        // The icon over the name, the pair centred in the face.
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        centred.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [.font: SLTheme.smallFont, .foregroundColor: SLTheme.label, .paragraphStyle: centred]
        let text = NSAttributedString(string: title, attributes: attrs)
        let ts = text.size(), side: CGFloat = 16, between: CGFloat = 3
        let top = face.midY + (side + between + ts.height) / 2
        icon.draw(in: CGRect(x: face.midX - side / 2, y: top - side, width: side, height: side),
                  color: NSColor(cgColor: SLTheme.cgColor(SLTheme.label, in: self)) ?? .labelColor, context: ctx)
        text.draw(with: CGRect(x: face.minX + 2, y: top - side - between - ts.height, width: face.width - 4, height: ts.height),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                  context: nil)
        if showsKeyFocus {
            ctx.addPath(CGPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 6.5, cornerHeight: 6.5, transform: nil))
            ctx.setLineWidth(3)
            ctx.setStrokeColor(SLTheme.cgColor(SLTheme.focusRing, in: self))
            ctx.strokePath()
        }
        if isSelected {
            ctx.addPath(CGPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), cornerWidth: 7.5, cornerHeight: 7.5, transform: nil))
            ctx.setLineWidth(1.5)
            ctx.setStrokeColor(SLTheme.cgColor(SLTheme.accent, in: self))
            ctx.strokePath()
        }
    }
}

/// "Photo by Jane Doe on Unsplash", small and quiet under the picture buttons while an Unsplash
/// photo is the background, as the photo's licence asks; a click opens its page on Unsplash.
@MainActor
final class BackdropCreditLink: SLControl {
    private(set) var credit: PhotoCredit?
    /// Shown instead of the credit's own line (a plain link, such as "Photos from Unsplash").
    var text: String? { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        onPress = { [weak self] in
            guard let link = self?.credit.flatMap({ URL(string: $0.photoURL) }) else { return }
            NSWorkspace.shared.open(link)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shown, quieter and not a link, when there's no credit (nil: hidden then).
    var placeholder: String?

    func show(_ c: PhotoCredit?) {
        credit = c
        isHidden = c == nil && placeholder == nil
        isEnabled = c != nil
        toolTip = c.map { "Open the photo by \($0.photographer) on \($0.sourceName)" }
        needsDisplay = true
    }

    override var accessibilityKind: NSAccessibility.Role? { credit == nil ? .staticText : .link }
    override func accessibilityLabel() -> String? { text ?? credit?.text ?? placeholder }

    override func draw(_ dirtyRect: NSRect) {
        guard let line = text ?? credit?.text ?? placeholder else { return }
        let color = isHovered && credit != nil ? SLTheme.label : SLTheme.info
        let attrs: [NSAttributedString.Key: Any] = [.font: SLTheme.smallFont, .foregroundColor: color,
                                                    .underlineStyle: isHovered && credit != nil ? NSUnderlineStyle.single.rawValue : 0]
        let text = NSAttributedString(string: line, attributes: attrs)
        let size = text.size()
        text.draw(with: CGRect(x: 0, y: (bounds.height - size.height) / 2, width: bounds.width, height: size.height),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if showsKeyFocus { drawKeyFocusRing(NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3)) }
    }
}
