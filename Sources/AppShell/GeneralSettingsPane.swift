import AppKit
import Editor
import Imaging
import SnaplineUI

/// Settings → General, grouped and labelled like Shottr's preferences. Built from kit
/// controls; every control writes straight to `Settings`.
@MainActor
final class GeneralSettingsPane: NSView {
    private let settings: Settings

    let showAfterCapture = SLCheckbox(title: "Show")
    let copyAfterCapture = SLCheckbox(title: "Copy")
    let saveAfterCapture = SLCheckbox(title: "Save")
    /// Shottr lists Thumbnail first.
    static let areaOrder: [AreaPresentation] = [.thumbnail, .editor]
    let areaPresentation = SLRadioGroup(options: ["Thumbnail", "Editor"])
    let thumbnailHide = SLDropdown(options: ["Automatically (click outside)", "Manually (close button)"])
    let windowBackground = SLTilePicker(tiles: [
        .init(title: "Transparent") { ctx, r in BackgroundTiles.transparent(ctx, r) },
        .init(title: "Trim shadow") { ctx, r in BackgroundTiles.trimShadow(ctx, r) },
    ])
    let captureCursor = SLDropdown(options: ["Auto (delayed only)", "Include", "Exclude"])
    let saveFormat = SLDropdown(options: ["Auto (PNG or HEIC)", "PNG", "JPEG", "HEIC"])
    let downscale = SLCheckbox(title: "Downscale to 1× when saving")
    let escCopies = SLCheckbox(title: "Copy the image before closing")
    let launchAtLogin = SLCheckbox(title: "Launch at startup")
    let hideMenuBarIcon = SLCheckbox(title: "Hide icon")
    let folderField = SLPathField()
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
        areaPresentation.select(Self.areaOrder.firstIndex(of: settings.areaPresentation) ?? 0, fromUser: false)
        thumbnailHide.select(ThumbnailHide.allCases.firstIndex(of: settings.thumbnailHide) ?? 0, fromUser: false)
        windowBackground.select(WindowBackground.allCases.firstIndex(of: settings.windowBackground) ?? 0, fromUser: false)
        captureCursor.select(CaptureCursor.allCases.firstIndex(of: settings.captureCursor) ?? 0, fromUser: false)
        saveFormat.select(SaveFormat.allCases.firstIndex(of: settings.saveFormat) ?? 0, fromUser: false)
        downscale.isOn = settings.downscaleRetina
        escCopies.isOn = settings.escCopies
        launchAtLogin.isOn = settings.launchAtLogin
        hideMenuBarIcon.isOn = settings.hideMenuBarIcon
        folderField.text = (settings.saveFolder.path as NSString).abbreviatingWithTildeInPath
        templateField.stringValue = settings.fileNameTemplate
        templatePreview.text = preview(settings.fileNameTemplate)
    }

    private func wire() {
        let s = settings
        showAfterCapture.onChange = { s.afterCaptureShow = $0 }
        copyAfterCapture.onChange = { s.afterCaptureCopy = $0 }
        saveAfterCapture.onChange = { s.afterCaptureSave = $0 }
        areaPresentation.onChange = { s.areaPresentation = Self.areaOrder[$0] }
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
        folderField.onPress = { [weak self] in self?.pickFolder() }
        folderField.toolTip = "Click to choose the screenshots folder"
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
        folderField.text = (url.path as NSString).abbreviatingWithTildeInPath
    }

    static let labelColumn: CGFloat = 196
    static let sideInset: CGFloat = 32

    private func layoutRows() {
        func label(_ t: String) -> SLLabel {
            let l = SLLabel(t)
            l.alignment = .right
            return l
        }
        func hstack(_ views: [NSView], spacing: CGFloat = 16) -> NSStackView {
            let s = NSStackView(views: views)
            s.spacing = spacing
            return s
        }
        func sep() -> [NSView] { [SLSeparator(), NSGridCell.emptyContentView] }
        folderField.widthAnchor.constraint(equalToConstant: 216).isActive = true
        templateField.widthAnchor.constraint(equalToConstant: 216).isActive = true
        let rows: [[NSView]] = [
            [label("Screenshots folder"), folderField],
            [label("Save format"), saveFormat],
            [label("File name"), templateField],
            [NSGridCell.emptyContentView, templatePreview],
            [label("Resize retina screenshots"), downscale],
            sep(),
            [label("Autostart"), launchAtLogin],
            [label("After screenshot"), hstack([showAfterCapture, copyAfterCapture, saveAfterCapture])],
            [label("After area capture, show"), areaPresentation],
            [label("Hide preview thumbnail"), thumbnailHide],
            sep(),
            [label("Capture cursor"), captureCursor],
            [label("Esc in the editor"), escCopies],
            [label("Menu bar"), hideMenuBarIcon],
        ]
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 12
        grid.columnSpacing = 16
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = Self.labelColumn
        for i in 0..<grid.numberOfRows {
            let row = grid.row(at: i)
            row.yPlacement = .center
            if let sepView = row.cell(at: 0).contentView as? SLSeparator {
                row.mergeCells(in: NSRange(location: 0, length: 2))
                row.topPadding = 6
                row.bottomPadding = 6
                sepView.widthAnchor.constraint(equalToConstant: 520 - Self.sideInset * 2).isActive = true
            }
        }
        templatePreview.setContentHuggingPriority(.defaultLow, for: .horizontal)
        grid.row(at: 3).topPadding = -6

        let bgTitle = SLLabel("Window screenshot background")
        let bgSection = NSStackView(views: [bgTitle, windowBackground])
        bgSection.orientation = .vertical
        bgSection.alignment = .leading
        bgSection.spacing = 12
        let topSep = SLSeparator()

        for v in [bgSection, topSep, grid] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 520),
            bgSection.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            bgSection.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 60),
            topSep.topAnchor.constraint(equalTo: bgSection.bottomAnchor, constant: 18),
            topSep.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.sideInset),
            topSep.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.sideInset),
            topSep.heightAnchor.constraint(equalToConstant: 1),
            grid.topAnchor.constraint(equalTo: topSep.bottomAnchor, constant: 18),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.sideInset),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -24),
        ])
    }
}

