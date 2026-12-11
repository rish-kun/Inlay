import AppKit
import Annotations
import Imaging
import SnaplineUI

/// The Devices mode's options, in the layout sidebar where the tile options sit in the other
/// modes: the scene (small drawings of each arrangement), one perspective for every device and the
/// shadow, then the device of the image selected in the tray, with its finish and tilt. The same
/// labels, rows and controls as the sidebar's, so switching modes changes what's offered, not how
/// it looks.
@MainActor
final class LayoutDevicesPanel: NSView {
    var onDevices: ((LayoutDeviceOptions, _ final: Bool) -> Void)?
    var onShadow: ((Double, _ final: Bool) -> Void)?
    var onChoice: ((LayoutDeviceChoice, _ final: Bool) -> Void)?

    /// The device menu: Auto then each kind, light then dark, as the editor's Device menu lists them.
    static let menu: [(kind: DeviceFrame.Kind?, finish: DeviceFrame.Finish)] =
        ([nil] + DeviceFrame.Kind.allCases.map { Optional($0) }).flatMap { [($0, .silver), ($0, .black)] }
    static let perspectives: [DeviceScene.Perspective] = [.none, .left, .right, .back]

    private(set) var devices = LayoutDeviceOptions()
    private(set) var choice = LayoutDeviceChoice()
    let scenes: LayoutKindPicker
    let perspective = SLDropdown(options: ["Flat", "Left side away", "Right side away", "Top away"])
    let shadowSlider = SLSlider(range: 0...1)
    let device = SLDropdown(options: LayoutDevicesPanel.menu.map { m in
        let name = m.kind?.title ?? "Auto"
        return m.finish == .black ? "\(name) · Dark" : name
    })
    let tilt = SLSlider(range: -20...20)

    private let sceneLabel = SLLabel("Scene", style: .small)
    let sceneValue = SLLabel("", style: .info)
    private let imageLabel = SLLabel("", style: .small)
    let imageValue = SLLabel("", style: .info)
    private lazy var rows: [(label: SLLabel, control: NSView, value: SLLabel?)] = [
        (SLLabel("Angle", style: .small), perspective, nil),
        (SLLabel("Shadow", style: .small), shadowSlider, SLLabel("", style: .info)),
        (SLLabel("Device", style: .small), device, nil),
        (SLLabel("Tilt", style: .small), tilt, SLLabel("", style: .info)),
    ]

