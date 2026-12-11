import AppKit
import Foundation
import Testing
@testable import AppShell

/// The `inlay` symlink installer (spec §6), on a temp folder: never the real ~/.local/bin.
private struct Sandbox {
    let root: URL
    let home: URL
    let bundle: URL
    let installer: CLIInstaller

    init(withHelper: Bool = true) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("cli-installer-\(UUID().uuidString)", isDirectory: true)
        home = root.appendingPathComponent("home", isDirectory: true)
        bundle = root.appendingPathComponent("Apps/Inlay.app", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        if withHelper { try Self.makeHelper(in: bundle) }
        installer = CLIInstaller(bundle: bundle, home: home)
    }

    static func makeHelper(in bundle: URL) throws {
        let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        let helper = helpers.appendingPathComponent("inlay")
        try Data("#!/bin/sh\n".utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
    }

    var link: URL { installer.defaultDirectory.appendingPathComponent("inlay") }
    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

@Test func installLinksIntoLocalBinCreatingTheFolder() throws {
    let s = try Sandbox()
    defer { s.cleanup() }
    #expect(s.installer.defaultDirectory.path == s.home.path + "/.local/bin")
    #expect(s.installer.state(in: s.installer.defaultDirectory) == .notInstalled)
    let link = try s.installer.install()
    #expect(link.path == s.link.path)
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == s.installer.helper.path)
    #expect(s.installer.state(in: s.installer.defaultDirectory) == .installed)
    // Again: nothing changes.
    #expect(try s.installer.install().path == link.path)
    #expect(s.installer.findInstalled()?.state == .installed)
}

@Test func installRepointsALinkToAnotherInlayButNeverReplacesOtherFiles() throws {
    let s = try Sandbox()
    defer { s.cleanup() }
    let dir = s.installer.defaultDirectory
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    // A link into an older (even deleted) bundle is Inlay's: reported, then re-pointed.
    let old = "/Applications/Old Inlay.app/Contents/Helpers/inlay"
    try FileManager.default.createSymbolicLink(atPath: s.link.path, withDestinationPath: old)
    #expect(s.installer.state(in: dir) == .otherCopy(target: old))
    try s.installer.install()
    #expect(s.installer.state(in: dir) == .installed)
    // Someone else's file or link stays, and install says why.
    try FileManager.default.removeItem(at: s.link)
    try FileManager.default.createSymbolicLink(atPath: s.link.path, withDestinationPath: "/opt/homebrew/bin/inlay")
    #expect(s.installer.state(in: dir) == .foreign)
    #expect(throws: CLIInstaller.Failure.self) { try s.installer.install() }
    #expect(try s.installer.uninstall() == false)
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: s.link.path) == "/opt/homebrew/bin/inlay")
    try FileManager.default.removeItem(at: s.link)
    try Data("mine".utf8).write(to: s.link)
    #expect(s.installer.state(in: dir) == .foreign)
    #expect(throws: CLIInstaller.Failure.self) { try s.installer.install() }
    #expect(try s.installer.uninstall() == false)
    #expect(FileManager.default.fileExists(atPath: s.link.path))
}

@Test func uninstallRemovesOnlyInlaysLink() throws {
    let s = try Sandbox()
    defer { s.cleanup() }
    #expect(try s.installer.uninstall() == false)
    try s.installer.install()
    #expect(try s.installer.uninstall() == true)
    #expect(s.installer.state(in: s.installer.defaultDirectory) == .notInstalled)
    // A custom folder, found through PATH.
    let custom = s.home.appendingPathComponent("bin", isDirectory: true)
    try s.installer.install(into: custom)
    #expect(s.installer.findInstalled() == nil)
    #expect(s.installer.findInstalled(searchPath: [URL(fileURLWithPath: "/usr/bin"), custom])?.directory == custom)
    #expect(try s.installer.uninstall(from: custom) == true)
}

@Test func installWithoutAHelperFails() throws {
    let s = try Sandbox(withHelper: false)
    defer { s.cleanup() }
    #expect(!s.installer.helperExists)
    #expect(throws: CLIInstaller.Failure.helperMissing(s.installer.helper.path)) { try s.installer.install() }
    #expect(!FileManager.default.fileExists(atPath: s.installer.defaultDirectory.path))
}

