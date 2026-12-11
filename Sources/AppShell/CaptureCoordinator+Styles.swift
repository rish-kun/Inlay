import AppKit
import Annotations
import Editor
import Overlay

// Per-app styles in the capture flow (AppStyles.swift): which app a capture came from, the style
// a new capture from it starts in, and learning from the documents the user finishes.

extension CaptureCoordinator {
    // MARK: - Where a capture came from

    /// The app that owns process `pid`, as Finder names it. Nil for Inlay itself.
    static func sourceApp(pid: pid_t) -> SourceApp? {
        guard pid != ProcessInfo.processInfo.processIdentifier, let app = NSRunningApplication(processIdentifier: pid) else { return nil }
        let name = app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent
        return name.map { SourceApp(bundleID: app.bundleIdentifier, name: $0) }
    }

    /// The app of the frontmost normal window under `point` (global CG points) in `windows`
    /// (front to back), Inlay's own windows aside: what an area, fullscreen or scrolling capture
    /// shows the most of, near enough. Pure apart from `app`, for tests.
    static func sourceApp(under point: CGPoint, in windows: [WindowCandidate], ownPID: pid_t,
                          app: (pid_t) -> SourceApp?) -> SourceApp? {
        WindowHitTester.window(at: point, in: windows, excludingPID: ownPID).flatMap { app($0.ownerPID) }
    }

    /// The app under the middle of `rect` (global CG points), from the windows on screen now.
    static func sourceApp(centredIn rect: CGRect) -> SourceApp? {
        sourceApp(under: CGPoint(x: rect.midX, y: rect.midY), in: WindowHitTester.candidates(),
                  ownPID: ProcessInfo.processInfo.processIdentifier, app: { sourceApp(pid: $0) })
    }

    /// The app owning window `id` in `windows`: a window capture's app is the window's own,
    /// whatever lies under it. Pure apart from `app`, for tests.
    static func sourceApp(ofWindow id: CGWindowID, in windows: [WindowCandidate], app: (pid_t) -> SourceApp?) -> SourceApp? {
        windows.first { $0.id == id }.flatMap { app($0.ownerPID) }
    }

    /// The app owning window `id`, on screen or not.
    static func sourceApp(ofWindow id: CGWindowID) -> SourceApp? {
        guard let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]],
              let pid = info.first?[kCGWindowOwnerPID as String] as? pid_t else { return nil }
        let window = WindowCandidate(id: id, cgFrame: .zero, layer: 0, ownerPID: pid, alpha: 1)
        return sourceApp(ofWindow: id, in: [window], app: { sourceApp(pid: $0) })
    }

    // MARK: - Editors

    /// Follows `editor` for per-app styles: what it was captured from, and its finishes.
    func trackStyles(_ editor: EditorWindowController, source: SourceApp?) {
        editor.sourceApp = source
        guard let styles else { return }
        styles.editors[ObjectIdentifier(editor)] = AppStyles.EditorState()
        editor.onFinish = { [weak self, weak editor] in
            guard let self, let editor else { return }
            learnStyle(from: editor)
        }
    }

    /// The editor is closing: a document closed with edits of the user's counts as finished (one
    /// that was only given its app's style, and closed, doesn't: that taught nothing).
    func untrackStyles(_ editor: EditorWindowController) {
        let key = ObjectIdentifier(editor)
        guard let state = styles?.editors[key] else { return }
        let doc = editor.editorDocument
        let style = editor.appStyle
        if doc.canUndo, state.applied.map({ !style.sameLook(as: $0) || !doc.annotations.isEmpty }) ?? true {
            learnStyle(from: editor)
        }
        styles?.editors[key] = nil
    }

    /// Records how `editor`'s document looks as its app's latest finish (the setting and the app allowing).
    func learnStyle(from editor: EditorWindowController) {
        guard settings.learnAppStyles, let styles, let app = editor.sourceApp,
              let token = styles.editors[ObjectIdentifier(editor)]?.token else { return }
        styles.recordFinish(editor.appStyle, for: app, doc: token)
    }

    /// Gives a new capture its app's style, if there's a confident one (a pinned rule, or the same
    /// look for the app's last finishes), as one undoable step. Never over a backdrop or effects
    /// the document already has: the user's choice for this capture wins. `announce`: the toast
    /// says so, with Undo (the command line reports it instead).
    @discardableResult
    func autoApplyStyle(to editor: EditorWindowController, announce: Bool) -> (app: SourceApp, source: StyleSource)? {
        guard let styles, let app = editor.sourceApp, editor.appStyle.isPlain,
              let (style, source) = styles.style(for: app, learning: settings.learnAppStyles), !style.isPlain,
              editor.applyAppStyle(style) else { return nil }
        styles.editors[ObjectIdentifier(editor), default: AppStyles.EditorState()].applied = editor.appStyle
        if announce {
            Toast.show("Using your \(app.name) style", kind: .info,
                       action: Toast.Action("Undo") { [weak editor] in _ = editor?.undoAppStyle(style) })
        }
        return (app, source)
    }
}
