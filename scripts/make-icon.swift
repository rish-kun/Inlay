// Draws Snapline's app icon: `swift scripts/make-icon.swift` from the repo root.
// Writes the Icon Composer document Support/AppIcon.icon (icon.json plus a light and a dark
// SVG per layer in Assets/) and renders the light icon to docs/icon.png with Xcode's ictool.
// build-app.sh compiles the .icon with actool (Liquid Glass on macOS 26, plus an .icns).
//
// Design: a cream face (charcoal in dark mode) with four rounded crop-corner brackets, a
// large "L" block (a rounded square with its bottom-right quadrant cut out) and a small green
// square sitting in the L's notch. The parts are stacked like pieces of matte clay: each is its
// own Icon Composer group, so macOS draws it at its own depth with its own soft shadow (face at
// the back, then the brackets, the L, and the green square on top). Specular and translucency
// are off so the parts stay matte; each SVG bakes a soft bevel instead (a lit top edge and a
// shaded bottom edge). Dark mode swaps the face and part colours through `*-specializations`,
// and tinted/clear icons start from the dark art.
//
// The art lives on a 1024 canvas, y down, where the whole canvas is the icon face (macOS adds
// the squircle mask and margins).
import Foundation

let root = URL(fileURLWithPath: "Support/AppIcon.icon")
let assets = root.appendingPathComponent("Assets")

// MARK: Colours (sRGB hex)

let face = (light: 0xF4EEE3 as UInt32, dark: 0x232324 as UInt32)
let ink = (light: 0x272727 as UInt32, dark: 0xF1EBDF as UInt32)
let green = (light: 0x32623A as UInt32, dark: 0x3C7244 as UInt32)

func hex(_ c: UInt32) -> String { String(format: "#%06X", c) }
func srgb(_ c: UInt32) -> String {
    let v = [c >> 16 & 0xFF, c >> 8 & 0xFF, c & 0xFF].map { String(format: "%.5f", Double($0) / 255) }
    return "srgb:\(v.joined(separator: ",")),1.00000"
}

// MARK: Geometry

/// A path built in a local frame mirrored by (sx, sy) about (ox, oy); arcs flip their sweep
/// when the frame is mirrored on one axis only.
struct Path {
    var d = ""
    var ox = 0.0, oy = 0.0, sx = 1.0, sy = 1.0
    func p(_ x: Double, _ y: Double) -> String { "\(ox + sx * x) \(oy + sy * y)" }
    mutating func move(_ x: Double, _ y: Double) { d += "M\(p(x, y)) " }
    mutating func line(_ x: Double, _ y: Double) { d += "L\(p(x, y)) " }
    mutating func arc(_ r: Double, _ x: Double, _ y: Double, clockwise: Bool = true) {
        d += "A\(r) \(r) 0 0 \((clockwise == (sx * sy > 0)) ? 1 : 0) \(p(x, y)) "
    }
    mutating func close() { d += "Z " }
}

/// Four crop corners as filled outlines: frame 150…874, 40 wide, arms reaching 168 from the
/// frame edge, round ends. Drawn for the top-left corner and mirrored into the other three.
func brackets() -> String {
    let w = 40.0, h = w / 2, c = 150 + h, arm = 168 - w, r = 34.0
    var path = Path()
    for (sx, sy) in [(1.0, 1.0), (-1, 1), (1, -1), (-1, -1)] {
        path.ox = sx > 0 ? 0 : 1024; path.oy = sy > 0 ? 0 : 1024; path.sx = sx; path.sy = sy
        path.move(c - h, c + arm)
        path.line(c - h, c + r)
        path.arc(r + h, c + r, c - h)
        path.line(c + arm, c - h)
        path.arc(h, c + arm, c + h)
        path.line(c + r, c + h)
        path.arc(r - h, c + h, c + r, clockwise: false)
        path.line(c + h, c + arm)
        path.arc(h, c - h, c + arm)
        path.close()
    }
    return path.d
}

/// The L: 250…730 × 240…692 with the quadrant right of x 486 and below y 452 cut away.
func block() -> String {
    let (x0, x1, xi, y0, y1, yi) = (250.0, 730.0, 486.0, 240.0, 692.0, 452.0), r = 54.0, ri = 38.0
    var p = Path()
    p.move(x0 + r, y0); p.line(x1 - r, y0); p.arc(r, x1, y0 + r)
    p.line(x1, yi - r); p.arc(r, x1 - r, yi)
    p.line(xi + ri, yi); p.arc(ri, xi, yi + ri, clockwise: false)
    p.line(xi, y1 - r); p.arc(r, xi - r, y1)
    p.line(x0 + r, y1); p.arc(r, x0, y1 - r)
    p.line(x0, y0 + r); p.arc(r, x0 + r, y0)
    p.close()
    return p.d
}

/// The green square, 280 wide, in the L's notch and reaching past the L's bounds.
func square() -> String {
    let (x0, y0, s, r) = (532.0, 508.0, 280.0, 54.0)
    var p = Path()
    p.move(x0 + r, y0); p.line(x0 + s - r, y0); p.arc(r, x0 + s, y0 + r)
    p.line(x0 + s, y0 + s - r); p.arc(r, x0 + s - r, y0 + s)
    p.line(x0 + r, y0 + s); p.arc(r, x0, y0 + s - r)
    p.line(x0, y0 + r); p.arc(r, x0 + r, y0)
    p.close()
    return p.d
}

