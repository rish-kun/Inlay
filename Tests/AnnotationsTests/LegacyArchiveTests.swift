import CoreGraphics
import Foundation
import Testing
import TestSupport
@testable import Annotations

// Capture history and copied annotations are JSON archives of `EditorDocument.Snapshot` and
// `Annotation`: ones written by older builds must still open, and the style variants must round-trip.

private let red = #"{"r":1,"g":0,"b":0,"a":1}"#
/// A style as the first builds wrote it: no arrow kind, text style, spotlight shape or blur mode.
private let oldStyle = #"{"color":\#(red),"sizeStep":2,"line":"solid","fill":"none"}"#

@Test func anOldCaptureHistoryDocumentStillOpens() throws {
    let json = #"""
    {"imageSize":[400,300],"scale":2,"cropRect":[[0,0],[400,300]],"spotlightDarkness":5,"outputScale":1,
     "annotations":[
      {"id":"6F1C1A52-3D7B-4B8E-9A55-0C1F7A9B0001","shape":{"arrow":{"from":[10,10],"to":[100,80]}},"style":\#(oldStyle)},
      {"id":"6F1C1A52-3D7B-4B8E-9A55-0C1F7A9B0002","shape":{"text":{"origin":[20,30],"string":"Hi"}},"style":\#(oldStyle)},
      {"id":"6F1C1A52-3D7B-4B8E-9A55-0C1F7A9B0003","shape":{"rect":{"_0":[[5,5],[50,40]]}},"style":\#(oldStyle)}],
     "backdrop":{"fill":{"solid":{"_0":\#(red)}},"padding":48,"shadow":0.5,"inset":0,"outerRadius":0,"innerRadius":10,"aspect":"free"}}
    """#
    let snapshot = try JSONDecoder().decode(EditorDocument.Snapshot.self, from: Data(json.utf8))
    let d = EditorDocument(restoring: snapshot)
    #expect(d.annotations.count == 3 && d.backdrop?.autoBalance == false)
    for a in d.annotations {
        #expect(a.style.arrow == .straight && a.style.text == .plain && a.style.conceal == .blur && !a.style.spotlightOval && a.turns == 0)
    }
    if case .arrow(_, _, let control) = d.annotations[0].shape { #expect(control == nil) } else { Issue.record("not an arrow") }
    #expect(Exporter.render(base: TestImages.solid(width: 400, height: 300, rgba: (255, 255, 255, 255)), document: d, scale: 2) != nil)
}

@Test func styleVariantsRoundTripThroughAnArchive() throws {
    func style(_ edit: (inout AnnotationStyle) -> Void) -> AnnotationStyle { var s = AnnotationStyle.default; edit(&s); return s }
    let annotations = [
        Annotation(id: UUID(), shape: .arrow(from: .zero, to: CGPoint(x: 90, y: 10), control: CGPoint(x: 45, y: 60)), style: style { $0.arrow = .curved }),
        Annotation(id: UUID(), shape: .arrow(from: .zero, to: CGPoint(x: 90, y: 10)), style: style { $0.arrow = .double }),
        Annotation(id: UUID(), shape: .text(origin: CGPoint(x: 5, y: 5), string: "Pill"), style: style { $0.text = .background }),
        Annotation(id: UUID(), shape: .text(origin: CGPoint(x: 5, y: 40), string: "Outline"), style: style { $0.text = .outline }),
        Annotation(id: UUID(), shape: .oval(CGRect(x: 10, y: 10, width: 40, height: 30)), style: style { $0.fill = .translucent }),
    ]
    let back = try JSONDecoder().decode([Annotation].self, from: JSONEncoder().encode(annotations))
    #expect(back == annotations)
}
