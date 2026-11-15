import CoreGraphics
import Testing
@testable import Editor

@Test @MainActor func insertedImageRectRespectsSourceScale() {
    let limit = CGSize(width: 10_000, height: 10_000), c = CGPoint(x: 500, y: 500)
    #expect(EditorWindowController.insertedRect(imageSize: CGSize(width: 200, height: 100), sourceScale: 1, docScale: 2, center: c, limit: limit)
            == CGRect(x: 300, y: 400, width: 400, height: 200))
    #expect(EditorWindowController.insertedRect(imageSize: CGSize(width: 200, height: 100), sourceScale: 2, docScale: 2, center: c, limit: limit)
            == CGRect(x: 400, y: 450, width: 200, height: 100))
    #expect(EditorWindowController.insertedRect(imageSize: CGSize(width: 4000, height: 2000), sourceScale: 2, docScale: 2, center: c,
                                                limit: CGSize(width: 1000, height: 1000)).size == CGSize(width: 1000, height: 500))
}
