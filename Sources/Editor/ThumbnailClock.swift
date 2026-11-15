/// A delayed action from `ThumbnailClock`; cancelling it drops the action.
@MainActor
final class ThumbnailTimer {
    private(set) var isCancelled = false
    fileprivate var task: Task<Void, Never>?

    func cancel() {
        isCancelled = true
        task?.cancel()
        task = nil
    }
}

/// The card's delays (the short claim, long-press, tooltip pause) and the time its tooltip warm-up
/// is measured against. Tests swap in a clock they move by hand, so no test waits on real time.
@MainActor
class ThumbnailClock {
    static let system = ThumbnailClock()

    var now: ContinuousClock.Instant { .now }

    /// Runs `action` after `delay` unless the timer is cancelled first.
    func after(_ delay: Duration, _ action: @escaping @MainActor () -> Void) -> ThumbnailTimer {
        let timer = ThumbnailTimer()
        timer.task = Task { [weak timer] in
            try? await Task.sleep(for: delay)
            guard let timer, !timer.isCancelled else { return }
            timer.task = nil
            action()
        }
        return timer
    }
}
