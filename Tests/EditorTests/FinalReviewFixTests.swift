import AppKit
import Testing
import TestSupport
import Annotations
@testable import Editor

// Final review, Important 1: the thumbnail view must not retain itself.
@Test @MainActor func thumbnailIsReleasedOnDismiss() {
    weak var view: NSView?
    autoreleasepool {
        ThumbnailPanel.show(image: TestImages.solid(width: 40, height: 30, rgba: (1, 2, 3, 255)), scale: 1, hide: .manual,
                            fileName: { "x" }, actions: ThumbnailActions(edit: {}, copy: {}, save: {}, close: {}))
        view = ThumbnailPanel.currentView
        #expect(view != nil)
        ThumbnailPanel.dismiss()
    }
    #expect(view == nil)
}

// Final review, Important 4: toasts are hidden at once before a capture.
@Test @MainActor func toastHidesImmediately() {
    Toast.show("Saved")
    #expect(Toast.isVisible)
    #expect(Toast.hideNow())
    #expect(!Toast.isVisible && !Toast.hideNow())
}

// Final review, Important 6: non-RGB images (e.g. a grayscale PNG opened from disk) still export.
@Test func grayscaleImageExports() {
    let gray = CGColorSpaceCreateDeviceGray()
    let ctx = CGContext(data: nil, width: 20, height: 10, bitsPerComponent: 8, bytesPerRow: 0, space: gray,
                        bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    ctx.setFillColor(gray: 0.5, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 10))
    let img = ctx.makeImage()!
    let doc = EditorDocument(imageSize: CGSize(width: 20, height: 10))
    #expect(Exporter.render(base: img, document: doc, scale: 1)?.width == 20)
}
