import Annotations
import Foundation
import os

// Per-app styles: the look each app's captures were last finished with, so the next capture from
// that app starts in it. Learned from finished documents (copied, saved, pinned, dragged out,
// exported, or closed with edits), or pinned by the user as a rule. Kept in one small JSON file in
// Application Support; nothing ever leaves the Mac.

/// Where a style that applies came from. Pinned rules beat learned patterns.
enum StyleSource: String, Sendable {
    case learned, pinned
}

/// What Inlay knows about one app's styles.
struct AppStyleRecord: Codable, Equatable, Sendable {
    /// One finished document's look. `doc` tells documents apart, so finishing the same document
    /// twice (Copy, then Save) counts once, with its latest look.
    struct Finish: Codable, Equatable, Sendable {
        var doc: UUID
        var style: AppStyle
        var at: Date
    }

    var app: SourceApp
    /// Oldest first, at most `AppStyles.finishLimit`.
    var finishes: [Finish] = []
    /// The user's rule for this app: used whatever they finish with.
    var pinned: AppStyle?
    /// Off: "Don't learn for this app". Nothing is recorded; a pinned rule still applies.
    var learns = true
    var updated: Date

    /// The learned pattern: the same look for the last `AppStyles.confidence` finishes. A plain
    /// look (no backdrop, no effects) is a pattern too, with nothing to apply.
    var learned: AppStyle? {
        guard learns, finishes.count >= AppStyles.confidence else { return nil }
        let last = finishes.suffix(AppStyles.confidence).map(\.style)
        guard let first = last.first, last.allSatisfy({ $0.sameLook(as: first) }) else { return nil }
        return first
    }

    /// The style a new capture from this app gets, and why; `learning` false ignores what was learned
    /// (the global switch is off), leaving pinned rules.
    func style(learning: Bool = true) -> (style: AppStyle, source: StyleSource)? {
        if let pinned { return (pinned, .pinned) }
        if learning, let learned, !learned.isPlain { return (learned, .learned) }
        return nil
    }

    private enum CodingKeys: String, CodingKey { case app, finishes, pinned, learns, updated }

    init(app: SourceApp, updated: Date) {
        self.app = app
        self.updated = updated
    }

    /// Tolerant of a file from a later version: anything missing takes its default.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        app = try c.decode(SourceApp.self, forKey: .app)
        finishes = (try? c.decodeIfPresent([Finish].self, forKey: .finishes)) ?? []
        pinned = try? c.decodeIfPresent(AppStyle.self, forKey: .pinned)
        learns = (try? c.decodeIfPresent(Bool.self, forKey: .learns)) ?? true
        updated = (try? c.decodeIfPresent(Date.self, forKey: .updated)) ?? .distantPast
    }
}

/// The store, plus which style each open editor was given (so its Undo, and learning from it, know).
@MainActor
final class AppStyles {
    /// Posted after every change, for Settings ▸ Styles.
    nonisolated static let didChange = Notification.Name("InlayAppStylesDidChange")
    /// How many finishes in a row with the same look make a pattern.
    nonisolated static let confidence = 2
    /// Finishes kept per app: enough to show a pattern forming, small enough to stay a few KB.
    nonisolated static let finishLimit = 4
    /// Apps kept; past it the one used longest ago goes (a pinned app only when every app is pinned).
    nonisolated static let appLimit = 60

    /// Nil keeps everything in memory (tests that don't look at the file).
    private let file: URL?
    private let now: () -> Date
    private(set) var records: [String: AppStyleRecord] = [:]

    init(file: URL?, now: @escaping () -> Date = Date.init) {
        self.file = file
        self.now = now
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let file, let data = try? Data(contentsOf: file), let list = try? decoder.decode([AppStyleRecord].self, from: data) {
            for r in list { records[r.app.key] = r }
        }
        updatePhotos()
    }

    /// The background photos the records name (pinned rules and kept finishes), readable from any
    /// thread: `BackgroundStore.references` asks for them so pruning never removes a photo a style
    /// would draw.
    nonisolated let photos = OSAllocatedUnfairLock<Set<String>>(initialState: [])

    /// A source for `BackgroundStore.references.register`.
    nonisolated var photoSource: @Sendable () -> Set<String> {
        let photos = photos
        return { photos.withLock { $0 } }
    }

