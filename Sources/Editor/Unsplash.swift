import Annotations
import Foundation

// Unsplash photos as backdrop backgrounds. The only part of Inlay that uses the network, and only
// when asked: the Unsplash tab being opened (a search, a topic, its thumbnails), a photo picked
// there, or `--unsplash` on the command line. Nothing connects at launch and nothing is fetched
// ahead. Follows Unsplash's API guidelines: image URLs are used as returned (hotlinked, sized with
// their own parameters), a photo's `download_location` is called when it's actually applied, and
// every use carries "Photo by <name> on Unsplash" with referral links.

/// A photo from the Unsplash API, with what the guidelines need to credit and count it.
public struct UnsplashPhoto: Sendable, Equatable, Identifiable {
    public let id: String
    public let summary: String?
    public let width: Int
    public let height: Int
    /// The photo's average colour (#RRGGBB), a placeholder while its thumbnail loads.
    public let color: String?
    /// A small rendition for the grid (~400 px wide).
    public let thumbURL: URL
    /// The original, which takes Imgix sizing parameters.
    public let rawURL: URL
    /// Called when the photo is used (`UnsplashClient.download`).
    public let downloadLocation: URL
    public let photographer: String
    public let photographerProfile: URL
    public let page: URL

    /// The credit kept with a document that uses it.
    public var credit: PhotoCredit {
        PhotoCredit(source: "unsplash", photoID: id, photographer: photographer,
                    photographerURL: UnsplashClient.referral(photographerProfile).absoluteString,
                    photoURL: UnsplashClient.referral(page).absoluteString)
    }

    /// The photo `width` pixels wide, as a JPEG (Unsplash scales it).
    public func imageURL(width: Int) -> URL {
        var c = URLComponents(url: rawURL, resolvingAgainstBaseURL: false)!
        var items = (c.queryItems ?? []).filter { !["w", "fm", "q", "fit"].contains($0.name) }
        items += [URLQueryItem(name: "w", value: String(width)), URLQueryItem(name: "fm", value: "jpg"), URLQueryItem(name: "q", value: "85"),
                  URLQueryItem(name: "fit", value: "max")]
        c.queryItems = items
        return c.url ?? rawURL
    }
}

public enum UnsplashError: Error, Equatable, Sendable {
    /// No access key in this build.
    case notConfigured
    case offline(String)
    /// The API said no: a bad key (401), too many requests this hour (403/429), not found (404)…
    case http(Int)
    case unreadable

    /// What the Unsplash tab (and the command line) says.
    public var message: String {
        switch self {
        case .notConfigured: "Unsplash isn't set up in this build."
        case .offline: "Couldn't reach Unsplash. Check your connection and try again."
        case .http(401): "Unsplash didn't accept this build's access key."
        case .http(403), .http(429): "Unsplash's limit for this hour is reached. Try again later."
        case .http(404): "That Unsplash photo wasn't found."
        case .http(let code): "Unsplash answered with an error (\(code))."
        case .unreadable: "Unsplash sent something Inlay couldn't read."
        }
    }
}

