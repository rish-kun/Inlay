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
        return lines.joined(separator: "\n")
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
            let d = ContinuousClock.now - start
            times.append(Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15)
        }
        let first = times.removeFirst()
        let sorted = times.sorted()
        let median = sorted[sorted.count / 2]
        let px = "\(Int(display.appKitFrame.width * display.scale))x\(Int(display.appKitFrame.height * display.scale))"
        return String(format: "capture-ms display=%@ median=%.1f max=%.1f first=%.1f", px, median, sorted.last ?? 0, first)
    }
}
