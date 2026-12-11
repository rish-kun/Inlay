import Annotations
import CoreGraphics

extension EditorWindowController {
    /// The document for a device scene (`inlay mockup`): its crop as the screen shows it, and its
    /// annotations apart, to draw over the device (`Exporter.deviceShot`). Nil if no image shows.
    public func scriptDeviceShot() -> (screen: CGImage, overlay: DeviceScene.Overlay?)? {
        finishTextEditing()
        return Exporter.deviceShot(base: baseImage, document: editorDocument, scale: scale, assets: assets, effected: effectsPicture)
    }
}
