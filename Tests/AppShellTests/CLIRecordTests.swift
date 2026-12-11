import AppKit
import AVFoundation
import Capture
import CoreVideo
import Foundation
import InlayProtocol
import Overlay
import Recording
import Testing
@testable import AppShell

// `record start/stop/status/cancel` through their handlers, with a synthetic source standing in
// for ScreenCaptureKit: no permission, no screen content, nothing on screen.

private final class SyntheticSource: RecordingSource, @unchecked Sendable {
    let geometry: RecordingGeometry
    let capturesSystemAudio = false
    let capturesMicrophone = false
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var sink: (any RecordingSink)?
    private var n = 0

    init(region: CGRect) {
        geometry = RecordingGeometry(region: region, pixelWidth: 128, pixelHeight: 72)
    }

    func start(sink: any RecordingSink) async throws {
        lock.withLock { self.sink = sink }
        let t = DispatchSource.makeTimerSource(queue: .global())
        t.schedule(deadline: .now(), repeating: 1.0 / 30)
        t.setEventHandler { [weak self] in self?.send() }
        lock.withLock { timer = t }
        t.resume()
    }

    private func send() {
        guard let sink = lock.withLock({ self.sink }) else { return }
        let shade = lock.withLock { () -> UInt8 in n += 1; return UInt8(truncatingIfNeeded: n * 23) }
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, 128, 72, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary, &out)
        guard let out else { return }
        CVPixelBufferLockBaseAddress(out, [])
        memset(CVPixelBufferGetBaseAddress(out), Int32(shade), CVPixelBufferGetBytesPerRow(out) * 72)
        CVPixelBufferUnlockBaseAddress(out, [])
        sink.receiveVideo(out, at: recordingHostClock())
    }

    func stop() async {
        lock.withLock {
            timer?.cancel()
            timer = nil
            sink = nil
        }
    }
}

@MainActor private final class Rig {
    let settings = Settings(defaults: UserDefaults(suiteName: "t-rec-\(UUID())")!)
    let coordinator: CaptureCoordinator
    let ctx: CLIContext
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-clirec-\(UUID().uuidString)")
    var targets: [RecordingTarget] = []
    var n = 0

