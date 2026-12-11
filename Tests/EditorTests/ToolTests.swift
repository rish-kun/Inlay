import Testing
@testable import Editor

@Test func toolKeysMatchShottr() {
    #expect(Tool.forKey("a") == .arrow && Tool.forKey("T") == .text && Tool.forKey("r") == .rectangle)
    #expect(Tool.forKey("d") == .freehand && Tool.forKey("o") == .oval && Tool.forKey("l") == .line && Tool.forKey("v") == .crop)
    #expect(Tool.forKey("k") == .backdrop && Tool.forKey("m") == .magnifier && Tool.forKey("b") == .blur && Tool.forKey("e") == .effects)
    #expect(Tool.forKey("h") == .highlighter && Tool.forKey("s") == .spotlight && Tool.forKey("c") == .counter)
    #expect(Tool.forKey("x") == nil && Tool.forKey("1") == nil)   // 1 and 2 are ruler keys, handled separately
    #expect(Tool.crop.title == "Select & Crop" && !Tool.crop.showsOptions && Tool.arrow.showsOptions)
    #expect(Tool.rectangle.showsFill && !Tool.arrow.showsFill && Tool.line.showsLineStyle && !Tool.text.showsLineStyle)
}

@Test func keysRoundTrip() {
    for tool in Tool.allCases {
        guard let key = tool.key else { #expect(tool == .ruler); continue }
        #expect(Tool.forKey(key) == tool)
    }
}

@Test func toolTipsUseShottrNames() {
    #expect(Tool.arrow.toolTip == "Arrow (A)")
    #expect(Tool.ruler.toolTip == "Ruler (1 or 2)")
    #expect(Tool.blur.toolTip == "Blur/Erase (B)")
    #expect(Tool.crop.toolTip == "Select & Crop (V)")
}

@Test func toolbarPutsShottrsMainToolsFirst() {
    let names = EditorToolbar.entries.map { entry -> String in
        switch entry {
        case .tool(let t): t.key.map(String.init) ?? "ruler"
        case .addCapture: "add"
        case .pasteImage: "paste"
        }
    }
    #expect(names == ["V", "A", "T", "ruler", "R", "H", "S", "D", "B", "L", "K", "C", "O", "M", "E", "add", "paste"])
    // Every tool is reachable from the strip or its overflow.
    #expect(Tool.allCases.allSatisfy { EditorToolbar.entries.contains(.tool($0)) })
}
