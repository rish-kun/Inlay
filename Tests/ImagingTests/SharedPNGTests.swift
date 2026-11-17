import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import TestSupport
@testable import Imaging

private func size(_ data: Data?) -> Int? {
    data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }?.width
}

/// A paste (on the main thread) waits for the encode but never runs it, and gives up after its wait.
@Test @MainActor func aPasteWaitsForTheEncodeOnAnotherThread() async throws {
    let onMain = Mutex<Bool?>(nil)
    let png = SharedPNG { onMain.withLock { $0 = Thread.isMainThread }; return TestImages.flatUI(width: 120, height: 80) }
    #expect(size(png.pngData(waitingAtMost: 5)) == 120 && onMain.withLock { $0 } == false)
    // In Snapline's own Caches folder (out of reach of the system's temporary-file cleanup), named for this process.
    let file = try #require(png.file())
    #expect(file.deletingLastPathComponent().path == SharedPNG.directory.path && file.lastPathComponent.hasPrefix("snapline-\(getpid())-"))
    // A stuck render: the paste gets nothing after its wait, and the encode carries on.
    let gate = DispatchSemaphore(value: 0)
    let slow = SharedPNG { gate.wait(); return TestImages.flatUI(width: 60, height: 40) }
    #expect(slow.pngData(waitingAtMost: 0.05) == nil)
    gate.signal()
    #expect(size(slow.pngData(waitingAtMost: 5)) == 60)
}

/// At quit, once the pasteboard has the bytes: the file goes at once, and nothing is made again.
@Test func aDiscardedPNGIsGoneForGood() throws {
    let png = SharedPNG(TestImages.flatUI(width: 30, height: 20))
    let file = try #require(png.file())
    png.discard()
    #expect(!FileManager.default.fileExists(atPath: file.path) && png.file() == nil && png.pngData(waitingAtMost: 1) == nil)
}

/// The launch sweep: files of Snapline processes that have gone (and those named before process
/// ids were) go; a running process's, and anything else, stay.
@Test func theLaunchSweepLeavesRunningProcessesFiles() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appending(path: "sweep-\(UUID().uuidString)")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let gone = try #require((1000...99_999).reversed().first { kill(Int32($0), 0) != 0 && errno == ESRCH })
    let live = ["snapline-\(getpid())-A.png", ".snapline-\(getpid())-A.png.1a2b3c4d.tmp", "other.png", "snapline-notes.txt"]
    let stale = ["snapline-\(gone)-B.png", ".snapline-\(gone)-C.png.1a2b3c4d.tmp", "snapline-\(UUID().uuidString).png"]
    for name in live + stale { fm.createFile(atPath: dir.appending(path: name).path, contents: Data([1])) }
    try fm.createDirectory(at: dir.appending(path: "snapline-flow-x.png"), withIntermediateDirectories: false)
    SharedPNG.sweepStaleFiles(in: [dir])
    #expect(Set(try fm.contentsOfDirectory(atPath: dir.path)) == Set(live + ["snapline-flow-x.png"]))
}