    override init(frame: NSRect) {
        scenes = LayoutKindPicker(choices: LayoutDevices.presets.map { .init(title: LayoutDevices.title($0), glyph: LayoutKindPicker.sceneGlyph($0)) },
                                  name: "Scene", perRow: 4, tileHeight: 38, captionHeight: 0, spacing: 6, glyphSize: CGSize(width: 40, height: 24))
        super.init(frame: frame)
        for v in [sceneLabel, imageLabel, sceneValue, imageValue] { v.color = SLTheme.info }
        for v in [sceneValue, imageValue] { v.alignment = .right }
        scenes.onChange = { [weak self] i in self?.changeDevices { $0.preset = LayoutDevices.presets[i] } }
        perspective.onChange = { [weak self] i in self?.changeDevices { $0.perspective = Self.perspectives[i] } }
        perspective.toolTip = "Perspective: turn every device a little, the named side further away"
        shadowSlider.onChange = { [weak self] v, final in
            self?.rows[1].value?.text = "\(Int((v * 100).rounded()))%"
            self?.onShadow?(v, final)
        }
        device.onChange = { [weak self] i in
            self?.changeChoice {
                $0.kind = Self.menu[i].kind
                $0.finish = Self.menu[i].finish
            }
        }
        device.toolTip = "The device this image is shown on"
        tilt.onChange = { [weak self] v, final in self?.changeChoice(final: final) { $0.tilt = CGFloat(v.rounded()) } }
        let views: [NSView] = [sceneLabel, sceneValue, scenes, imageLabel, imageValue] + rows.flatMap { [$0.label, $0.control] + ($0.value.map { [$0] } ?? []) }
        views.forEach(addSubview)
        for r in rows { r.value?.color = SLTheme.label }
        configure(devices: devices, shadow: 0.6)
        showImage(index: nil, count: 0, choice: choice, auto: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    private func changeDevices(_ edit: (inout LayoutDeviceOptions) -> Void) {
        edit(&devices)
        onDevices?(devices, true)
    }

    private func changeChoice(final: Bool = true, _ edit: (inout LayoutDeviceChoice) -> Void) {
        edit(&choice)
        showChoice()
        onChoice?(choice, final)
    }

    func configure(devices d: LayoutDeviceOptions, shadow: Double) {
        devices = d
        scenes.select(LayoutDevices.presets.firstIndex(of: d.preset) ?? 0, fromUser: false)
        perspective.select(Self.perspectives.firstIndex(of: d.perspective) ?? 0, fromUser: false)
        shadowSlider.value = shadow
        rows[1].value?.text = "\(Int((shadow * 100).rounded()))%"
    }

    /// The scene's name beside its heading; for Auto, the one it picked ("Auto · Laptop and phone").
    func setScene(resolved: DeviceScene.Preset?) {
        let name = LayoutDevices.title(devices.preset)
        sceneValue.text = if devices.preset == .auto, let resolved, resolved != .auto { "Auto · \(LayoutDevices.title(resolved))" } else { name }
    }

    /// The image selected in the tray (`index` of `count`, nil for none) and its device; `auto` is
    /// the kind Auto picked for it.
    func showImage(index: Int?, count: Int, choice c: LayoutDeviceChoice, auto: DeviceFrame.Kind?) {
        choice = c
        let on = index != nil
        if let index {
            imageLabel.text = count > 1 ? "Image \(index + 1) of \(count)" : "Image"
            // Past the scene's limit an image stays in the tray but isn't drawn; say so where it's chosen.
            imageValue.text = index >= LayoutDevices.maxImages ? "Not shown" : c.kind == nil ? auto.map { "Auto · \($0.title)" } ?? "" : ""
        } else {
            imageLabel.text = "Image"
            imageValue.text = count == 0 ? "Add images to choose devices" : "Select an image below"
        }
        for r in rows[2...] {
            (r.control as? SLControl)?.isEnabled = on
            r.label.color = on ? nil : SLTheme.info.withAlphaComponent(0.5)
            r.value?.color = on ? SLTheme.label : SLTheme.info.withAlphaComponent(0.5)
        }
        showChoice()
    }

    private func showChoice() {
        device.select(Self.menu.firstIndex { $0.kind == choice.kind && $0.finish == choice.finish } ?? 0, fromUser: false)
        tilt.value = Double(choice.tilt)
        rows[3].value?.text = "\(Int(choice.tilt))°"
    }

    /// The height every option takes, from the top.
    static var height: CGFloat { 22 + 2 * 38 + 6 + 14 + 2 * 30 + 12 + 22 + 2 * 30 }

    override func layout() {
        super.layout()
        let w = bounds.width, labelW: CGFloat = 62, valueW: CGFloat = 36
        var y: CGFloat = 0
        func header(_ label: SLLabel, _ value: SLLabel) {
            let lw = label.intrinsicContentSize.width
            label.frame = CGRect(x: 0, y: y, width: lw, height: 16)
            value.frame = CGRect(x: lw + 8, y: y, width: w - lw - 8, height: 16)
            y += 22
        }
        func row(_ r: (label: SLLabel, control: NSView, value: SLLabel?), controlWidth: CGFloat) {
            r.label.frame = CGRect(x: 0, y: y + 6, width: labelW, height: 16)
            if let value = r.value {
                r.control.frame = CGRect(x: labelW, y: y, width: w - labelW - valueW, height: 28)
                value.frame = CGRect(x: w - valueW + 4, y: y + 6, width: valueW - 4, height: 16)
            } else {
                r.control.frame = CGRect(x: labelW, y: y + 1, width: min(controlWidth, w - labelW), height: 26)
            }
            y += 30
        }
        header(sceneLabel, sceneValue)
        scenes.frame = CGRect(x: 0, y: y, width: w, height: scenes.fittingHeight)
        y += scenes.fittingHeight + 14
        row(rows[0], controlWidth: 150)
        row(rows[1], controlWidth: 0)
        y += 12
        header(imageLabel, imageValue)
        row(rows[2], controlWidth: 150)
        row(rows[3], controlWidth: 0)
    }
}