/// Pictures for the window-background tiles: a little dark window over the backdrop.
@MainActor
enum BackgroundTiles {
    static func transparent(_ ctx: CGContext, _ r: CGRect) {
        let cell: CGFloat = 6
        ctx.setFillColor(NSColor(white: 0.32, alpha: 1).cgColor)
        ctx.fill(r)
        ctx.setFillColor(NSColor(white: 0.26, alpha: 1).cgColor)
        var y = r.minY
        var row = 0
        while y < r.maxY {
            var x = r.minX + (row % 2 == 0 ? 0 : cell)
            while x < r.maxX { ctx.fill(CGRect(x: x, y: y, width: cell, height: cell)); x += cell * 2 }
            y += cell; row += 1
        }
        window(ctx, CGRect(x: r.minX + 18, y: r.minY - 6, width: r.width - 18, height: r.height - 12))
    }

    static func trimShadow(_ ctx: CGContext, _ r: CGRect) {
        window(ctx, r)
    }

    private static func window(_ ctx: CGContext, _ r: CGRect) {
        let body = CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil)
        ctx.addPath(body)
        ctx.setFillColor(NSColor(srgbRed: 0.24, green: 0.24, blue: 0.25, alpha: 1).cgColor)
        ctx.fillPath()
        ctx.addPath(body)
        ctx.setStrokeColor(NSColor(white: 1, alpha: 0.16).cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()
        let colors: [UInt32] = [0xFF5F57, 0xFEBC2E, 0x28C840]
        for (i, hex) in colors.enumerated() {
            ctx.setFillColor(NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                                     blue: CGFloat(hex & 0xFF) / 255, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: r.minX + 7 + CGFloat(i) * 8, y: r.maxY - 11, width: 5, height: 5))
        }
    }
}