@Test func pathChecksAndTheZprofileLine() {
    let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
    let local = home.appendingPathComponent(".local/bin", isDirectory: true)
    #expect(CLIInstaller.isOnPath(local, pathValue: "/usr/bin:/Users/someone/.local/bin:/bin", home: home))
    #expect(CLIInstaller.isOnPath(local, pathValue: "/usr/bin:/Users/someone/.local/bin/", home: home))
    #expect(CLIInstaller.isOnPath(local, pathValue: "~/.local/bin:/usr/bin", home: home))
    #expect(CLIInstaller.isOnPath(local, pathValue: "$HOME/.local/bin", home: home))
    #expect(!CLIInstaller.isOnPath(local, pathValue: "/usr/bin:/bin:/usr/local/bin", home: home))
    #expect(!CLIInstaller.isOnPath(local, pathValue: "", home: home))
    #expect(CLIInstaller.pathLine(for: local, home: home) == "export PATH=\"$HOME/.local/bin:$PATH\"")
    #expect(CLIInstaller.pathLine(for: URL(fileURLWithPath: "/opt/tools"), home: home) == "export PATH=\"/opt/tools:$PATH\"")
    #expect(CLIInstaller.abbreviate("/Users/someone/.local/bin/inlay", home: home) == "~/.local/bin/inlay")
    #expect(CLIInstaller.abbreviate("/usr/local/bin/inlay", home: home) == "/usr/local/bin/inlay")
}

@Test func inlayBundlePaths() {
    #expect(CLIInstaller.pointsIntoInlayBundle("/Applications/Inlay.app/Contents/Helpers/inlay"))
    #expect(CLIInstaller.pointsIntoInlayBundle("/Users/x/Library/Caches/Inlay-build/Inlay-selftest.app/Contents/Helpers/inlay"))
    #expect(!CLIInstaller.pointsIntoInlayBundle("/Applications/Inlay.app/Contents/MacOS/Inlay"))
    #expect(!CLIInstaller.pointsIntoInlayBundle("/usr/local/bin/inlay"))
    #expect(!CLIInstaller.pointsIntoInlayBundle("inlay"))
}

// MARK: - Settings ▸ Advanced ▸ Command line

@MainActor private func freshSettings() -> Settings { Settings(defaults: UserDefaults(suiteName: "t-\(UUID())")!) }

@Test @MainActor func advancedPaneInstallsTurnsOnAndUninstalls() throws {
    let s = try Sandbox()
    defer { s.cleanup() }
    let settings = freshSettings()
    #expect(!settings.allowCommandLine)
    let pane = AdvancedSettingsPane(settings: settings, cliInstaller: s.installer, readLoginPath: nil)
    #expect(!pane.allowCommandLine.isOn && pane.installCLI.isEnabled && !pane.installCLI.isHidden && pane.uninstallCLI.isHidden)
    #expect(pane.pathLine.isHidden)
    // The toggle alone.
    pane.allowCommandLine.performPress()
    #expect(settings.allowCommandLine)
    pane.allowCommandLine.performPress()
    #expect(!settings.allowCommandLine)
    // Command-line captures are quiet unless asked.
    #expect(!settings.notifyOnCommandLineCapture && !pane.notifyOnCommandLineCapture.isOn)
    pane.notifyOnCommandLineCapture.performPress()
    #expect(settings.notifyOnCommandLineCapture)
    // Install links the tool and turns the gate on.
    pane.installCLI.performPress()
    #expect(settings.allowCommandLine && pane.allowCommandLine.isOn)
    #expect(s.installer.state(in: s.installer.defaultDirectory) == .installed)
    #expect(pane.cliStatus.text == "Installed at ~/.local/bin/inlay")
    #expect(pane.installCLI.isHidden && !pane.uninstallCLI.isHidden)
    // The login shell's PATH lacks ~/.local/bin: the line to add, and Copy.
    pane.applyLoginPath("/usr/bin:/bin")
    #expect(!pane.pathLine.isHidden && !pane.copyPathLine.isHidden)
    #expect(pane.pathLine.text == "export PATH=\"$HOME/.local/bin:$PATH\"")
    #expect(pane.cliStatus.text.contains("isn't on your PATH"))
    pane.applyLoginPath("/usr/bin:\(s.home.path)/.local/bin")
    #expect(pane.pathLine.isHidden && pane.cliStatus.text == "Installed at ~/.local/bin/inlay")
    // Uninstall removes the link; the gate stays as it is.
    pane.uninstallCLI.performPress()
    #expect(s.installer.state(in: s.installer.defaultDirectory) == .notInstalled)
    #expect(settings.allowCommandLine && !pane.installCLI.isHidden && pane.uninstallCLI.isHidden)
}

