import Foundation
import Testing
@testable import Library

private func entry(_ path: String, title: String, tags: [String] = [], text: String = "", summary: String = "",
                   app: String? = nil, kind: CaptureKind = .screenshot, at seconds: TimeInterval = 0) -> LibraryEntry {
    LibraryEntry(path: path, kind: kind, created: Date(timeIntervalSince1970: 1_800_000_000 + seconds),
                 pixelWidth: 100, pixelHeight: 50, app: app,
                 description: CaptureDescription(title: title, summary: summary, tags: tags, text: text))
}

@Test func upsertThenReadBack() throws {
    let index = try LibraryIndex(url: nil)
    let e = entry("/a.png", title: "Stripe API keys", tags: ["stripe", "settings"], text: "Secret key\nsk_live", app: "Safari")
    try index.upsert(e)
    #expect(try index.entry(path: "/a.png") == e)
    #expect(index.count == 1)
}

@Test func upsertReplacesByPathAndReindexes() throws {
    let index = try LibraryIndex(url: nil)
    try index.upsert(entry("/a.png", title: "Old title"))
    try index.upsert(entry("/a.png", title: "Brand new heading"))
    #expect(index.count == 1)
    #expect(try index.search("old").isEmpty)
    #expect(try index.search("brand").map(\.path) == ["/a.png"])
}

@Test func searchMatchesPrefixesAndEveryWord() throws {
    let index = try LibraryIndex(url: nil)
    try index.upsert(entry("/a.png", title: "Xcode build settings"))
    try index.upsert(entry("/b.png", title: "Build failure log", text: "error: linker command failed"))
    #expect(Set(try index.search("buil").map(\.path)) == ["/a.png", "/b.png"])
    #expect(try index.search("build sett").map(\.path) == ["/a.png"])
    #expect(try index.search("linker").map(\.path) == ["/b.png"])
}

@Test func titleOutranksBodyText() throws {
    let index = try LibraryIndex(url: nil)
    try index.upsert(entry("/body.png", title: "Terminal", text: "invoice invoice details", at: 10))
    try index.upsert(entry("/title.png", title: "Invoice for March", at: 0))
    #expect(try index.search("invoice").first?.path == "/title.png")
}

@Test func emptyQueryListsNewestFirstAndKindFilters() throws {
    let index = try LibraryIndex(url: nil)
    try index.upsert(entry("/old.png", title: "One", at: 0))
    try index.upsert(entry("/new.mp4", title: "Two", kind: .recording, at: 100))
    try index.upsert(entry("/mid.png", title: "Three", at: 50))
    #expect(try index.search("").map(\.path) == ["/new.mp4", "/mid.png", "/old.png"])
    #expect(try index.search("  ", kind: .screenshot).map(\.path) == ["/mid.png", "/old.png"])
    #expect(try index.search("two", kind: .screenshot).isEmpty)
    #expect(try index.search("two", kind: .recording).map(\.path) == ["/new.mp4"])
    #expect(try index.search("", limit: 1).count == 1)
}

@Test func querySyntaxIsTreatedAsText() throws {
    let index = try LibraryIndex(url: nil)
    try index.upsert(entry("/a.png", title: "NOT a keyword", text: "user@example.com"))
    // FTS operators, quotes, stars, colons and dashes must not throw or change the meaning.
    for q in ["\"", "NOT", "title:foo", "-x", "a*", "(", "AND OR", "user@example.com"] {
        _ = try index.search(q)
    }
    #expect(try index.search("NOT").map(\.path) == ["/a.png"])
    #expect(try index.search("user@example.com").map(\.path) == ["/a.png"])
    #expect(LibraryIndex.matchExpression("  ") == nil)
    #expect(LibraryIndex.matchExpression("a\"b c") == "\"a b\"* \"c\"*")
}

@Test func punctuatedWordsMatchTheWayTheyWereIndexed() throws {
    let index = try LibraryIndex(url: nil)
    try index.upsert(entry("/qr.png", title: "Menu", tags: ["qr-code", "safari"], text: "see foo-bar.baz_v2"))
    try index.upsert(entry("/other.png", title: "Bar foo"))
    #expect(try index.search("qr-code").map(\.path) == ["/qr.png"])
    #expect(try index.search("foo-bar").map(\.path) == ["/qr.png"])        // adjacent, in order
    #expect(try index.search("foo-bar.baz_v").map(\.path) == ["/qr.png"])  // last piece as a prefix
    #expect(Set(try index.search("foo bar").map(\.path)) == ["/qr.png", "/other.png"])
}

@Test func removeMoveAndPrune() throws {
    let index = try LibraryIndex(url: nil)
    try index.upsert(entry("/a.png", title: "Alpha"))
    try index.upsert(entry("/b.png", title: "Bravo"))
    try index.upsert(entry("/c.png", title: "Charlie"))
    try index.remove(path: "/a.png")
    #expect(try index.search("alpha").isEmpty)
    try index.move(from: "/b.png", to: "/bravo-renamed.png")
    #expect(try index.search("bravo").map(\.path) == ["/bravo-renamed.png"])
    #expect(try index.prune { $0 != "/c.png" } == 1)
    #expect(try index.search("").map(\.path) == ["/bravo-renamed.png"])
}

@Test func persistsAcrossReopen() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-library-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "Library.sqlite")
    do {
        let index = try LibraryIndex(url: url)
        try index.upsert(entry("/a.png", title: "Kept on disk"))
    }
    let reopened = try LibraryIndex(url: url)
    #expect(try reopened.search("disk").map(\.path) == ["/a.png"])
}
