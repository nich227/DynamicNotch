import Foundation

/// This decides whether the internet is available. A network connection alone does not decide it. While the Mac has
/// a connection, a probe checks at intervals that the internet answers. Call every method on one serial queue, and
/// make the probe and the schedule deliver on that queue too.
final class InternetAvailabilityChecker {
    typealias Schedule = (TimeInterval, @escaping () -> Void) -> Void

    /// The time between two probes while the internet answers.
    static let onlineInterval: TimeInterval = 60
    /// The time before the next probe after one that failed.
    static let retryInterval: TimeInterval = 3
    /// One failed probe can be a short gap (e.g. while a network is joined), but this many in a row count.
    static let failuresBeforeUnavailable = 2

    /// Called when a probe result changes `isAvailable`. A change of the connection does not call it, because the
    /// caller of `update(isConnected:)` reads `isAvailable` right after the call.
    var onChange: ((Bool) -> Void)?
    private(set) var isAvailable = true

    private let probe: InternetProbing
    private let schedule: Schedule
    private var isConnected = false
    private var isProbing = false
    private var failures = 0
    /// Counts the changes of the connection. A probe result or a scheduled probe from an earlier count is dropped.
    private var generation = 0

    init(probe: InternetProbing, schedule: @escaping Schedule) {
        self.probe = probe
        self.schedule = schedule
    }

    func update(isConnected: Bool) {
        let wasConnected = self.isConnected
        self.isConnected = isConnected

        guard isConnected else {
            if wasConnected {
                generation += 1
            }
            failures = 0
            isAvailable = false
            return
        }

        guard !wasConnected else { return }
        generation += 1
        failures = 0
        startProbe()
    }

    func stop() {
        generation += 1
        isConnected = false
        failures = 0
    }

    private func startProbe() {
        guard isConnected, !isProbing else { return }
        isProbing = true
        let generation = self.generation

        probe.probe { [weak self] hasInternet in
            self?.finishProbe(hasInternet: hasInternet, generation: generation)
        }
    }

    private func finishProbe(hasInternet: Bool, generation: Int) {
        isProbing = false

        guard generation == self.generation else {
            startProbe()
            return
        }

        if hasInternet {
            failures = 0
            setAvailable(true)
            scheduleProbe(after: Self.onlineInterval)
        } else {
            failures += 1
            if failures >= Self.failuresBeforeUnavailable {
                setAvailable(false)
            }
            scheduleProbe(after: Self.retryInterval)
        }
    }

    private func scheduleProbe(after delay: TimeInterval) {
        let generation = self.generation

        schedule(delay) { [weak self] in
            guard let self, generation == self.generation else { return }
            self.startProbe()
        }
    }

    private func setAvailable(_ isAvailable: Bool) {
        guard self.isAvailable != isAvailable else { return }
        self.isAvailable = isAvailable
        onChange?(isAvailable)
    }
}
