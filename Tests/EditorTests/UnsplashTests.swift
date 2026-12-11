import Annotations
import Foundation
import ImageIO
import Testing
import TestSupport
import UniformTypeIdentifiers
@testable import Editor

// The Unsplash client against a stand-in network: nothing here connects. It sends the key only to
// the API, counts a photo's download when it's used, and keeps its credit with referral links.

/// Records every request and answers from canned JSON and a tiny PNG.
final class FakeUnsplash: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    var status = 200

    static func photoJSON(_ id: String, name: String = "Jane Doe") -> [String: Any] {
        ["id": id, "alt_description": "palm shadows on a wall", "width": 4000, "height": 3000, "color": "#C0A080",
         "urls": ["raw": "https://images.unsplash.com/photo-\(id)?ixid=abc", "small": "https://images.unsplash.com/photo-\(id)?w=400"],
         "links": ["html": "https://unsplash.com/photos/\(id)", "download_location": "https://api.unsplash.com/photos/\(id)/download?ixid=abc"],
         "user": ["name": name, "links": ["html": "https://unsplash.com/@jane"]]]
    }

    var transport: UnsplashClient.Transport {
        { [self] request in
            lock.withLock { requests.append(request) }
            let url = request.url!
            let body: Data
            if url.host == "images.unsplash.com" {
                body = Self.png
            } else if url.path.hasSuffix("/download") {
                body = Data(#"{"url":"https://images.unsplash.com/x"}"#.utf8)
            } else if url.path == "/search/photos" {
                body = try JSONSerialization.data(withJSONObject: ["total": 2, "results": [Self.photoJSON("AAA111"), Self.photoJSON("BBB222", name: "Sam")]])
            } else if url.path.hasPrefix("/photos/") {
                body = try JSONSerialization.data(withJSONObject: Self.photoJSON(String(url.path.dropFirst(8))))
            } else {
                body = try JSONSerialization.data(withJSONObject: [Self.photoJSON("TOPIC1")])
            }
            let code = url.host == "api.unsplash.com" ? status : 200
            return (body, HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!)
        }
    }

    static let png: Data = {
        let image = TestImages.horizontalGradient(width: 48, height: 32)
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }()
}

@Test func unsplashSearchesWithTheKeyAndCountsAPhotoWhenItsUsed() async throws {
    let fake = FakeUnsplash()
    let client = UnsplashClient(accessKey: "test-key", transport: fake.transport)
    let photos = try await client.search("palm shadows")
    #expect(photos.map(\.id) == ["AAA111", "BBB222"])
    let search = try #require(fake.requests.first)
    #expect(search.value(forHTTPHeaderField: "Authorization") == "Client-ID test-key")
    #expect(search.url?.absoluteString.contains("test-key") == false)            // never in a URL
    #expect(search.url?.query?.contains("query=palm%20shadows") == true)

    let dir = FileManager.default.temporaryDirectory.appending(path: "inlay-unsplash-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let stored = try await client.backgroundPhoto(photos[0], store: BackgroundStore(directory: dir))
    // Used: the image itself (hotlinked, sized by Unsplash) and its download location, once.
    let image = try #require(fake.requests.first { $0.url?.host == "images.unsplash.com" })
    #expect(image.url?.absoluteString.contains("w=2400") == true && image.value(forHTTPHeaderField: "Authorization") == nil)
    let counted = fake.requests.filter { $0.url?.path == "/photos/AAA111/download" }
    #expect(counted.count == 1 && counted[0].value(forHTTPHeaderField: "Authorization") == "Client-ID test-key")
    // The credit goes with the photo, with referral links.
    let credit = try #require(stored.credit)
    #expect(credit.text == "Photo by Jane Doe on Unsplash")
    #expect(credit.photographerURL == "https://unsplash.com/@jane?utm_source=inlay&utm_medium=referral")
    #expect(credit.photoURL == "https://unsplash.com/photos/AAA111?utm_source=inlay&utm_medium=referral")
    #expect(stored.width == 48 && BackgroundStore(directory: dir).contains(stored))
}

@Test func unsplashErrorsAndReferencesReadPlainly() async {
    let fake = FakeUnsplash()
    fake.status = 403
    let client = UnsplashClient(accessKey: "k", transport: fake.transport)
    await #expect(throws: UnsplashError.http(403)) { _ = try await client.topic("wallpapers") }
    #expect(UnsplashError.http(403).message == "Unsplash's limit for this hour is reached. Try again later.")
    #expect(UnsplashError.notConfigured.message == "Unsplash isn't set up in this build.")
    #expect(UnsplashClient.Reference("id:Dwu85P9SOIk") == .photo("Dwu85P9SOIk"))
    #expect(UnsplashClient.Reference("https://unsplash.com/photos/a-palm-tree-shadow-Dwu85P9SOIk") == .photo("Dwu85P9SOIk"))
    #expect(UnsplashClient.Reference("palm shadows") == .search("palm shadows"))
}
