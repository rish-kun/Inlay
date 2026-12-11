import Annotations
import CoreGraphics
import Dispatch
import Editor
import Foundation
import InlayProtocol

// The documents the CLI addresses (spec §1.7): `d<N>` ids for the app's run, each an editor made
// lazily and kept hidden unless shown; `a<N>` ids for annotations, unique in their document and
// never reused; `--key` idempotence; idle and LRU closing of hidden agent documents; editors the
// human opened join as `source: "editor"`.

/// One document.
@MainActor
final class CLIDocument {
    let id: String
    /// capture | file | clipboard | history | editor
    let source: String
    /// The editor, once made (`CLISessions.editor(for:)`).
    fileprivate(set) var editor: EditorWindowController?
    /// What the editor is made from, until it is.
    fileprivate var pending: (image: CGImage, scale: CGFloat, historyID: String?, restoring: (EditorDocument.Snapshot, [UUID: CGImage])?)?
    fileprivate(set) var lastUsed = ContinuousClock.now
    /// The editor has been on screen once (sized and placed); showing it again puts it back.
    fileprivate var shownOnce = false
    /// Annotation ids both ways.
    private var aByUUID: [UUID: String] = [:]
    private var uuidByA: [String: UUID] = [:]
    private var nextA = 0
    /// `doc add --key`.
    var keys: [String: UUID] = [:]
    /// Exports so far, for default file names (`d3-1.png`).
    var exports = 0
    /// The app a capture came from (per-app styles), given to its editor when that's made.
    var sourceApp: SourceApp? {
        didSet { editor?.sourceApp = sourceApp }
    }

    fileprivate init(id: String, source: String) {
        self.id = id
        self.source = source
    }

    /// Opened by the human (not subject to idle or LRU closing).
    var isHumans: Bool { source == "editor" }
    var isShown: Bool { editor?.scriptIsShown ?? false }

    /// The pixel size and scale, without making the editor.
    var size: CGSize {
        if let e = editor { return e.editorDocument.imageSize }
        guard let p = pending else { return .zero }
        return CGSize(width: p.image.width, height: p.image.height)
    }

    var scale: CGFloat { editor?.scriptScale ?? pending?.scale ?? 1 }

    /// Annotations a document restored from history brings, before its editor is made.
    var pendingAnnotations: Int { pending?.restoring?.0.annotations.count ?? 0 }

    /// The image OCR reads (document pixels), without making the editor.
    var baseImage: CGImage? { editor?.baseImage ?? pending?.image }

    /// `a<N>` for an annotation, given (in z-order, bottom first) the first time it's asked for.
    func annotationID(_ uuid: UUID) -> String {
        if let a = aByUUID[uuid] { return a }
        nextA += 1
        let a = "a\(nextA)"
        aByUUID[uuid] = a
        uuidByA[a] = uuid
        return a
    }

    func uuid(_ a: String) -> UUID? { uuidByA[a] }

    /// Gives ids to every annotation, bottom first, so numbering follows z-order.
    func numberAnnotations() {
        for a in editor?.editorDocument.annotations ?? [] { _ = annotationID(a.id) }
    }
}

/// The documents the CLI can address.
@MainActor
public final class CLISessions {
    /// Makes the editors (`cliOpenEditor`) and lists the human's (`cliOpenEditors`).
    weak var coordinator: CaptureCoordinator?
    /// Hidden agent documents: at most this many stay open, each closed after this long idle.
    var maxHidden = WireLimits.maxHiddenDocuments
    var idleLimit: Duration = .seconds(WireLimits.idleDocumentSeconds)

    private var docs: [CLIDocument] = []
    private var nextID = 0
    private var lastID: String?
    private var idleTimer: DispatchWorkItem?

    public init(coordinator: CaptureCoordinator? = nil) {
        self.coordinator = coordinator
    }

    // MARK: Registering

    /// Registers a new document for an image (its editor made lazily, or now if `show`). Returns `d<N>`.
    @discardableResult
    func register(image: CGImage, scale: CGFloat, historyID: String?, source: String,
                  restoring: (EditorDocument.Snapshot, [UUID: CGImage])? = nil, show: Bool) -> String {
        sync()
        nextID += 1
        let doc = CLIDocument(id: "d\(nextID)", source: source)
        doc.pending = (image, scale, historyID, restoring)
        docs.append(doc)
        touch(doc)
        if show, let editor = editor(for: doc) {
            doc.shownOnce = true
            editor.scriptShow(firstTime: true)
        }
        enforceCap(keeping: doc)
        return doc.id
    }

    /// Open documents, for `status.docs`.
    var count: Int {
        sync()
        return docs.count
    }

    /// Every open document, oldest first (the human's editors included).
    var all: [CLIDocument] {
        sync()
        return docs
    }

    // MARK: Looking up

