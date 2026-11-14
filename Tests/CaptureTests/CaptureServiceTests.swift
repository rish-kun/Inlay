import Foundation
import ScreenCaptureKit
import Testing
import TestSupport
@testable import Capture

@Test func declinedErrorMapsToPermissionDenied() {
    let e = NSError(domain: SCStreamErrorDomain, code: SCStreamError.userDeclined.rawValue)
    #expect(CaptureService.mapError(e) == .permissionDenied)
}

@Test func blankImageIsDetectedAsUnpainted() {
    #expect(CaptureService.isLikelyUnpainted(TestImages.solid(width: 50, height: 50, rgba: (0, 0, 0, 255))))
    #expect(CaptureService.isLikelyUnpainted(TestImages.solid(width: 50, height: 50, rgba: (0, 0, 0, 0))))
    #expect(!CaptureService.isLikelyUnpainted(TestImages.solid(width: 50, height: 50, rgba: (30, 30, 30, 255))))
}

@Test func shareableContentFreshness() {
    let t0 = Date(timeIntervalSince1970: 0)
    #expect(!CaptureService.isFresh(fetchedAt: nil, now: t0, ttl: 2))
    #expect(CaptureService.isFresh(fetchedAt: t0, now: t0 + 1.9, ttl: 2))
    #expect(!CaptureService.isFresh(fetchedAt: t0, now: t0 + 2.1, ttl: 2))
}
