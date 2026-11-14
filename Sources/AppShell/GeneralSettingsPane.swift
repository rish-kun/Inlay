import AppKit
import Editor
import Imaging
import SnaplineUI

/// Settings → General, built from kit controls. Every control writes straight to `Settings`.
@MainActor
final class GeneralSettingsPane: NSView {
    private let settings: Settings

    let showAfterCapture = SLCheckbox(title: "Show")
    let copyAfterCapture = SLCheckbox(title: "Copy")
    let saveAfterCapture = SLCheckbox(title: "Save")
    let areaPresentation = SLDropdown(options: ["Editor", "Thumbnail"])
    let thumbnailHide = SLDropdown(options: ["Automatically (click outside)", "Manually (close button)"])
    let windowBackground = SLDropdown(options: ["Transparent", "Trim shadow"])
    let captureCursor = SLDropdown(options: ["Auto (delayed only)", "Include", "Exclude"])
    let saveFormat = SLDropdown(options: ["Auto (PNG or HEIC)", "PNG", "JPEG", "HEIC"])
    let downscale = SLCheckbox(title: "Downscale Retina screenshots to 1×")
    let escCopies = SLCheckbox(title: "Esc copies the image before closing")
    let launchAtLogin = SLCheckbox(title: "Launch at login")
    let hideMenuBarIcon = SLCheckbox(title: "Hide menu bar icon")
    let folderLabel = SLLabel("", style: .body)
    let chooseFolder = SLButton(title: "Choose…")
    let templateField = SLTextField()
    let templatePreview = SLLabel("", style: .small)

    init(settings: Settings) {
        self.settings = settings
        super.init(frame: .zero)
        load()
        wire()
        layoutRows()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func load() {
        showAfterCapture.isOn = settings.afterCaptureShow
        copyAfterCapture.isOn = settings.afterCaptureCopy
        saveAfterCapture.isOn = settings.afterCaptureSave
        areaPresentation.select(AreaPresentation.allCases.firstIndex(of: settings.areaPresentation) ?? 0, fromUser: false)
        thumbnailHide.select(ThumbnailHide.allCases.firstIndex(of: settings.thumbnailHide) ?? 0, fromUser: false)
        windowBackground.select(WindowBackground.allCases.firstIndex(of: settings.windowBackground) ?? 0, fromUser: false)
        captureCursor.select(CaptureCursor.allCases.firstIndex(of: settings.captureCursor) ?? 0, fromUser: false)
        saveFormat.select(SaveFormat.allCases.firstIndex(of: settings.saveFormat) ?? 0, fromUser: false)
        downscale.isOn = settings.downscaleRetina
        escCopies.isOn = settings.escCopies
        launchAtLogin.isOn = settings.launchAtLogin
        hideMenuBarIcon.isOn = settings.hideMenuBarIcon
        folderLabel.text = (settings.saveFolder.path as NSString).abbreviatingWithTildeInPath
        templateField.stringValue = settings.fileNameTemplate
        templatePreview.text = preview(settings.fileNameTemplate)
    }

    private func wire() {
        let s = settings
        showAfterCapture.onChange = { s.afterCaptureShow = $0 }
        copyAfterCapture.onChange = { s.afterCaptureCopy = $0 }
        saveAfterCapture.onChange = { s.afterCaptureSave = $0 }
        areaPresentation.onChange = { s.areaPresentation = AreaPresentation.allCases[$0] }
        thumbnailHide.onChange = { s.thumbnailHide = ThumbnailHide.allCases[$0] }
        windowBackground.onChange = { s.windowBackground = WindowBackground.allCases[$0] }
        captureCursor.onChange = { s.captureCursor = CaptureCursor.allCases[$0] }
        saveFormat.onChange = { s.saveFormat = SaveFormat.allCases[$0] }
        downscale.onChange = { s.downscaleRetina = $0 }
        escCopies.onChange = { s.escCopies = $0 }
        hideMenuBarIcon.onChange = { s.hideMenuBarIcon = $0 }
        launchAtLogin.onChange = { [weak self] on in
            if LoginItem.set(on) {
                s.launchAtLogin = on
            } else {
                self?.launchAtLogin.isOn = !on
                Toast.show("Couldn't change the login item")
            }
        }
        chooseFolder.onPress = { [weak self] in self?.pickFolder() }
        templateField.onChange = { [weak self] in self?.templateChanged($0) }
    }

    func templateChanged(_ template: String) {
        settings.fileNameTemplate = template
        templatePreview.text = preview(template)
    }

    private func preview(_ template: String) -> String {
        FileNameTemplate.render(template, date: .now, timeZone: .current) + ".png"
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = settings.saveFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.saveFolder = url
        folderLabel.text = (url.path as NSString).abbreviatingWithTildeInPath
    }

    private func layoutRows() {
        func label(_ t: String) -> SLLabel {
            let l = SLLabel(t)
            l.alignment = .right
            return l
        }
        func hstack(_ views: [NSView]) -> NSStackView {
            let s = NSStackView(views: views)
            s.spacing = 14
            return s
        }
        let folderRow = hstack([folderLabel, chooseFolder])
        templateField.widthAnchor.constraint(equalToConstant: 220).isActive = true
        let grid = NSGridView(views: [
            [label("After screenshot:"), hstack([showAfterCapture, copyAfterCapture, saveAfterCapture])],
            [label("After area capture, show:"), areaPresentation],
            [label("Hide thumbnail:"), thumbnailHide],
            [label("Window background:"), windowBackground],
            [label("Capture cursor:"), captureCursor],
            [label("Screenshots folder:"), folderRow],
            [label("Save format:"), saveFormat],
            [NSGridCell.emptyContentView, downscale],
            [label("File name:"), templateField],
            [NSGridCell.emptyContentView, templatePreview],
            [NSGridCell.emptyContentView, escCopies],
            [NSGridCell.emptyContentView, launchAtLogin],
            [NSGridCell.emptyContentView, hideMenuBarIcon],
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        for i in 0..<grid.numberOfRows { grid.row(at: i).yPlacement = .center }
        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -22),
            grid.centerXAnchor.constraint(equalTo: centerXAnchor),
            widthAnchor.constraint(equalToConstant: 520),
        ])
    }
}
