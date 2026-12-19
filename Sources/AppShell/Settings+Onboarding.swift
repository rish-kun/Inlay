import Foundation

/// The welcome guide's state (OnboardingWindow.swift).
extension Settings {
    /// The guide has been seen to its end or closed: it no longer opens by itself at launch.
    public var onboardingCompleted: Bool {
        get { store.object(forKey: "onboardingCompleted") as? Bool ?? false }
        set { store(newValue, forKey: "onboardingCompleted") }
    }

    /// The step the guide picks up at after its Relaunch Inlay button, read once at the next launch.
    var onboardingResumeStep: OnboardingStep? {
        get { (store.object(forKey: "onboardingResumeStep") as? Int).flatMap(OnboardingStep.init(rawValue:)) }
        set { store(newValue?.rawValue, forKey: "onboardingResumeStep") }
    }
}