    /// The document `ref` names (`d<N>` or `last`), marked used.
    func document(_ ref: String) throws(CLIError) -> CLIDocument {
        sync()
        let id = ref == "last" ? lastID : ref
        guard let id, let doc = docs.first(where: { $0.id == id }) else {
            throw CLIError.notFound(ref == "last" ? "No document has been used yet" : "No document \(ref)", hint: "inlay doc list")
        }
        touch(doc)
        return doc
    }

    /// The document's editor, made (hidden) the first time it's needed.
    func editor(for doc: CLIDocument) -> EditorWindowController? {
        if let e = doc.editor { return e }
        guard let p = doc.pending, let coordinator else { return nil }
        let e = coordinator.cliOpenEditor(image: p.image, scale: p.scale, historyID: p.historyID, restoring: p.restoring, present: false)
        if let app = doc.sourceApp { e.sourceApp = app }
        doc.editor = e
        doc.pending = nil
        return e
    }

    /// The document `ref` names, with its editor.
    func editor(_ ref: String) throws(CLIError) -> (CLIDocument, EditorWindowController) {
        let doc = try document(ref)
        guard let e = editor(for: doc) else { throw CLIError.internal("Couldn't open an editor for \(doc.id)") }
        return (doc, e)
    }

    // MARK: Showing, hiding, closing

    func show(_ doc: CLIDocument) {
        guard let e = editor(for: doc) else { return }
        e.scriptShow(firstTime: !doc.shownOnce)
        doc.shownOnce = true
        scheduleIdleClose()
    }

    func hide(_ doc: CLIDocument) {
        doc.editor?.scriptHide()
        touch(doc)
        enforceCap(keeping: doc)
    }

    /// Closes the editor the normal way (kept in capture history, if that's on); `discard` drops it
    /// from history too. Returns the history entry it was kept as, if any.
    @discardableResult
    func close(_ doc: CLIDocument, discard: Bool) -> String? {
        let historyID: String?
        if let e = doc.editor {
            historyID = coordinator?.cliOpenEditors.first { $0.editor === e }?.historyID
            if !e.scriptIsClosed { e.close() }
        } else {
            historyID = doc.pending?.historyID
        }
        docs.removeAll { $0 === doc }
        if lastID == doc.id { lastID = docs.max { $0.lastUsed < $1.lastUsed }?.id }
        if discard, let historyID { coordinator?.history?.remove(historyID) }
        scheduleIdleClose()
        return discard ? nil : historyID.flatMap { coordinator?.settings.keepCaptureHistory == true ? $0 : nil }
    }

    // MARK: Bookkeeping

    /// Drops documents whose editor closed (the human closed it, or Copy/Save closed it), and
    /// adopts editors the human opened.
    func sync() {
        docs.removeAll { $0.editor?.scriptIsClosed == true }
        if let lastID, !docs.contains(where: { $0.id == lastID }) { self.lastID = nil }
        guard let open = coordinator?.cliOpenEditors else { return }
        for (editor, _) in open where !editor.scriptIsClosed && !docs.contains(where: { $0.editor === editor }) {
            nextID += 1
            let doc = CLIDocument(id: "d\(nextID)", source: "editor")
            doc.editor = editor
            doc.shownOnce = true
            docs.append(doc)
        }
    }

    private func touch(_ doc: CLIDocument) {
        doc.lastUsed = .now
        lastID = doc.id
        scheduleIdleClose()
    }

    /// Agent documents that may be closed for idleness or the cap: hidden and not the human's.
    private var closable: [CLIDocument] { docs.filter { !$0.isHumans && !$0.isShown } }

    /// At most `maxHidden` hidden agent documents: the least recently used go first.
    private func enforceCap(keeping keep: CLIDocument) {
        var hidden = closable.sorted { $0.lastUsed < $1.lastUsed }
        while hidden.count > maxHidden, let oldest = hidden.first(where: { $0 !== keep }) {
            close(oldest, discard: false)
            hidden.removeAll { $0 === oldest }
        }
    }

    /// One wake-up, at the earliest idle deadline, only while there are hidden agent documents
    /// (no timer otherwise: idle CPU stays at 0).
    private func scheduleIdleClose() {
        idleTimer?.cancel()
        idleTimer = nil
        guard let oldest = closable.min(by: { $0.lastUsed < $1.lastUsed }) else { return }
        let due = oldest.lastUsed + idleLimit
        let wait = max(0, Double((due - .now).components.seconds) + Double((due - .now).components.attoseconds) / 1e18)
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.closeIdle() }
        }
        idleTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + wait + 0.05, execute: item)
    }

    private func closeIdle() {
        idleTimer = nil
        let now = ContinuousClock.now
        for doc in closable where now - doc.lastUsed >= idleLimit { close(doc, discard: false) }
        scheduleIdleClose()
    }
}
