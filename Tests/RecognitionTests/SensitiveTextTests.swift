import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import Recognition

// Every "secret" here is made up. Prefixed keys are assembled at run time so no scanner mistakes
// this file for a leak.

private func kinds(_ line: String, context: String = "", _ only: Set<SensitiveKind> = SensitiveKind.defaults) -> [SensitiveKind] {
    SensitiveText.matches(in: line, context: context, kinds: only).map(\.kind)
}

private func matched(_ line: String, _ only: Set<SensitiveKind> = SensitiveKind.defaults) -> [String] {
    SensitiveText.matches(in: line, kinds: only).map { (line as NSString).substring(with: $0.range) }
}

/// A fake key body: letters and digits in a fixed shuffle, `n` long.
private func body(_ n: Int) -> String {
    let pool = Array("q7Rk2PzX9mWb4TfLs8JdN3vYc6HgE5uKa1")
    return String((0..<n).map { pool[($0 * 7 + 3) % pool.count] })
}

@Test func prefixedKeysAreFoundWithoutALabel() {
    let samples = ["sk-" + "proj-" + body(40), "sk" + "_live_" + body(24), "pk" + "_test_" + body(24), "gh" + "p_" + body(36),
                   "gh" + "o_" + body(36), "github" + "_pat_" + body(50), "xo" + "xb-" + "1234-5678-" + body(16),
                   "AK" + "IA" + "ABCDEFGHIJ234567", "AI" + "za" + body(35), "ey" + "J" + body(20) + "." + body(30) + "." + body(20)]
    for key in samples {
        #expect(matched("token was \(key) today") == [key], "\(key)")
        #expect(kinds("value \(key)") == [.key])
    }
}

@Test func unlabelledRandomStringsNeedLengthAndMixedCase() {
    // A 40-character hex git hash and long ordinary words aren't secrets on their own.
    #expect(kinds("commit 3f2a9c4e1b7d8f0a6c5e3b2d1f4a7c9e8b6d5f3a").isEmpty)
    #expect(kinds("internationalization counterrevolutionaries").isEmpty)
    #expect(kinds("release-2026-12-11-final-build-candidate").isEmpty)
    #expect(kinds("/Users/someone/Library/Caches/Inlay-build/products").isEmpty)
    // Mixed case, digits, high entropy, 32+ characters: a secret even with no label.
    #expect(kinds("x " + body(34)) == [.key])
}

@Test func labelledRandomStringsAreSecretsAtTwentyCharacters() {
    let hex = "9f2a7c41e0b35d86a2c9"   // 20 hex characters
    #expect(kinds("API key: \(hex)") == [.key])
    #expect(kinds("Build id: \(hex)").isEmpty)
    // The label may be a separate OCR line on the same row: it arrives as context.
    #expect(kinds(hex, context: "Client secret \(hex)") == [.key])
    // "monkey" ends in "key" but labels nothing.
    #expect(kinds("monkey \(hex)").isEmpty)
    // Entropy keeps a long ordinary word out even beside a label.
    #expect(kinds("token: aaaaaaaaaaaaaaaaaaaaaaaa1").isEmpty)
}

@Test func passwordValuesAreKeys() {
    #expect(matched("Password: hunter2!x") == ["hunter2!x"])
    // Already shown as dots on screen: nothing to hide.
    #expect(kinds("Password: ••••••••").isEmpty)
}

@Test func entropyOfOrdinaryWordsIsLow() {
    #expect(SensitiveText.entropy("internationalization") < 3.5)
    #expect(SensitiveText.entropy(body(32)) > 4.0)
}

@Test func cardsPassLuhnOnly() {
    // Visa's documented test number, grouped and not.
    #expect(matched("Card 4242 4242 4242 4242 exp 12/30") == ["4242 4242 4242 4242"])
    #expect(kinds("4111-1111-1111-1111") == [.card])
    // One digit off fails Luhn; a repeated digit passes Luhn but isn't a card; too short isn't one.
    #expect(!kinds("4242 4242 4242 4241").contains(.card))
    #expect(!kinds("0000 0000 0000 0000").contains(.card))
    #expect(!kinds("Order 424242424242").contains(.card))
    #expect(SensitiveText.luhn("79927398713") && !SensitiveText.luhn("79927398710"))
}

@Test func ibansPassTheirCheckDigits() {
    // The standard's example IBANs.
    #expect(matched("Pay to DE89 3704 0044 0532 0130 00 by Friday") == ["DE89 3704 0044 0532 0130 00"])
    #expect(kinds("GB82WEST12345698765432") == [.iban])
    #expect(!kinds("DE88 3704 0044 0532 0130 00").contains(.iban))
}

