import CoreGraphics
import Testing
@testable import Capture

@Test func appKitToCGFlipsAroundPrimaryHeight() {
    // primary 1280×832 pt; rect 100pt from bottom
    let r = ScreenGeometry.appKitToCG(CGRect(x: 10, y: 100, width: 50, height: 40), primaryHeight: 832)
    #expect(r == CGRect(x: 10, y: 692, width: 50, height: 40))
    #expect(ScreenGeometry.cgToAppKit(r, primaryHeight: 832) == CGRect(x: 10, y: 100, width: 50, height: 40))
}

@Test func externalDisplayAboveAndLeft() {   // LG 4K at 1920×1080pt, scale 2, placed left of and above the primary
    let d = DisplayInfo(id: 2, appKitFrame: CGRect(x: -1920, y: 832, width: 1920, height: 1080), scale: 2, safeTopInset: 0)
    #expect(ScreenGeometry.pixelRect(forLocal: CGRect(x: 0, y: 0, width: 10.25, height: 10), in: d)
            == CGRect(x: 0, y: 2140, width: 21, height: 20))
}
