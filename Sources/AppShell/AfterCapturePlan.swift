public enum CaptureKind: Sendable { case fullscreen, area, repeatArea, activeWindow, anyWindow, delayed, scrolling, scrollingUp, manualScrolling }

extension CaptureKind {
    /// A scrolling capture: a long image that usually wants its ends trimmed.
    public var isScrolling: Bool { [.scrolling, .scrollingUp, .manualScrolling].contains(self) }
}

public enum Presentation: Sendable, Equatable { case editor, thumbnail, none }

/// What happens after a capture, from the "After screenshot" settings.
public struct AfterCapturePlan: Equatable, Sendable {
    public var copy: Bool
    public var save: Bool
    public var present: Presentation

    public init(copy: Bool, save: Bool, present: Presentation) {
        self.copy = copy
        self.save = save
        self.present = present
    }

    /// Area and window captures follow "After area capture show"; full-screen ones open the editor.
    public static func resolve(_ kind: CaptureKind, show: Bool, copy: Bool, save: Bool, areaPresentation: AreaPresentation) -> AfterCapturePlan {
        let present: Presentation
        if !show {
            present = .none
        } else {
            switch kind {
            case .area, .repeatArea, .activeWindow, .anyWindow, .scrolling, .scrollingUp, .manualScrolling:
                present = areaPresentation == .thumbnail ? .thumbnail : .editor
            case .fullscreen, .delayed: present = .editor
            }
        }
        return AfterCapturePlan(copy: copy, save: save, present: present)
    }
}
