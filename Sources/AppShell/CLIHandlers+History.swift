import CoreGraphics
import Foundation
import InlayProtocol

// history.* (spec §3.3): the kept captures Restore Previous Capture uses.

extension CLIHandlers {
    static var history: [String: CLIHandler] {
        [
            "history.list": { _, ctx throws(CLIError) in
                guard ctx.settings.keepCaptureHistory, let store = ctx.coordinator.history else { return ["entries": .array([])] }
                let rows = await CLIHistoryStore.rows(store)
                return ["entries": .array(rows.map(\.json))]
            },
            "history.restore": { req, ctx throws(CLIError) in
                let entry = try await ctx.coordinator.cliLoadHistory(req.argString("id") ?? "latest")
                try CLIFileWrite.checkCancelled()   // timed out or hung up while reading: open nothing
                let show = req.argBool("show") ?? false
                let doc = ctx.sessions.register(image: entry.image, scale: entry.scale, historyID: entry.id, source: "history",
                                                restoring: entry.document.map { ($0, entry.images) }, show: show)
                return ["doc": .string(doc), "width": JSON(entry.image.width), "height": JSON(entry.image.height),
                        "scale": .number(Double(entry.scale)), "capture": .string(entry.id)]
            },
            "history.delete": { req, ctx throws(CLIError) in
                guard ctx.settings.keepCaptureHistory, let store = ctx.coordinator.history else {
                    throw .notFound("Capture history is off.", hint: "inlay settings set keep-capture-history true")
                }
                let id = try CaptureCoordinator.cliResolveHistory(req.argString("id") ?? "", ids: await CLIHistoryStore.ids(store))
                try CLIFileWrite.checkCancelled()
                store.remove(id)
                return ["deleted": .array([.string(id)])]
            },
            "history.clear": { req, ctx throws(CLIError) in
                guard req.argBool("yes") == true else { throw .usage("history clear deletes every kept capture: pass --yes.") }
                let count = if let store = ctx.coordinator.history { await CLIHistoryStore.ids(store).count } else { 0 }
                try CLIFileWrite.checkCancelled()
                ctx.coordinator.clearCaptureHistory()
                return ["deleted": JSON(count)]
            },
        ]
    }
}

/// Reads the history folder for the command line, off the main thread, once the writes already
/// asked for have landed (a capture just taken is listed).
enum CLIHistoryStore {
    struct Row: Equatable, Sendable {
        var id: String
        var created: Date?
        var width: Int?
        var height: Int?
        var edited: Bool
        var annotations: Int

        var json: JSON {
            ["id": .string(id), "created": created.map { .string(CLIHistoryStore.iso($0)) } ?? .null,
             "width": width.map { JSON($0) } ?? .null, "height": height.map { JSON($0) } ?? .null,
             "edited": .bool(edited), "annotations": JSON(annotations)]
        }
    }

    /// Entry ids, newest first; expired ones are left out.
    static func ids(_ history: CaptureHistory) async -> [String] {
        await Task.detached(priority: .userInitiated) { () -> [String] in
            history.drain(timeout: 2)
            return listIDs(history)
        }.value
    }

    static func rows(_ history: CaptureHistory) async -> [Row] {
        await Task.detached(priority: .userInitiated) { () -> [Row] in
            history.drain(timeout: 2)
            return listIDs(history).map { row(history.directory.appending(path: $0), id: $0) }
        }.value
    }

    private static func listIDs(_ history: CaptureHistory) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: history.directory.path)) ?? []
        let now = history.now().timeIntervalSince1970
        return names.filter { name in
            guard !name.hasPrefix("."), let created = created(fromID: name) else { return false }
            return now - created.timeIntervalSince1970 <= history.maxAge
        }.sorted(by: >)
    }

    /// One entry's facts, from its meta.json and document.json.
    static func row(_ dir: URL, id: String) -> Row {
        func object(_ name: String) -> [String: Any]? {
            (try? Data(contentsOf: dir.appending(path: name))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        let meta = object("meta.json")
        let document = object("document.json")
        return Row(id: id, created: created(fromID: id), width: meta?["width"] as? Int, height: meta?["height"] as? Int,
                   edited: document != nil, annotations: (document?["annotations"] as? [Any])?.count ?? 0)
    }

    /// Ids start with the capture time in nanoseconds since 1970 (19 digits).
    static func created(fromID id: String) -> Date? {
        guard id.count >= 19, let ns = UInt64(id.prefix(19)) else { return nil }
        return Date(timeIntervalSince1970: Double(ns) / 1e9)
    }

    static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }
}