@Test @MainActor func advancedPaneExplainsWhenItCantInstall() throws {
    let bare = try Sandbox(withHelper: false)
    defer { bare.cleanup() }
    let pane = AdvancedSettingsPane(settings: freshSettings(), cliInstaller: bare.installer, readLoginPath: nil)
    #expect(!pane.installCLI.isEnabled && pane.cliStatus.text == "This copy of Inlay has no command-line tool.")

    let s = try Sandbox()
    defer { s.cleanup() }
    try FileManager.default.createDirectory(at: s.installer.defaultDirectory, withIntermediateDirectories: true)
    try Data("mine".utf8).write(to: s.link)
    let settings = freshSettings()
    let blocked = AdvancedSettingsPane(settings: settings, cliInstaller: s.installer, readLoginPath: nil)
    #expect(!blocked.installCLI.isEnabled && blocked.cliStatus.text == "~/.local/bin/inlay exists and isn't Inlay's.")
    #expect(!settings.allowCommandLine)
}

@Test @MainActor func advancedPaneCopiesAnMCPConfigForTheBundledCLI() throws {
    let s = try Sandbox()
    defer { s.cleanup() }
    let pane = AdvancedSettingsPane(settings: freshSettings(), cliInstaller: s.installer, readLoginPath: nil)
    #expect(pane.copyMCPConfig.isEnabled)
    // A path with a space and a quote still makes valid JSON.
    let text = AdvancedSettingsPane.mcpConfig(command: "/Apps/My \"Inlay\".app/Contents/Helpers/inlay")
    let config = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    let inlay = (config["mcpServers"] as? [String: Any])?["inlay"] as? [String: Any]
    #expect(inlay?["command"] as? String == "/Apps/My \"Inlay\".app/Contents/Helpers/inlay")
    #expect(inlay?["args"] as? [String] == ["mcp"])

    let bare = try Sandbox(withHelper: false)
    defer { bare.cleanup() }
    #expect(!AdvancedSettingsPane(settings: freshSettings(), cliInstaller: bare.installer, readLoginPath: nil).copyMCPConfig.isEnabled)
}

@Test @MainActor func advancedPaneFitsItsWidthWithBothCommandLineButtons() throws {
    let s = try Sandbox()
    defer { s.cleanup() }
    let pane = AdvancedSettingsPane(settings: freshSettings(), cliInstaller: s.installer, readLoginPath: nil)
    // Both buttons, as when the link points at another copy of Inlay.
    pane.installCLI.isHidden = false
    pane.uninstallCLI.isHidden = false
    // In a window, as Settings shows it, so the grid lays out at the pane's own width.
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 900), styleMask: [.titled], backing: .buffered, defer: true)
    window.contentView = pane
    pane.layoutSubtreeIfNeeded()
    #expect((pane.installCLI.superview as? NSStackView)?.orientation == .vertical)
    let limit = pane.bounds.maxX - GeneralSettingsPane.sideInset + 1
    func check(_ v: NSView) {
        if v is NSControl, !v.isHiddenOrHasHiddenAncestor {
            let f = v.convert(v.bounds, to: pane)
            #expect(f.maxX <= limit, "\(type(of: v)) \((v as? NSButton)?.title ?? "") ends at \(f.maxX), past \(limit)")
        }
        v.subviews.forEach(check)
    }
    check(pane)
    let install = pane.installCLI.convert(pane.installCLI.bounds, to: pane), uninstall = pane.uninstallCLI.convert(pane.uninstallCLI.bounds, to: pane)
    #expect(install.width > 0 && uninstall.width > 0 && !install.intersects(uninstall))
}
