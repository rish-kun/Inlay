import Testing
@testable import InlayProtocol

@Test func jsonRoundTripsNestedValues() throws {
    let value: JSON = [
        "s": "quote \" backslash \\ slash / newline \n tab \t nul \u{0} bell \u{7} é 日本 😀",
        "n": [0, -3, 1.5, 1e-5, 12_345_678_901, -0.25],
        "b": [true, false, nil],
        "o": ["nested": ["deeper": []], "empty": [:]],
    ]
    let text = value.serialized()
    #expect(!text.contains("\n"))   // one line: the wire is newline-delimited
    #expect(try JSON.parse(text) == value)
    #expect(try JSON.parse(value.serialized(pretty: true)) == value)
    #expect(try JSON.parse(value.serialized(sortedKeys: true)) == value)
}

@Test func jsonKeepsKeyOrderAndFormatsNumbers() throws {
    let value: JSON = ["z": 1, "a": 2.5, "m": -0.0]
    #expect(value.serialized() == #"{"z":1,"a":2.5,"m":0}"#)
    #expect(value.serialized(sortedKeys: true) == #"{"a":2.5,"m":0,"z":1}"#)
    #expect(JSON.number(.infinity).serialized() == "null")
    #expect(JSON.number(1e300).serialized() == "1e+300")
    // Equality ignores key order.
    #expect(try JSON.parse(#"{"a":1,"b":[1,2]}"#) == JSON.parse(#"{"b":[1,2],"a":1}"#))
}

@Test func jsonParsesEscapesAndSurrogates() throws {
    let v = try JSON.parse(#"  "a\u00e9\ud83d\ude00\n\/"  "#)
    #expect(v.string == "aé😀\n/")
    #expect(try JSON.parse(#"[1, 2.5e2, -0.5, true, null]"#) == [1, 250, -0.5, true, nil])
    #expect(try JSON.parse(#"{"a":1,"a":2}"#)["a"] == 2)   // last one wins
    #expect(JSON.string("\u{2028}").serialized() == #""\u2028""#)
}

@Test func jsonRejectsMalformedInput() {
    let bad = ["", " ", "{", "[1,]", "[1 2]", "{\"a\" 1}", "{\"a\":1,}", "{a:1}", "01", "-", "1.", "1e", ".5", "+1",
               "tru", "nul", "1 2", "\"abc", "\"\\x\"", "\"\\u12\"", "\"\\ud800\"", "\"\\udc00x\"", "\"a\u{1}b\"", "'a'",
               "[1]x", "NaN", "1e400"]
    for text in bad {
        #expect(throws: JSONError.self, "\(text)") { try JSON.parse(text) }
    }
    // Malformed UTF-8 is rejected rather than repaired.
    #expect(throws: JSONError.self) { try JSON.parse(utf8: [0x22, 0xC3, 0x28, 0x22]) }
    // Hostile nesting can't overflow the stack.
    let deep = String(repeating: "[", count: JSON.maxDepth + 1) + String(repeating: "]", count: JSON.maxDepth + 1)
    #expect(throws: JSONError.self) { try JSON.parse(deep) }
    let ok = String(repeating: "[", count: 100) + String(repeating: "]", count: 100)
    #expect((try? JSON.parse(ok)) != nil)
}

@Test func requestAndResponseRoundTrip() throws {
    let req = Request(id: "r1", cmd: "doc.add", args: ["doc": "d3", "type": "arrow", "from": [40, 60], "to": [300, 180]], timeoutMs: 30_000)
    #expect(req.line == #"{"v":1,"id":"r1","cmd":"doc.add","args":{"doc":"d3","type":"arrow","from":[40,60],"to":[300,180]},"timeout_ms":30000}"#)
    let back = try Request(line: req.line)
    #expect(back == req)
    #expect(back["from"]?.doubles == [40, 60])
    #expect(back["missing"] == nil)

    let ok = Response.success("r1", ["doc": "d3"])
    #expect(try Response(line: ok.line) == ok)
    let fail = Response.failure("r1", ErrorInfo(code: .notFound, message: "No document d9", hint: "inlay doc list"))
    #expect(fail.line == #"{"v":1,"id":"r1","ok":false,"error":{"code":"not_found","message":"No document d9","hint":"inlay doc list"}}"#)
    let parsed = try Response(line: fail.line)
    #expect(parsed == fail)
    #expect(parsed.error?.code.exitCode == 6)

    #expect(throws: WireError.self) { try Request(line: #"{"v":1}"#) }
    #expect(throws: WireError.self) { try Request(line: #"{"v":1,"cmd":"status","args":[]}"#) }
    #expect(throws: WireError.self) { try Response(line: "not json") }
}

@Test func errorCodesMapToSpecExitCodes() {
    let expected: [ErrorCode: Int32] = [
        .internal: 1, .ioError: 1, .invalidState: 1, .noText: 1, .tooLarge: 1, .usage: 2, .unknownCommand: 2,
        .appUnreachable: 3, .permissionDenied: 4, .cancelled: 5, .notFound: 6, .busy: 7, .disabled: 8,
        .protocolMismatch: 9, .timeout: 124,
    ]
    #expect(expected.count == ErrorCode.allCases.count)
    for code in ErrorCode.allCases { #expect(code.exitCode == expected[code], "\(code)") }
}

@Test func socketPathResolution() {
    let tmp = "/var/folders/xy/abc/T/"
    #expect(WirePaths.socketPath(environment: [:], tempDirectory: tmp) == "/var/folders/xy/abc/T/dev.snapline.Snapline/inlay.sock")
    #expect(WirePaths.socketPath(environment: [:], selfTest: true, tempDirectory: tmp).hasSuffix("/inlay-selftest.sock"))
    #expect(WirePaths.socketPath(environment: ["INLAY_SOCKET": "/tmp/x.sock"], tempDirectory: tmp) == "/tmp/x.sock")
    #expect(WirePaths.socketPath(environment: ["INLAY_SOCKET": ""], tempDirectory: tmp).hasSuffix("/inlay.sock"))
    #expect(WirePaths.outDirectory(environment: [:], tempDirectory: tmp) == "/var/folders/xy/abc/T/dev.snapline.Snapline/out/")
    #expect(WirePaths.outDirectory(environment: ["INLAY_OUT_DIR": "/tmp/o"], tempDirectory: tmp) == "/tmp/o/")
    // The real per-user dir is short enough for sun_path.
    let real = WirePaths.socketPath(environment: [:])
    #expect(real.utf8.count <= WirePaths.maxSocketPathBytes)
    #expect(real.hasPrefix("/"))
}
