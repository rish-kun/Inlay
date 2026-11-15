import Testing
@testable import AppShell

@Test func fullscreenAlwaysOpensEditorWhenShowing() {
    #expect(AfterCapturePlan.resolve(.fullscreen, show: true, copy: true, save: false, areaPresentation: .thumbnail)
            == AfterCapturePlan(copy: true, save: false, present: .editor))
}

@Test func areaUsesAreaPresentation() {
    #expect(AfterCapturePlan.resolve(.area, show: true, copy: false, save: true, areaPresentation: .thumbnail).present == .thumbnail)
    #expect(AfterCapturePlan.resolve(.anyWindow, show: true, copy: false, save: true, areaPresentation: .editor).present == .editor)
}

@Test func showOffPresentsNothing() {
    #expect(AfterCapturePlan.resolve(.delayed, show: false, copy: true, save: false, areaPresentation: .editor).present == .none)
}

@Test func cursorSettingMapsPerKind() {
    #expect(CaptureCoordinator.showsCursor(.auto, kind: .delayed))
    #expect(!CaptureCoordinator.showsCursor(.auto, kind: .fullscreen))
    #expect(CaptureCoordinator.showsCursor(.include, kind: .area) && !CaptureCoordinator.showsCursor(.exclude, kind: .delayed))
}

@Test func scrollingKindsPresentLikeArea() {
    #expect(AfterCapturePlan.resolve(.scrolling, show: true, copy: true, save: false, areaPresentation: .thumbnail).present == .thumbnail)
    #expect(AfterCapturePlan.resolve(.manualScrolling, show: true, copy: true, save: false, areaPresentation: .editor).present == .editor)
}
