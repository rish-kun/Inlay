import CoreGraphics
import InlayProtocol
import Overlay

// Where recent captures came from, so Capture After can take the same area (or window) again
// and pair the two. Kept in memory for this run only: a rect on today's display arrangement means
// little tomorrow, and a few dozen small records cost nothing.

/// What a capture covered: a screen rect, or a window (taken again by id, with the same framing).
struct CaptureArea: Sendable, Equatable {
    /// Global CG points (top-left of the main display, y down).
    var rect: CGRect
    var displayID: CGDirectDisplayID
    var windowID: CGWindowID? = nil
    /// The window capture's own flags (shadow, background, padding), as the request gave them,
    /// so the second capture is framed like the first.
    var windowArgs: [String: JSON] = [:]

    static func == (a: CaptureArea, b: CaptureArea) -> Bool {
        a.rect == b.rect && a.displayID == b.displayID && a.windowID == b.windowID
    }
}

@MainActor
final class CaptureAreas {
    /// One registry per coordinator (the app has one; each test its own, so tests running side by
    /// side never see each other's captures). Kept here rather than on the coordinator itself.
    private static var registries: [(owner: Weak, areas: CaptureAreas)] = []
    private struct Weak { weak var object: AnyObject? }

    static func of(_ owner: AnyObject) -> CaptureAreas {
        registries.removeAll { $0.owner.object == nil }
        if let hit = registries.first(where: { $0.owner.object === owner }) { return hit.areas }
        let areas = CaptureAreas()
        registries.append((Weak(object: owner), areas))
        return areas
    }

    struct Entry {
        /// The CLI document it became, if any.
        var doc: String?
        /// Its capture-history entry, if it was kept.
        var history: String?
        var area: CaptureArea
    }

    /// Oldest first.
    private(set) var entries: [Entry] = []
    static let limit = 64

    func record(_ area: CaptureArea, doc: String?, history: String?) {
        guard doc != nil || history != nil else { return }   // nothing to compare against later
        entries.append(Entry(doc: doc, history: history, area: area))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    var latest: Entry? { entries.last }

    func entry(doc: String) -> Entry? { entries.last { $0.doc == doc } }
    func entry(history: String) -> Entry? { entries.last { $0.history == history } }

    func removeAll() { entries = [] }

    /// A command-line capture: areas, full screens and previous areas by rect, windows (and an
    /// All-in-One window pick) by window. Scrolling captures aren't repeatable as one shot.
    func record(kind: CLICaptureRequest.Kind, request: CLICaptureRequest, req: Request, captured: CLICaptured, doc: String) {
        guard kind != .scroll, captured.mode != .scrolling else { return }
        var area = CaptureArea(rect: captured.rect, displayID: captured.display)
        if let w = captured.window {
            area.windowID = w.id
            for name in ["shadow", "background", "padding"] { if let v = req[name] { area.windowArgs[name] = v } }
        }
        record(area, doc: doc, history: captured.historyID)
    }
}
