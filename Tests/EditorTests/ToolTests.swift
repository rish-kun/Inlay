import Testing
@testable import Editor

@Test func toolKeysMatchShottr() {
    #expect(Tool.forKey("a") == .arrow && Tool.forKey("T") == .text && Tool.forKey("r") == .rectangle)
    #expect(Tool.forKey("d") == .freehand && Tool.forKey("o") == .oval && Tool.forKey("l") == .line && Tool.forKey("v") == .crop)
    #expect(Tool.forKey("x") == nil)
    #expect(Tool.allCases == [.arrow, .text, .rectangle, .freehand, .oval, .line, .crop])
    #expect(Tool.rectangle.showsFill && !Tool.arrow.showsFill && Tool.line.showsLineStyle && !Tool.text.showsLineStyle)
}
