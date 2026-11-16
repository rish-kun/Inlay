import Foundation
import CoreGraphics
import Darwin
import Testing
import TestSupport
@testable import ScrollCapture

private let page = TestImages.page(width: 400, height: 3000)

private func profiles(_ frames: [CGImage]) -> [LumaProfile] { frames.map { LumaProfile(image: $0) } }

@Test func findsExactShift() {
    let p = profiles(TestImages.frames(page: page, viewport: 600, offsets: [0, 237]))
    #expect(ScrollMatcher.match(previous: p[0], current: p[1], direction: .down)?.shift == 237)
}

@Test func findsShiftWithStickyBands() {
    let p = profiles(TestImages.frames(page: page, viewport: 600, offsets: [400, 637], stickyHeader: 40, stickyFooter: 30))
    let m = ScrollMatcher.match(previous: p[0], current: p[1], direction: .down)
    #expect(m?.shift == 237)
    #expect((m?.stickyTop ?? 0) >= 40 && (m?.stickyTop ?? 99) <= 70)   // blank page rows can join the band
    #expect((m?.stickyBottom ?? 0) >= 30 && (m?.stickyBottom ?? 99) <= 60)
}

@Test func fixedSidebarDoesNotBreakMatching() {
    let p = profiles(TestImages.frames(page: page, viewport: 600, offsets: [100, 301], sidebar: 90))
    #expect(ScrollMatcher.match(previous: p[0], current: p[1], direction: .down)?.shift == 201)
}

@Test func identicalFramesShiftZero() {
    let p = profiles(TestImages.frames(page: page, viewport: 600, offsets: [300, 300]))
    #expect(ScrollMatcher.match(previous: p[0], current: p[1], direction: .down)?.shift == 0)
}

@Test func unrelatedFramesReturnNil() {
    let a = TestImages.frames(page: page, viewport: 600, offsets: [0])[0]
    let b = TestImages.frames(page: TestImages.page(width: 400, height: 3000, seed: 99), viewport: 600, offsets: [0])[0]
    #expect(ScrollMatcher.match(previous: LumaProfile(image: a), current: LumaProfile(image: b), direction: .down) == nil)
}

@Test func blankOverlapIsNotAMatch() {
    let blank = TestImages.solid(width: 400, height: 600, rgba: (250, 250, 248, 255))
    let p = LumaProfile(image: blank)
    #expect(ScrollMatcher.match(previous: p, current: p, direction: .down)?.shift == 0)   // nothing moved…
    let shifted = profiles(TestImages.frames(page: TestImages.solid(width: 400, height: 3000, rgba: (250, 250, 248, 255)), viewport: 600, offsets: [0, 100]))
    #expect(ScrollMatcher.match(previous: shifted[0], current: shifted[1], direction: .down)?.shift ?? 0 == 0)   // …and blank can't show movement
}

@Test func upDirectionFindsShift() {
    let p = profiles(TestImages.frames(page: page, viewport: 600, offsets: [500, 263]))
    #expect(ScrollMatcher.match(previous: p[0], current: p[1], direction: .up)?.shift == 237)
}

@Test func expectedStepNarrowsTheSearch() {
    let p = profiles(TestImages.frames(page: page, viewport: 600, offsets: [0, 300]))
    #expect(ScrollMatcher.match(previous: p[0], current: p[1], direction: .down, expected: 280)?.shift == 300)
}

@Test func matcherIsFastEnough() {
    let big = TestImages.page(width: 1200, height: 6000)
    let p = profiles(TestImages.frames(page: big, viewport: 1600, offsets: [0, 777]))
    // This thread's CPU time, best of three: other suites running in parallel (Vision OCR) and
    // background daemons can't inflate it the way they inflate wall-clock time.
    // Wall-clock time as well, loosely: CPU time alone can't see a match that waits (a lock, a
    // sleep, a hop to a busy queue) instead of computing.
    // On a thread at user-interactive QoS, which favours performance cores. Even so, a fully loaded
    // Mac runs it on an efficiency core at times, and the same work then takes over twice the CPU
    // time (measured on an M-series debug build: about 75 ms on a performance core, 175 ms on an
    // efficiency core). The ceiling clears the slow core, and still catches a 4× regression.
    let (best, bestWall, shifts) = onInteractiveThread {
        var best = Duration.seconds(1), bestWall = Duration.seconds(60), shifts: [Int?] = []
        for _ in 0..<3 {
            let start = threadCPUTime(), wall = ContinuousClock.now
            shifts.append(ScrollMatcher.match(previous: p[0], current: p[1], direction: .down)?.shift)
            best = min(best, threadCPUTime() - start)
            bestWall = min(bestWall, ContinuousClock.now - wall)
        }
        return (best, bestWall, shifts)
    }
    #expect(shifts == [777, 777, 777])
    #expect(best < .milliseconds(300), "cpu \(best)")   // debug build ceiling
    #expect(bestWall < .seconds(1), "wall \(bestWall)")
}

private final class ResultBox<T>: @unchecked Sendable { var value: T?; let done = DispatchSemaphore(value: 0) }

/// Runs `work` to completion on a fresh thread at user-interactive QoS and returns its result.
private func onInteractiveThread<T: Sendable>(_ work: @escaping @Sendable () -> T) -> T {
    let box = ResultBox<T>()
    let t = Thread { box.value = work(); box.done.signal() }
    t.qualityOfService = .userInteractive
    t.start()
    box.done.wait()
    return box.value!
}

private func threadCPUTime() -> Duration {
    var t = timespec()
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)
    return .seconds(t.tv_sec) + .nanoseconds(t.tv_nsec)
}
