import Foundation

/// `--bench-capture`: times raw display capture on every connected display.
public enum CaptureBench {
    @MainActor public static func run() async -> String {
        var lines: [String] = []
        let warmStart = ContinuousClock.now
        await CaptureService().warmUp()
        lines.append("warm-up-ms \(ContinuousClock.now - warmStart)")
        for display in DisplayInfo.all() {
            lines.append(await bench(display))
        }
        lines.append(await idleBench())
        if DisplayInfo.all().count > 1 { lines.append(await allDisplays()) }
        return lines.joined(separator: "\n")
    }

    private static func ms(_ d: Duration) -> Double {
        Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    @MainActor private static func bench(_ display: DisplayInfo) async -> String {
        let service = CaptureService()
        var times: [Double] = []
        for _ in 0..<11 {
            let start = ContinuousClock.now
            do {
                _ = try await service.captureDisplay(display, showsCursor: false)
            } catch {
                return "capture-ms error=\(error)"
            }
            times.append(ms(ContinuousClock.now - start))
        }
        let first = times.removeFirst()
        let sorted = times.sorted()
        let median = sorted[sorted.count / 2]
        let px = "\(Int(display.appKitFrame.width * display.scale))x\(Int(display.appKitFrame.height * display.scale))"
        return String(format: "capture-ms display=%@ median=%.1f max=%.1f first=%.1f", px, median, sorted.last ?? 0, first)
    }

    /// The hotkey case: the pointer's display captured after a second of nothing, as a real trigger is.
    @MainActor private static func idleBench() async -> String {
        let service = CaptureService(), display = DisplayInfo.containingMouse()
        var times: [Double] = []
        for _ in 0..<5 {
            try? await Task.sleep(for: .seconds(1))
            let start = ContinuousClock.now
            _ = try? await service.captureDisplay(display, showsCursor: false)
            times.append(ms(ContinuousClock.now - start))
        }
        let sorted = times.sorted()
        return String(format: "capture-after-1s-idle-ms median=%.1f max=%.1f all=%@", sorted[2], sorted[4],
                      times.map { String(format: "%.0f", $0) }.joined(separator: ","))
    }

    /// Every display, one after another and then all at once: when each lands. (All at once saves the
    /// last display ~10 ms here but slows the first; in the overlay it slowed the pointer's display.)
    @MainActor private static func allDisplays() async -> String {
        let service = CaptureService(), displays = DisplayInfo.all()
        var seq: [String] = [], par: [String] = []
        for _ in 0..<3 {
            try? await Task.sleep(for: .milliseconds(300))
            let t0 = ContinuousClock.now
            var lands: [Double] = []
            for d in displays { _ = try? await service.captureDisplay(d, showsCursor: false); lands.append(ms(ContinuousClock.now - t0)) }
            seq.append(lands.map { String(format: "%.0f", $0) }.joined(separator: "/"))
            try? await Task.sleep(for: .milliseconds(300))
            let t1 = ContinuousClock.now
            lands = []
            await withTaskGroup(of: Void.self) { group in
                for d in displays { group.addTask { _ = try? await service.captureDisplay(d, showsCursor: false) } }
                for await _ in group { lands.append(ms(ContinuousClock.now - t1)) }
            }
            par.append(lands.map { String(format: "%.0f", $0) }.joined(separator: "/"))
        }
        return "all-displays-ms sequential=\(seq.joined(separator: " ")) concurrent=\(par.joined(separator: " "))"
    }
}
