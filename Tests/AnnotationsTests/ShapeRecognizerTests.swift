import CoreGraphics
import Foundation
import Testing
@testable import Annotations

private func wobble(_ i: Int) -> CGFloat { CGFloat((i * 7919) % 5) - 2 }   // deterministic ±2

@Test func recognizesWobblyLine() {
    let pts = (0...100).map { i in CGPoint(x: CGFloat(i) * 2, y: CGFloat(i) * 0.04 + wobble(i) * 0.5) }
    guard case .line(let a, let b)? = ShapeRecognizer.recognize(pts) else { Issue.record(); return }
    #expect(a == pts.first && b == pts.last)
}

@Test func recognizesCircle() {
    let pts = (0...60).map { i -> CGPoint in
        let t = CGFloat(i) / 60 * 2 * .pi
        let r = 50 + wobble(i)
        return CGPoint(x: 100 + r * cos(t), y: 100 + r * sin(t))
    }
    guard case .oval(let box)? = ShapeRecognizer.recognize(pts) else { Issue.record(); return }
    #expect(abs(box.width - 100) <= 6 && abs(box.height - 100) <= 6)
}

@Test func recognizesRectangle() {
    var pts: [CGPoint] = []
    for x in stride(from: 0, through: 120, by: 4) { pts.append(CGPoint(x: CGFloat(x), y: wobble(x))) }
    for y in stride(from: 0, through: 60, by: 4) { pts.append(CGPoint(x: 120 + wobble(y), y: CGFloat(y))) }
    for x in stride(from: 120, through: 0, by: -4) { pts.append(CGPoint(x: CGFloat(x), y: 60 + wobble(x))) }
    for y in stride(from: 60, through: 4, by: -4) { pts.append(CGPoint(x: wobble(y), y: CGFloat(y))) }
    guard case .rect(let box)? = ShapeRecognizer.recognize(pts) else { Issue.record(); return }
    #expect(abs(box.width - 120) <= 4 && abs(box.height - 60) <= 4)
}

@Test func scribbleStaysFreehand() {
    let zigzag = (0...40).map { i in CGPoint(x: CGFloat(i) * 5, y: i % 2 == 0 ? 0 : 40) }
    #expect(ShapeRecognizer.recognize(zigzag) == nil)
    // A dense back-and-forth scribble that ends where it began is not a rectangle either.
    let dense = (0...80).map { i in CGPoint(x: CGFloat(i % 2 == 0 ? 0 : 200), y: CGFloat(i) * 0.5) } + [.zero]
    #expect(ShapeRecognizer.recognize(dense) == nil)
    #expect(ShapeRecognizer.recognize([.zero, CGPoint(x: 1, y: 1)]) == nil)
}
