import CoreGraphics
import Testing
@testable import Overlay

@Test func hitTesterSkipsOwnAndNonZeroLayers() {
    let list = [WindowCandidate(id: 1, cgFrame: CGRect(x: 0, y: 0, width: 100, height: 100), layer: 25, ownerPID: 9, alpha: 1),
                WindowCandidate(id: 2, cgFrame: CGRect(x: 0, y: 0, width: 100, height: 100), layer: 0, ownerPID: 42, alpha: 1),
                WindowCandidate(id: 3, cgFrame: CGRect(x: 0, y: 0, width: 100, height: 100), layer: 0, ownerPID: 9, alpha: 1)]
    #expect(WindowHitTester.window(at: CGPoint(x: 5, y: 5), in: list, excludingPID: 42)?.id == 3)
}

@Test func hitTesterSkipsInvisibleAndMisses() {
    let list = [WindowCandidate(id: 1, cgFrame: CGRect(x: 0, y: 0, width: 100, height: 100), layer: 0, ownerPID: 9, alpha: 0)]
    #expect(WindowHitTester.window(at: CGPoint(x: 5, y: 5), in: list, excludingPID: 42) == nil)
    #expect(WindowHitTester.window(at: CGPoint(x: 500, y: 5), in: list, excludingPID: 42) == nil)
}
