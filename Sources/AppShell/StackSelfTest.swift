#if SNAPLINE_SELFTEST
import AppKit
import Capture
import Editor

/// `--stack-selftest`: a stack of cards on the real run loop (timers, animations, the editor
/// opening) and mouse events sent through `NSApp.sendEvent` to whichever Inlay window is topmost
/// where they land, as the window server would: clicks on the front card, on the peeking cards, on
/// a fanned-out stack, on a back card's hover buttons, during the fan, the fold and a card's
/// exit, double and rapid clicks, a long press, and a click as a new capture arrives. Its own
/// coordinator and pasteboard keep the user's settings and clipboard untouched; Save only records.
/// Prints one line per scenario and exits 0; a crash ends the app before the summary.
extension AppDelegate {
    func runStackSelfTest() {
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            let lines = await stackSelfTest()
            print(lines.joined(separator: "\n"))
            for w in NSApp.windows where w.isVisible { w.close() }
            exit(0)
        }
    }

    private func stackSelfTest() async -> [String] {
        guard let overlay else { return ["stack FAIL: no overlay"] }
        let suite = "dev.snapline.selftest.stack"
        let defaults = UserDefaults(suiteName: suite)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let s = Settings(defaults: defaults)
        let c = CaptureCoordinator(settings: s, capture: capture, overlay: overlay)
        let pasteboard = NSPasteboard(name: .init(suite))
        c.pasteboard = pasteboard
        defer { pasteboard.releaseGlobally() }

        var out: [String] = []
        var passed = 0, failed = 0
        var log: [String] = []
        func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
            if ok { passed += 1 } else { failed += 1 }
            out.append("stack \(ok ? "PASS" : "FAIL") \(name)\(ok ? "" : ": " + detail())")
        }
        func sleep(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func editors() -> [NSWindow] { NSApp.windows.filter { $0.isVisible && $0.windowController is EditorWindowController } }
        func closeEditors() { NSApp.windows.filter { $0.windowController is EditorWindowController }.forEach { $0.close() } }
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main!
        let vf = screen.visibleFrame
        // Well away from the real pointer, low on the screen so the stack grows up.
        let pointer = NSEvent.mouseLocation
        let anchor = CGPoint(x: pointer.x < vf.midX ? vf.maxX - 260 : vf.minX + 460, y: vf.minY + 360)

        /// Shows `n` cards as captures arriving one after another; tags 0..<n, oldest first.
        func stack(_ n: Int, hide: ThumbnailHide) async {
            for k in 0..<n {
                var actions = c.cardActions(Self.mockCapture(width: 640 + 40 * k, height: 400), scale: 2, historyID: nil)
                let edit = actions.edit
                actions.edit = { log.append("edit\(k)"); edit() }
                let copy = actions.copy
                actions.copy = { log.append("copy\(k)"); copy() }
                actions.save = { log.append("save\(k)") }
                actions.pin = { log.append("pin\(k)") }
                let close = actions.close
                actions.close = { log.append("close\(k)"); close() }
                ThumbnailPanel.show(image: Self.mockCapture(width: 640 + 40 * k, height: 400), scale: 2, anchor: anchor, hide: hide,
                                    stacks: true, fileName: { "x" }, actions: actions)
                await sleep(120)
            }
            await sleep(900)   // first frames out, the spare window rebuilt
        }

        /// The Inlay window the window server would hand a click at `p` to (topmost, taking clicks).
        func target(at p: CGPoint) -> NSWindow? {
            var below = 0
            for _ in 0..<32 {
                let n = NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: below)
                guard n > 0 else { return nil }
                guard let w = NSApp.window(withWindowNumber: n) else { return nil }   // another app's
                if w.isVisible, !w.ignoresMouseEvents, w.alphaValue > 0.01 { return w }
                below = n
            }
            return nil
        }
        var downWindow: NSWindow?
        /// One mouse event at `p` (screen points). A drag or up goes where the down went, as AppKit does.
        func mouse(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1) -> String {
            let w = type == .leftMouseDown ? target(at: p) : downWindow
            if type == .leftMouseDown { downWindow = w }
            guard let w else { return "→other" }
            let e = NSEvent.mouseEvent(with: type, location: w.convertPoint(fromScreen: p), modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                                       eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1)!
            NSApp.sendEvent(e)
            if type == .leftMouseUp { downWindow = nil }
            return w.windowController is EditorWindowController ? "→editor" : "→\(type == .leftMouseDown ? "card" : "")"
        }
        func click(_ p: CGPoint, clicks: Int = 1) async {
            _ = mouse(.leftMouseDown, p, clicks: clicks)
            await sleep(40)
            _ = mouse(.leftMouseUp, p, clicks: clicks)
        }
        func homes() -> [CGRect] { ThumbnailPanel.stackForSelfTest.map(\.card) }
        func well(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.maxY - 30) }
        func peek(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.maxY - 2) }
        func reset() async {
            ThumbnailPanel.dismiss()
            closeEditors()
            log = []
            await sleep(300)
        }
        func state() -> String {
            "log=\(log) cards=\(ThumbnailPanel.stackForSelfTest.count) leaving=\(ThumbnailPanel.leavingCountForSelfTest) editors=\(editors().count) "
                + "fanned=\(ThumbnailPanel.expandedForSelfTest)"
        }

        for hide in [ThumbnailHide.auto, .manual] {
            let h = "[\(hide)]"
            // (a) The front card: its editor opens, the rest of the stack stays.
            await stack(3, hide: hide)
            await click(well(homes().last!))
            await sleep(500)
            check("\(h) click the front card opens its editor, the others stay", log == ["edit2"] && ThumbnailPanel.stackForSelfTest.count == 2 && editors().count == 1, state())
            await reset()

            // (b) A peeking card, folded: the stack fans out, nothing opens; then that card, fanned, opens.
            await stack(3, hide: hide)
            await click(peek(homes()[1]))
            check("\(h) a click on the peeks fans the stack out", ThumbnailPanel.expandedForSelfTest && log.isEmpty, state())
            ThumbnailPanel.cardHoverForSelfTest(1, true)   // the pointer onto that card, keeping the stack fanned out
            await sleep(400)
            await click(well(homes()[1]))
            await sleep(500)
            check("\(h) then a click on the fanned card opens it", log == ["edit1"] && editors().count == 1, state())
            await reset()

            // (c) Fanned out (pointer on the peeks), each card's image, newest back card first, mid-reflow.
            await stack(4, hide: hide)
            ThumbnailPanel.peekHoverForSelfTest(true)
            await sleep(400)
            ThumbnailPanel.peekHoverForSelfTest(false)
            ThumbnailPanel.cardHoverForSelfTest(2, true)
            let fanned = homes()
            await click(well(fanned[2]))
            await sleep(80)   // the stack closing up under the pointer
            ThumbnailPanel.cardHoverForSelfTest(1, true)
            await click(well(homes()[1]))
            await sleep(500)
            check("\(h) fanned: clicking back cards opens theirs", log == ["edit2", "edit1"] && editors().count == 2, state())
            await reset()

            // (d) A back card's hover Copy, Save and close badge, fanned.
            await stack(3, hide: hide)
            ThumbnailPanel.peekHoverForSelfTest(true)
            await sleep(400)
            ThumbnailPanel.peekHoverForSelfTest(false)
            ThumbnailPanel.cardHoverForSelfTest(0, true)
            let targets = ThumbnailPanel.hoverTargetsForSelfTest(0)
            for t in targets { await click(CGPoint(x: t.midX, y: t.midY)); await sleep(150) }
            await sleep(400)
            check("\(h) a back card's hover buttons act on it", log == ["copy0", "save0", "close0"] && ThumbnailPanel.stackForSelfTest.count == 2, state())
            await reset()

            // (e) Clicks during the fan and the fold.
            await stack(4, hide: hide)
            ThumbnailPanel.peekHoverForSelfTest(true)
            await sleep(60)
            for r in homes().dropLast() { await click(well(r)); await sleep(30) }
            ThumbnailPanel.peekHoverForSelfTest(false)
            await sleep(470)   // folding back
            if let r = homes().first { await click(peek(r)) }
            await sleep(600)
            out.append("stack note \(h) clicks during fan/fold: \(state())")
            check("\(h) clicks during the fan and fold leave a sane stack", ThumbnailPanel.stackForSelfTest.count + log.count >= 1, state())
            await reset()

            // (f) Double and rapid clicks on the front card.
            await stack(4, hide: hide)
            let f = well(homes().last!)
            _ = mouse(.leftMouseDown, f, clicks: 1); _ = mouse(.leftMouseUp, f, clicks: 1)
            _ = mouse(.leftMouseDown, f, clicks: 2); _ = mouse(.leftMouseUp, f, clicks: 2)
            await sleep(500)
            out.append("stack note \(h) double-click front: \(state())")
            check("\(h) a double-click opens one editor", log == ["edit3"] && editors().count == 1, state())
            closeEditors()
            for _ in 0..<6 { if let r = homes().last { await click(well(r)); await sleep(15) } }
            await sleep(500)
            out.append("stack note \(h) rapid clicks: \(state())")
            await reset()

            // (g) A click on the card that's fading out (closed by its badge).
            await stack(3, hide: hide)
            ThumbnailPanel.cardHoverForSelfTest(2, true)
            let front = homes().last!
            if let badge = ThumbnailPanel.hoverTargetsForSelfTest(2).last { await click(CGPoint(x: badge.midX, y: badge.midY)) }
            await sleep(30)
            await click(well(front))
            await sleep(500)
            out.append("stack note \(h) click a leaving card: \(state())")
            check("\(h) a click on a leaving card keeps the rest of the stack", log.first == "close2" && ThumbnailPanel.stackForSelfTest.count >= 1, state())
            await reset()

            // (h) Long press on a fanned back card, then a drag and release.
            await stack(3, hide: hide)
            ThumbnailPanel.peekHoverForSelfTest(true)
            await sleep(400)
            let back = well(homes()[1])
            _ = mouse(.leftMouseDown, back)
            await sleep(450)
            _ = mouse(.leftMouseDragged, CGPoint(x: back.x + 30, y: back.y))
            _ = mouse(.leftMouseUp, CGPoint(x: back.x + 30, y: back.y))
            await sleep(500)
            check("\(h) a long press on a back card opens it once", log == ["edit1"] && editors().count == 1, state())
            await reset()

            // (i) Mouse down on the front card as a new capture starts, up after the new card is in.
            await stack(3, hide: hide)
            let p = well(homes().last!)
            _ = mouse(.leftMouseDown, p)
            ThumbnailPanel.hideForCapture()
            await sleep(100)
            ThumbnailPanel.show(image: Self.mockCapture(width: 300, height: 300), scale: 2, anchor: anchor, hide: hide, stacks: true,
                                fileName: { "x" }, actions: ThumbnailActions(edit: { log.append("editNew") }, copy: {}, save: {}, close: {}))
            await sleep(50)
            _ = mouse(.leftMouseUp, p)
            await click(p)
            await sleep(500)
            out.append("stack note \(h) click across a new capture: \(state())")
            check("\(h) a click across a new capture is sane", ThumbnailPanel.stackForSelfTest.count >= 3 || log.contains("editNew"), state())
            await reset()
        }
        out.append("stack \(failed == 0 ? "PASS" : "FAIL"): \(passed) passed, \(failed) failed")
        return out
    }
}
#endif