@Test func emailsAndIPs() {
    #expect(matched("mail jane.doe+test@example.co.uk now") == ["jane.doe+test@example.co.uk"])
    #expect(matched("host 192.168.1.20 up") == ["192.168.1.20"])
    #expect(matched("net 10.0.0.0/8") == ["10.0.0.0/8"])
    #expect(matched("v6 fe80::1c2b:3ff:fe4a:5b6c") == ["fe80::1c2b:3ff:fe4a:5b6c"])
    // Versions, out-of-range octets and clock times aren't addresses.
    #expect(kinds("Inlay v1.2.3.4").isEmpty)
    #expect(kinds("value 300.1.1.1").isEmpty)
    #expect(!kinds("at 12:30:45 today").contains(.ip))
}

@Test func phonesNeedTheShapeOfANumber() {
    #expect(kinds("Call +1 (415) 555-0132 today") == [.phone])
    #expect(!kinds("Version 2026 build 12345").contains(.phone))
}

@Test func linksLeaveEmailsToTheirOwnMatcher() {
    #expect(kinds("See https://example.com/reset?code=1 and me@example.com") == [.link, .email])
}

@Test func namesAreOptIn() {
    let line = "Meeting with Jane Appleseed tomorrow"
    #expect(kinds(line).isEmpty)
    #expect(kinds(line, [.name]) == [.name])
}

@Test func onlyTheKindsAskedForAreFound() {
    let line = "me@example.com 192.168.0.1"
    #expect(kinds(line, [.ip]) == [.ip])
    #expect(kinds(line, []) == [])
}

@Test func previewsNeverShowTheSecret() {
    let key = "sk-" + "proj-" + body(40)
    let p = SensitiveText.preview(key, kind: .key)
    #expect(p.hasPrefix("sk-…") && p.hasSuffix(String(key.suffix(4))) && p.count == 8)
    #expect(SensitiveText.preview("4242 4242 4242 4242", kind: .card) == "••4242")
    #expect(SensitiveText.preview("jane.doe@example.com", kind: .email) == "j…@example.com")
    #expect(SensitiveText.preview("DE89 3704 0044 0532 0130 00", kind: .iban) == "DE…3000")
    #expect(SensitiveText.preview("192.168.1.20", kind: .ip) == "192.…")
    #expect(SensitiveText.preview("hunter2!x", kind: .key) == "h…")
    // However long, at most a third shows.
    for n in [12, 20, 33, 64] {
        let s = body(n), shown = SensitiveText.preview(s, kind: .key).filter { $0 != "…" }.count
        #expect(shown * 3 <= n, "\(n): \(shown)")
    }
}

// MARK: - Range to box, on a rendered image with the real OCR

private func rendered(_ text: String, width: Int = 1400, height: Int = 160) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let font = CTFontCreateUIFontForLanguage(.system, 48, nil)!
    let attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)]
    ctx.textPosition = CGPoint(x: 30, y: 55)
    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs)), ctx)
    return ctx.makeImage()!
}

@Test func findingsAreBoxedOnTheirOwnCharacters() async {
    // Vision's word split and its reading of punctuation vary between runs on macOS 27, so ask up
    // to three times; the checks themselves stay strict.
    let image = rendered("Write to jane.doe@example.com today")
    var found = await Recognizer.sensitiveFindings(image, kinds: [.email]) ?? []
    for _ in 0..<2 where found.count != 1 { found = await Recognizer.sensitiveFindings(image, kinds: [.email]) ?? [] }
    #expect(found.map(\.kind) == [.email], "\(found.map(\.preview))")
    guard let box = found.first?.box else { return }
    // Inside the text's band (top-left origin), and only the address: "Write to" is left visible,
    // so the box starts well past the line's left edge and stops before "today".
    #expect(box.minY > 30 && box.maxY < 140, "\(box)")
    #expect(box.minX > 150 && box.width > 300 && box.maxX < 1200, "\(box)")
}

@Test func findingsRetryOnceAndUseTheWholeLineWhenARangeHasNoBox() async {
    struct Busy: Error {}
    var calls = 0
    let image = rendered("x")
    let found = await Recognizer.sensitiveFindings(image, kinds: [.email], retryAfter: .zero) { _ in
        calls += 1
        if calls == 1 { throw Busy() }
        return [Recognizer.BoxableLine(text: "mail me@example.com", box: CGRect(x: 100, y: 40, width: 400, height: 30)) { _ in nil }]
    }
    #expect(calls == 2)
    #expect(found?.count == 1 && found?.first?.text == "me@example.com")
    // The line's box, padded.
    #expect(found?.first.map { $0.box.contains(CGRect(x: 100, y: 40, width: 400, height: 30)) } == true)
}

@Test func anImageVisionCantReadIsNotAnAllClear() async {
    struct Busy: Error {}
    let found = await Recognizer.sensitiveFindings(rendered("x"), kinds: [.email], retryAfter: .zero) { _ in throw Busy() }
    #expect(found == nil)
}
