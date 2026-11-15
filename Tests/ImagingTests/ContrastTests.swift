import Testing
@testable import Imaging

private let black = RGBA8(r: 0, g: 0, b: 0, a: 255), white = RGBA8(r: 255, g: 255, b: 255, a: 255)

@Test func wcagKnownPairs() {
    #expect(abs(Contrast.wcag(black, white) - 21) < 0.01)
    #expect(abs(Contrast.wcag(white, black) - 21) < 0.01)
    #expect(abs(Contrast.wcag(RGBA8(r: 0x77, g: 0x77, b: 0x77, a: 255), white) - 4.48) < 0.01)
    #expect(abs(Contrast.wcag(white, white) - 1) < 0.001)
}

@Test func apcaKnownPairs() {
    #expect(abs(Contrast.apca(text: black, background: white) - 106.04) < 0.5)
    #expect(abs(Contrast.apca(text: white, background: black) + 107.88) < 0.5)
    #expect(abs(Contrast.apca(text: RGBA8(r: 0x88, g: 0x88, b: 0x88, a: 255), background: white) - 63.06) < 0.5)
    #expect(Contrast.apca(text: white, background: white) == 0)
}

@Test func contrastLabels() {
    #expect(Contrast.label(text: black, background: white, mode: .wcag) == "21.0:1")
    #expect(Contrast.label(text: black, background: white, mode: .apca) == "Lc 106")
}