    init() {
        _ = NSApplication.shared
        let capture = CaptureService()
        coordinator = CaptureCoordinator(settings: settings, capture: capture, overlay: OverlayController(capture: capture))
        ctx = CLIContext(coordinator: coordinator, settings: settings, sessions: CLISessions(coordinator: coordinator))
        let recorder = coordinator.recorder
        recorder.screenGranted = { true }
        recorder.presentsControls = false
        recorder.accessibilityTrusted = { false }
        recorder.workDirectory = dir.appending(path: "work")
        recorder.makeSource = { [weak self] target, _ in
            self?.targets.append(target)
            return SyntheticSource(region: CGRect(x: 0, y: 0, width: 128, height: 72))
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func run(_ cmd: String, _ args: JSON = .object([])) async throws(CLIError) -> JSON {
        n += 1
        guard let h = CLIHandlers.record[cmd] else { throw .internal("no handler \(cmd)") }
        return try await h(Request(id: "r\(n)", cmd: cmd, args: args), ctx)
    }

    func tearDown() { try? FileManager.default.removeItem(at: dir) }
}

@Suite(.serialized) @MainActor struct CLIRecordTests {
    @Test func startStopWritesTheMP4AndAGIFQuietly() async throws {
        let rig = Rig()
        defer { rig.tearDown() }
        let began = ContinuousClock.now
        let started = try await rig.run("record.start", ["display": "main", "keys": true, "max_seconds": 30])
        #expect(started["id"]?.string == "r1")
        #expect(started["width"]?.int == 128 && started["height"]?.int == 72)
        #expect(started["keys"] == false, "no Accessibility: keystrokes are dropped")
        #expect((started["warnings"]?.array?.count ?? 0) == 1)
        if case .display = rig.targets.first {} else { Issue.record("a whole display by default: \(rig.targets)") }
        // Quiet: no pill, no card.
        #expect(rig.coordinator.recorder.active?.pill == nil && !RecordingResultCard.isShowing)

        let status = try await rig.run("record.status")
        #expect(status["recording"] == true && status["current"]?["origin"]?.string == "agent")

        // A second start is refused while one runs.
        await #expect(throws: CLIError.self) { try await rig.run("record.start") }

        try await Task.sleep(for: .milliseconds(700))
        let out = rig.dir.appending(path: "clip.mp4").path
        let stopped = try await rig.run("record.stop", ["out": .string(out), "gif": true, "gif_fps": 10, "gif_width": 64])
        #expect(stopped["path"]?.string == out && FileManager.default.fileExists(atPath: out))
        // At least the time slept; never more than the time since `record start` was sent (other suites
        // can keep the main actor busy, so the wall clock is the only fair bound).
        let duration = stopped["duration"]?.double ?? 0
        let wall = (ContinuousClock.now - began) / .seconds(1)
        #expect(duration > 0.6 && duration <= wall + 0.1, "duration \(duration), wall \(wall)")
        #expect((stopped["bytes"]?.int ?? 0) > 0 && stopped["stopped_by"]?.string == "agent")
        let gif = try #require(stopped["gif"])
        #expect(gif["width"]?.int == 64 && gif["height"]?.int == 36)
        #expect(FileManager.default.fileExists(atPath: gif["path"]?.string ?? ""))
        #expect(gif["path"]?.string == rig.dir.appending(path: "clip.gif").path)
        let after = try await rig.run("record.status")
        #expect(after["recording"] == false)
    }

    @Test func theMenuBarIconShowsWhileAnythingRecordsEvenWhenHidden() async throws {
        #expect(RecordingController.menuBarIconShows(hiddenInSettings: false, recording: false))
        #expect(!RecordingController.menuBarIconShows(hiddenInSettings: true, recording: false))
        #expect(RecordingController.menuBarIconShows(hiddenInSettings: true, recording: true))
        #expect(RecordingController.menuBarIconShows(hiddenInSettings: false, recording: true))
        // The app hears when an agent's quiet recording starts and ends, to show and hide the icon.
        let rig = Rig()
        defer { rig.tearDown() }
        rig.settings.hideMenuBarIcon = true
        var heard: [Bool] = []
        let recorder = rig.coordinator.recorder
        recorder.onRecordingChanged = { heard.append(recorder.isRecording) }
        _ = try await rig.run("record.start", ["display": "main"])
        #expect(heard == [true])
        #expect(RecordingController.menuBarIconShows(hiddenInSettings: rig.settings.hideMenuBarIcon, recording: recorder.isRecording))
        recorder.pause()
        recorder.resume()
        #expect(heard == [true], "pausing isn't a change")
        _ = try await rig.run("record.cancel", ["id": "r1"])
        #expect(heard == [true, false])
        #expect(!RecordingController.menuBarIconShows(hiddenInSettings: rig.settings.hideMenuBarIcon, recording: recorder.isRecording))
    }

    @Test func maxSecondsEndsItAndStopCollectsItLater() async throws {
        let rig = Rig()
        defer { rig.tearDown() }
        _ = try await rig.run("record.start", ["rect": [0, 0, 100, 60], "display": "main", "max_seconds": 1])
        if case .area(let r, _) = rig.targets.first { #expect(r.width == 100 && r.height == 60) } else { Issue.record("an area") }
        for _ in 0..<60 where rig.coordinator.recorder.isRecording { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!rig.coordinator.recorder.isRecording, "stopped by itself")
        let status = try await rig.run("record.status")
        #expect(status["waiting"]?.array?.first?.string == "r1")
        let stopped = try await rig.run("record.stop", ["id": "r1", "out": .string(rig.dir.path + "/")])
        #expect(stopped["stopped_by"]?.string == "max-seconds")
        #expect(abs((stopped["duration"]?.double ?? 0) - 1) < 0.25)
        #expect(stopped["path"]?.string?.hasSuffix("r1-1.mp4") == true)
        await #expect(throws: CLIError.self) { try await rig.run("record.stop", ["id": "r1"]) }
    }

    @Test func cancelKeepsNothingAndTheUsersRecordingIsOffLimits() async throws {
        let rig = Rig()
        defer { rig.tearDown() }
        _ = try await rig.run("record.start")
        let cancelled = try await rig.run("record.cancel")
        #expect(cancelled["cancelled"] == true && cancelled["id"]?.string == "r1")
        let none = try await rig.run("record.cancel")
        #expect(none["cancelled"] == false)
        let left = (try? FileManager.default.contentsOfDirectory(atPath: rig.dir.appending(path: "work").path)) ?? []
        #expect(!left.contains { $0.hasSuffix(".mp4") }, "nothing kept: \(left)")

        // The user's recording: an agent can neither stop nor cancel it.
        _ = try await rig.coordinator.recorder.start(.display(CGMainDisplayID()), options: RecordingOptions(), origin: .user)
        await #expect(throws: CLIError.self) { try await rig.run("record.stop") }
        await #expect(throws: CLIError.self) { try await rig.run("record.cancel", ["id": "r2"]) }
        let status = try await rig.run("record.status")
        #expect(status["current"]?["origin"]?.string == "user")
        rig.coordinator.recorder.cancelFromUser()
        for _ in 0..<40 where rig.coordinator.recorder.isRecording { try await Task.sleep(for: .milliseconds(25)) }
        #expect(!rig.coordinator.recorder.isRecording)
    }

    @Test func theCommandTableHasTheRecordCommands() {
        for name in ["record start", "record stop", "record status", "record cancel"] {
            #expect(Commands.command(named: name)?.handler == .system, "\(name)")
        }
        #expect(Commands.nouns.contains { $0.name == "record" })
    }
}