    private func updatePhotos() {
        let ids = Set(records.values.flatMap { r in [r.pinned].compactMap { $0 } + r.finishes.map(\.style) }.compactMap { $0.backdrop?.photoID })
        photos.withLock { $0 = ids }
    }

    /// `~/Library/Application Support/<bundle id>/AppStyles.json`.
    static var standardFile: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appending(path: Bundle.main.bundleIdentifier ?? "dev.snapline.Snapline").appending(path: "AppStyles.json")
    }

    // MARK: Reading

    /// Most recently used first.
    var sorted: [AppStyleRecord] {
        records.values.sorted { $0.updated != $1.updated ? $0.updated > $1.updated : $0.app.name < $1.app.name }
    }

    func record(for app: SourceApp) -> AppStyleRecord? { records[app.key] }

    /// The style a capture from `app` gets, if there's a confident one.
    func style(for app: SourceApp, learning: Bool = true) -> (style: AppStyle, source: StyleSource)? {
        records[app.key]?.style(learning: learning)
    }

    /// An app by bundle id (exact, any case) or name (exact, then the only one containing it), as
    /// agents and the command line name them.
    func find(_ query: String) -> AppStyleRecord? {
        let q = query.lowercased()
        let all = Array(records.values)
        if let r = all.first(where: { $0.app.bundleID?.lowercased() == q }) { return r }
        if let r = all.first(where: { $0.app.name.lowercased() == q }) { return r }
        let partial = all.filter { $0.app.name.lowercased().contains(q) || ($0.app.bundleID?.lowercased().contains(q) ?? false) }
        return partial.count == 1 ? partial[0] : nil
    }

    // MARK: Changing

    /// A document from `app` was finished looking like `style`. Nothing while the app doesn't learn.
    func recordFinish(_ style: AppStyle, for app: SourceApp, doc: UUID) {
        var r = records[app.key] ?? AppStyleRecord(app: app, updated: now())
        guard r.learns else { return }
        r.app = app   // the name as the app shows it now
        let finish = AppStyleRecord.Finish(doc: doc, style: style, at: now())
        if let i = r.finishes.firstIndex(where: { $0.doc == doc }) {
            guard !r.finishes[i].style.sameLook(as: style) else { return }   // the same document finished again, unchanged
            r.finishes.remove(at: i)
        }
        r.finishes.append(finish)
        r.finishes = Array(r.finishes.suffix(Self.finishLimit))
        r.updated = now()
        put(r)
    }

    /// Makes `style` the app's rule (nil: back to learning).
    func pin(_ style: AppStyle?, for app: SourceApp) {
        var r = records[app.key] ?? AppStyleRecord(app: app, updated: now())
        r.pinned = style
        r.updated = now()
        put(r)
    }

    /// "Don't learn for this app" (and back). Turning it off drops what was learned.
    func setLearns(_ on: Bool, for app: SourceApp) {
        var r = records[app.key] ?? AppStyleRecord(app: app, updated: now())
        r.learns = on
        if !on { r.finishes = [] }
        r.updated = now()
        put(r)
    }

    /// Forgets everything about the app: what was learned, its rule, and "don't learn".
    func forget(_ app: SourceApp) {
        guard records.removeValue(forKey: app.key) != nil else { return }
        save()
    }

    private func put(_ r: AppStyleRecord) {
        records[r.app.key] = r
        trim()
        save()
    }

    private func trim() {
        while records.count > Self.appLimit {
            let byAge = records.values.sorted { $0.updated < $1.updated }
            guard let victim = byAge.first(where: { $0.pinned == nil }) ?? byAge.first else { return }
            records[victim.app.key] = nil
        }
    }

    /// Written whole on each change (a few KB at most, and changes are rare: one per finished capture).
    private func save() {
        updatePhotos()
        NotificationCenter.default.post(name: Self.didChange, object: self)
        guard let file else { return }
        let list = sorted
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(list).write(to: file, options: .atomic)
        } catch {
            // Not worth interrupting anyone over: styles are a convenience and are learned again.
        }
    }

    // MARK: Open editors

    /// What each open editor got: a token telling its finishes apart, and the style auto-applied to it.
    struct EditorState {
        var token = UUID()
        var applied: AppStyle?
    }
    var editors: [ObjectIdentifier: EditorState] = [:]
}
