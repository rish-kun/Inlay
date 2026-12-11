import AppKit

// File ▸ Compare With Previous Window: the front editor against the one behind it (the menu's
// action reaches the app delegate at the end of the responder chain, as Open File… does).
extension AppDelegate {
    @objc func compareOpenDocuments(_ sender: Any?) { coordinator?.compareOpenDocuments() }
}
