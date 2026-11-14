import Foundation
import Testing
@testable import Imaging

func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Int, _ tz: TimeZone) -> Date {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = tz
    return cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
}

// %T = 4 lowercase base-26 letters of (26^3 + quarter-seconds since local midnight).
// Matches Shottr's real file SCR-20261114-qahe.png, created 18:19:16.5 IST.
@Test func shottrSuffixMatchesObservedFile() {
    let ist = TimeZone(identifier: "Asia/Kolkata")!
    let d = date(2026, 11, 14, 18, 19, 16, ist).addingTimeInterval(0.5)
    #expect(FileNameTemplate.render("SCR-%Y%m%d-%T", date: d, timeZone: ist) == "SCR-20261114-qahe")
}

@Test func suffixSortsChronologically() {
    let tz = TimeZone(identifier: "UTC")!
    let a = FileNameTemplate.render("%T", date: date(2026, 1, 1, 9, 0, 0, tz), timeZone: tz)
    let b = FileNameTemplate.render("%T", date: date(2026, 1, 1, 9, 0, 1, tz), timeZone: tz)
    #expect(a < b && a.count == 4)
}

@Test func dateTokens() {
    let tz = TimeZone(identifier: "UTC")!
    #expect(FileNameTemplate.render("%Y-%m-%d %H.%M.%S", date: date(2026, 3, 4, 5, 6, 7, tz), timeZone: tz) == "2026-03-04 05.06.07")
}

@Test func unknownTokensPassThrough() {
    #expect(FileNameTemplate.render("a%Qb%", date: .now, timeZone: .gmt) == "a%Qb%")
}

@Test func neverEmitsPathSeparatorsOrColons() {
    let tz = TimeZone(identifier: "UTC")!
    #expect(!FileNameTemplate.render("a/b:c", date: .now, timeZone: tz).contains(where: { "/:".contains($0) }))
}
