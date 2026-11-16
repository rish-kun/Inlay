import CoreGraphics
import Testing
@testable import Editor

/// A restored capture reopens at its window's last frame only while that frame is still whole on a screen.
@Test func aRestoredFrameIsUsedOnlyWhileItIsOnAScreen() {
    let screens = [CGRect(x: 0, y: 0, width: 1440, height: 875), CGRect(x: 1440, y: 0, width: 1920, height: 1055)]
    let min = CGSize(width: 400, height: 180)
    let onFirst = CGRect(x: 100, y: 100, width: 900, height: 600)
    #expect(EditorWindowSizing.restored(onFirst, minSize: min, visibleFrames: screens) == onFirst)
    // On the second screen, and flush with a visible frame's edge.
    let onSecond = CGRect(x: 1440, y: 455, width: 1000, height: 600)
    #expect(EditorWindowSizing.restored(onSecond, minSize: min, visibleFrames: screens) == onSecond)
    // Straddling two screens, partly off screen, on a screen that's gone, or under the minimum size.
    #expect(EditorWindowSizing.restored(CGRect(x: 1200, y: 100, width: 600, height: 400), minSize: min, visibleFrames: screens) == nil)
    #expect(EditorWindowSizing.restored(CGRect(x: -50, y: 100, width: 600, height: 400), minSize: min, visibleFrames: screens) == nil)
    #expect(EditorWindowSizing.restored(onSecond, minSize: min, visibleFrames: [screens[0]]) == nil)
    #expect(EditorWindowSizing.restored(CGRect(x: 100, y: 100, width: 300, height: 400), minSize: min, visibleFrames: screens) == nil)
}