/// Talks to the Unsplash API with the build's access key. `transport` is the network (tests
/// stand in for it, so no test connects).
public struct UnsplashClient: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public let accessKey: String
    let transport: Transport
    static let api = URL(string: "https://api.unsplash.com")!

    public init(accessKey: String, transport: @escaping Transport = UnsplashClient.network) {
        self.accessKey = accessKey
        self.transport = transport
    }

    /// The key built into the app (Info.plist `InlayUnsplashAccessKey`, from
    /// Support/unsplash-access-key at build time), or `$INLAY_UNSPLASH_ACCESS_KEY`. Nil when empty.
    public static var configuredKey: String? {
        let env = ProcessInfo.processInfo.environment["INLAY_UNSPLASH_ACCESS_KEY"]
        let plist = Bundle.main.object(forInfoDictionaryKey: "InlayUnsplashAccessKey") as? String
        for k in [env, plist] {
            if let k = k?.trimmingCharacters(in: .whitespacesAndNewlines), !k.isEmpty { return k }
        }
        return nil
    }

    /// A client with the built-in key, or nil when this build has none.
    public static func configured() -> UnsplashClient? { configuredKey.map { UnsplashClient(accessKey: $0) } }

    /// A private, cache-free session made the first time it's needed (never at launch).
    public static let network: Transport = { request in try await session.data(for: request) }
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.timeoutIntervalForRequest = 20
        c.httpAdditionalHeaders = ["Accept-Version": "v1"]
        return URLSession(configuration: c)
    }()

    /// Curated starting points for the tab: (title, Unsplash topic slug).
    public static let topics: [(title: String, slug: String)] = [
        ("Wallpapers", "wallpapers"), ("Textures", "textures-patterns"), ("Nature", "nature"),
        ("Architecture", "architecture-interior"), ("Film", "film"),
    ]

    /// `url` with the referral parameters Unsplash asks links back to carry.
    public static func referral(_ url: URL) -> URL {
        var c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        c.queryItems = (c.queryItems ?? []).filter { $0.name != "utm_source" && $0.name != "utm_medium" }
            + [URLQueryItem(name: "utm_source", value: "inlay"), URLQueryItem(name: "utm_medium", value: "referral")]
        return c.url ?? url
    }

    /// Unsplash's home page, with the referral.
    public static let homepage = referral(URL(string: "https://unsplash.com/")!)

    // MARK: Requests

    /// Photos for a search, landscape first, safe for work.
    public func search(_ query: String, page: Int = 1, perPage: Int = 24) async throws(UnsplashError) -> [UnsplashPhoto] {
        let json = try await get("search/photos", ["query": query, "page": String(page), "per_page": String(perPage),
                                                    "orientation": "landscape", "content_filter": "high"])
        guard let results = (json as? [String: Any])?["results"] as? [[String: Any]] else { throw .unreadable }
        return results.compactMap(Self.photo)
    }

    /// A topic's photos.
    public func topic(_ slug: String, page: Int = 1, perPage: Int = 24) async throws(UnsplashError) -> [UnsplashPhoto] {
        let json = try await get("topics/\(slug)/photos", ["page": String(page), "per_page": String(perPage), "orientation": "landscape"])
        guard let results = json as? [[String: Any]] else { throw .unreadable }
        return results.compactMap(Self.photo)
    }

    public func photo(id: String) async throws(UnsplashError) -> UnsplashPhoto {
        guard let p = Self.photo(try await get("photos/\(id)", [:]) as? [String: Any] ?? [:]) else { throw .unreadable }
        return p
    }

    /// The bytes of a small rendition, for the grid.
    public func thumbnail(_ photo: UnsplashPhoto) async throws(UnsplashError) -> Data {
        try await fetch(URLRequest(url: photo.thumbURL), authorized: false)
    }

    /// The photo for use as a background (`width` pixels wide), and Unsplash told it was used
    /// (its `download_location`, as the guidelines require). Telling it is done alongside and
    /// doesn't hold the picture back; a failure there doesn't fail the download.
    public func download(_ photo: UnsplashPhoto, width: Int = 2400) async throws(UnsplashError) -> Data {
        async let tracked: Void? = try? trackDownload(photo)
        let data = try await fetch(URLRequest(url: photo.imageURL(width: width)), authorized: false)
        _ = await tracked
        return data
    }

    /// Counts a download (the photographer's statistics), as the guidelines ask when a photo is used.
    public func trackDownload(_ photo: UnsplashPhoto) async throws(UnsplashError) {
        _ = try await fetch(URLRequest(url: photo.downloadLocation), authorized: true)
    }

    private func get(_ path: String, _ query: [String: String]) async throws(UnsplashError) -> Any {
        var c = URLComponents(url: Self.api.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = c.url else { throw .unreadable }
        let data = try await fetch(URLRequest(url: url), authorized: true)
        guard let json = try? JSONSerialization.jsonObject(with: data) else { throw .unreadable }
        return json
    }

    /// One request. The key goes only to the API's own host, in a header (never in a URL, which
    /// could end up in a log), and is never printed.
    private func fetch(_ request: URLRequest, authorized: Bool) async throws(UnsplashError) -> Data {
        var r = request
        r.setValue("v1", forHTTPHeaderField: "Accept-Version")
        if authorized, r.url?.host == Self.api.host { r.setValue("Client-ID \(accessKey)", forHTTPHeaderField: "Authorization") }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await transport(r)
        } catch {
            throw .offline((error as NSError).localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw .http(http.statusCode) }
        return data
    }

    /// A photo from the API's JSON; nil if it lacks what's needed to show and credit it.
    static func photo(_ o: [String: Any]) -> UnsplashPhoto? {
        guard let id = o["id"] as? String, let urls = o["urls"] as? [String: Any], let links = o["links"] as? [String: Any],
              let user = o["user"] as? [String: Any], let name = user["name"] as? String,
              let userLinks = user["links"] as? [String: Any],
              let thumb = (urls["small"] as? String).flatMap(URL.init(string:)), let raw = (urls["raw"] as? String).flatMap(URL.init(string:)),
              let download = (links["download_location"] as? String).flatMap(URL.init(string:)),
              let page = (links["html"] as? String).flatMap(URL.init(string:)),
              let profile = (userLinks["html"] as? String).flatMap(URL.init(string:)) else { return nil }
        return UnsplashPhoto(id: id, summary: (o["alt_description"] as? String) ?? (o["description"] as? String),
                             width: o["width"] as? Int ?? 0, height: o["height"] as? Int ?? 0, color: o["color"] as? String,
                             thumbURL: thumb, rawURL: raw, downloadLocation: download, photographer: name,
                             photographerProfile: profile, page: page)
    }

    /// What `--unsplash` was given: a photo (`id:ID`, or a link to one on unsplash.com) or a search.
    public enum Reference: Equatable, Sendable {
        case photo(String)
        case search(String)

        public init(_ s: String) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.lowercased().hasPrefix("id:") {
                self = .photo(String(t.dropFirst(3)))
            } else if let url = URL(string: t), let host = url.host, host.hasSuffix("unsplash.com"),
                      url.pathComponents.count >= 3, url.pathComponents[1] == "photos" {
                // https://unsplash.com/photos/a-slug-of-words-ID: the id is the last word.
                self = .photo(String(url.pathComponents[2].split(separator: "-").last ?? Substring(url.pathComponents[2])))
            } else {
                self = .search(t)
            }
        }
    }

    /// The photo a reference names: itself, or the top result of the search.
    public func resolve(_ ref: Reference) async throws(UnsplashError) -> UnsplashPhoto? {
        switch ref {
        case .photo(let id): return try await photo(id: id)
        case .search(let q): return try await search(q, perPage: 10).first
        }
    }
}

extension UnsplashClient {
    /// Downloads `photo` (telling Unsplash it's used) and keeps it in the background store with
    /// its credit: the value a backdrop fill holds.
    public func backgroundPhoto(_ photo: UnsplashPhoto, store: BackgroundStore = .standard) async throws(UnsplashError) -> BackgroundPhoto {
        let data = try await download(photo)
        let credit = photo.credit, name = photo.summary
        // Scaling and encoding a large photo takes a moment: not on the caller's thread.
        let stored = await Task.detached(priority: .userInitiated) { try? store.add(data: data, name: name, credit: credit) }.value
        guard let stored else { throw .unreadable }
        return stored
    }
}

/// Where the app gets its Unsplash client: the built-in key's, unless a test stands in.
@MainActor
public enum Unsplash {
    public static var makeClient: () -> UnsplashClient? = { UnsplashClient.configured() }
}
