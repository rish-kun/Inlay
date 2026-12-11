import CoreGraphics
import Foundation

/// A treatment of a backdrop's background only: the picture behind the screenshot printed as a
/// risograph, repainted in oil, set behind fluted glass… The screenshot, a device and every
/// annotation are drawn over it afterwards and never pass through it, so the finish never touches
/// the UI being shown. A value, like the rest of a backdrop: every render derives the pixels again
/// (`BackgroundFinisher`), the same pixels every time.
public struct BackgroundFinish: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case risograph
        case newsprint
        case halftone
        case dither
        case oil
        case watercolor
        case ink
        case flutedGlass = "fluted-glass"
        case cinematic
        case softBlur = "soft-blur"

        public var title: String {
            switch self {
            case .risograph: "Risograph"
            case .newsprint: "Newsprint"
            case .halftone: "Halftone"
            case .dither: "One-bit Dither"
            case .oil: "Oil Paint"
            case .watercolor: "Watercolor"
            case .ink: "Ink Wash"
            case .flutedGlass: "Fluted Glass"
            case .cinematic: "Cinematic"
            case .softBlur: "Soft Focus"
            }
        }

        /// Where a new finish of this kind starts: the print and paint looks read best at full
        /// strength; a blur or a grade at full strength would bury the picture.
        public var defaultAmount: Double {
            switch self {
            case .softBlur: 55
            case .cinematic: 70
            case .flutedGlass: 70
            default: 100
            }
        }
    }

    public var kind: Kind
    /// 0…100: how strongly it shows (for most kinds a mix with the plain picture; for soft focus
    /// the blur, for fluted glass the refraction, for cinematic the grade).
    public var amount: Double

    public init(_ kind: Kind, amount: Double? = nil) {
        self.kind = kind
        self.amount = min(max(amount ?? kind.defaultAmount, 0), 100)
    }

    /// Whether it changes anything.
    public var isVisible: Bool { amount > 0 }
}

/// A background drawn in code, so the app ships scenery without shipping pictures: each renders at
/// any size from a fixed seed (`BuiltinBackgrounds`). Stored by name in a `Backdrop.Fill`.
public enum BuiltinBackground: String, CaseIterable, Sendable {
    case dunes, ridges, clouds, paper, aurora, bloom

    public var title: String {
        switch self {
        case .dunes: "Dunes"
        case .ridges: "Ridges"
        case .clouds: "Clouds"
        case .paper: "Paper"
        case .aurora: "Aurora"
        case .bloom: "Bloom"
        }
    }
}

/// Who took a photo and where it came from, kept with the document so whoever exports it (a
/// person, or an agent through `doc info`) can credit it.
public struct PhotoCredit: Codable, Hashable, Sendable {
    /// "unsplash".
    public var source: String
    /// The photo's id at its source.
    public var photoID: String
    public var photographer: String
    /// The photographer's profile, with the referral parameters the source asks for.
    public var photographerURL: String
    /// The photo's page, with the referral parameters.
    public var photoURL: String

    public init(source: String, photoID: String, photographer: String, photographerURL: String, photoURL: String) {
        self.source = source
        self.photoID = photoID
        self.photographer = photographer
        self.photographerURL = photographerURL
        self.photoURL = photoURL
    }

    public var sourceName: String { source == "unsplash" ? "Unsplash" : source.capitalized }

    /// "Photo by Jane Doe on Unsplash".
    public var text: String { "Photo by \(photographer) on \(sourceName)" }
}

/// A photo used as a background: its pixels copied into the background store (`BackgroundStore`)
/// under a name made from their own hash, so the document needs only this value, and a capture
/// restored days later finds its photo even if the file it came from has moved.
public struct BackgroundPhoto: Codable, Hashable, Sendable {
    /// The stored file's name without extension: a hash of its bytes.
    public var id: String
    /// Its pixel size as stored.
    public var width: Int
    public var height: Int
    /// What it was called (a file name, or the source's description), for tooltips and VoiceOver.
    public var name: String?
    public var credit: PhotoCredit?

    public init(id: String, width: Int, height: Int, name: String? = nil, credit: PhotoCredit? = nil) {
        self.id = id
        self.width = width
        self.height = height
        self.name = name
        self.credit = credit
    }
}
