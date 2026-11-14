public enum CaptureError: Error, Equatable, Sendable {
    /// Screen Recording permission is missing or stale. Never fall back to another API.
    case permissionDenied
    case windowNotFound
    case failed(String)
}