// MARK: Layer art

/// How strongly a part's top edge is lit and its bottom edge shaded.
struct Bevel { var light: Double, shade: Double }

/// A part in one colour with a soft bevel: the area outside the shape, nudged down (white) or
/// up (black), blurred and clipped to the shape, so its edges round off like soft clay.
func art(_ d: String, _ colour: UInt32, _ b: Bevel) -> String {
    let outside = "M-64 -64H1088V1088H-64Z \(d)"
    return """
    <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
    <defs><clipPath id="c"><path d="\(d)"/></clipPath>\
    <filter id="s" x="-10%" y="-10%" width="120%" height="120%"><feGaussianBlur stdDeviation="5"/></filter></defs>
    <path d="\(d)" fill="\(hex(colour))"/>
    <g clip-path="url(#c)">\
    <path d="\(outside)" fill-rule="evenodd" fill="#FFF" fill-opacity="\(b.light)" transform="translate(2 7)" filter="url(#s)"/>\
    <path d="\(outside)" fill-rule="evenodd" fill="#000" fill-opacity="\(b.shade)" transform="translate(-3 -8)" filter="url(#s)"/>\
    </g>
    </svg>

    """
}

struct Part {
    let name, d: String
    let colour: (light: UInt32, dark: UInt32)
    let bevel: (light: Bevel, dark: Bevel)
    let shadow: (light: Double, dark: Double)
}

/// Topmost first (Icon Composer's order).
let parts = [
    Part(name: "square", d: square(), colour: green,
         bevel: (Bevel(light: 0.16, shade: 0.30), Bevel(light: 0.16, shade: 0.30)), shadow: (0.55, 0.9)),
    Part(name: "block", d: block(), colour: ink,
         bevel: (Bevel(light: 0.2, shade: 0.45), Bevel(light: 0.5, shade: 0.16)), shadow: (0.5, 0.9)),
    Part(name: "brackets", d: brackets(), colour: ink,
         bevel: (Bevel(light: 0.2, shade: 0.4), Bevel(light: 0.5, shade: 0.16)), shadow: (0.35, 0.8)),
]

// MARK: icon.json

/// Tinted and clear icons reuse the dark art: macOS derives them from luminance, and light
/// parts on a dark face keep the design readable there (dark parts on cream fade out).
func specialized(_ light: Any, _ dark: Any) -> [[String: Any]] {
    [["value": light], ["appearance": "dark", "value": dark], ["appearance": "tinted", "value": dark]]
}

func group(_ p: Part) -> [String: Any] {
    [
        "layers": [["name": p.name, "image-name-specializations": specialized("\(p.name)-light.svg", "\(p.name)-dark.svg")]],
        "lighting": "individual",
        "shadow-specializations": specialized(["kind": "neutral", "opacity": p.shadow.light],
                                              ["kind": "neutral", "opacity": p.shadow.dark]),
        "specular": false,
        "translucency": ["enabled": false, "value": 0],
    ]
}

let icon: [String: Any] = [
    "fill-specializations": specialized(["solid": srgb(face.light)], ["solid": srgb(face.dark)]),
    "groups": parts.map(group),
    "supported-platforms": ["squares": ["macOS"]],
]

// MARK: Write

let fm = FileManager.default
try? fm.removeItem(at: assets)
try fm.createDirectory(at: assets, withIntermediateDirectories: true)
for p in parts {
    try art(p.d, p.colour.light, p.bevel.light).write(to: assets.appendingPathComponent("\(p.name)-light.svg"), atomically: true, encoding: .utf8)
    try art(p.d, p.colour.dark, p.bevel.dark).write(to: assets.appendingPathComponent("\(p.name)-dark.svg"), atomically: true, encoding: .utf8)
}
let json = try JSONSerialization.data(withJSONObject: icon, options: [.prettyPrinted, .sortedKeys])
try (String(decoding: json, as: UTF8.self) + "\n").write(to: root.appendingPathComponent("icon.json"), atomically: true, encoding: .utf8)

// MARK: README preview

/// Renders the light icon with ictool from a copy off the repo volume (exFAT `._` files trip it).
let ictool = "/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"
if fm.isExecutableFile(atPath: ictool) {
    let tmp = fm.temporaryDirectory.appendingPathComponent("snapline-icon-\(getpid())")
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }
    let copy = tmp.appendingPathComponent("AppIcon.icon")
    try fm.createDirectory(at: copy.appendingPathComponent("Assets"), withIntermediateDirectories: true)
    let files = try fm.contentsOfDirectory(atPath: assets.path).filter { !$0.hasPrefix("._") }.map { "Assets/\($0)" }
    for rel in ["icon.json"] + files {
        try fm.copyItem(at: root.appendingPathComponent(rel), to: copy.appendingPathComponent(rel))
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: ictool)
    p.arguments = [copy.path, "--export-image", "--output-file", fm.currentDirectoryPath + "/docs/icon.png",
                   "--platform", "macOS", "--rendition", "Default", "--width", "512", "--height", "512", "--scale", "2"]
    p.standardOutput = FileHandle.nullDevice
    try p.run(); p.waitUntilExit()
    precondition(p.terminationStatus == 0, "ictool failed")
} else {
    print("ictool not found (needs Xcode 26); docs/icon.png not updated")
}
