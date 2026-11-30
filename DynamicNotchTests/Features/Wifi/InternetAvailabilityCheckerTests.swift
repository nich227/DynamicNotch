import XCTest
@testable import DynamicNotch

final class InternetAvailabilityCheckerTests: XCTestCase {
    private var probe: ManualInternetProbe!
    private var scheduled: [(delay: TimeInterval, work: () -> Void)]!
    private var changes: [Bool]!
    private var checker: InternetAvailabilityChecker!

    override func setUp() {
        super.setUp()
        probe = ManualInternetProbe()
        scheduled = []
        changes = []
        checker = InternetAvailabilityChecker(probe: probe) { [unowned self] delay, work in
            self.scheduled.append((delay, work))
        }
        checker.onChange = { [unowned self] isAvailable in
            self.changes.append(isAvailable)
        }
    }

    override func tearDown() {
        checker = nil
        probe = nil
        scheduled = nil
        changes = nil
        super.tearDown()
    }

    func testAConnectionStartsOneProbe() {
        checker.update(isConnected: true)
        checker.update(isConnected: true)

        XCTAssertEqual(probe.started, 1)
        XCTAssertTrue(checker.isAvailable)
    }

    func testAnAnswerKeepsTheInternetAvailableAndSchedulesTheNextProbe() {
        checker.update(isConnected: true)
        probe.finish(true)

        XCTAssertTrue(checker.isAvailable)
        XCTAssertEqual(changes, [])
        XCTAssertEqual(scheduled.map(\.delay), [InternetAvailabilityChecker.onlineInterval])

        scheduled[0].work()
        XCTAssertEqual(probe.started, 2)
    }

    func testOneFailedProbeDoesNotChangeTheState() {
        checker.update(isConnected: true)
        probe.finish(false)

        XCTAssertTrue(checker.isAvailable)
        XCTAssertEqual(changes, [])
        XCTAssertEqual(scheduled.map(\.delay), [InternetAvailabilityChecker.retryInterval])
    }

    func testTwoFailedProbesInARowMakeTheInternetUnavailable() {
        checker.update(isConnected: true)
        probe.finish(false)
        scheduled[0].work()
        probe.finish(false)

        XCTAssertFalse(checker.isAvailable)
        XCTAssertEqual(changes, [false])
        XCTAssertEqual(scheduled.map(\.delay), [InternetAvailabilityChecker.retryInterval, InternetAvailabilityChecker.retryInterval])
    }

    func testAnAnswerAfterFailuresMakesTheInternetAvailableAgain() {
        checker.update(isConnected: true)
        probe.finish(false)
        scheduled[0].work()
        probe.finish(false)
        scheduled[1].work()
        probe.finish(true)

        XCTAssertTrue(checker.isAvailable)
        XCTAssertEqual(changes, [false, true])

        // The count of failures starts again after an answer.
        scheduled[2].work()
        probe.finish(false)
        XCTAssertTrue(checker.isAvailable)
    }

    func testALostConnectionIsUnavailableAtOnceWithoutACallback() {
        checker.update(isConnected: false)

        XCTAssertFalse(checker.isAvailable)
        XCTAssertEqual(changes, [])
        XCTAssertEqual(probe.started, 0)
    }

    func testAReconnectionStaysUnavailableUntilAProbeAnswers() {
        checker.update(isConnected: false)
        checker.update(isConnected: true)

        XCTAssertFalse(checker.isAvailable)
        XCTAssertEqual(probe.started, 1)

        probe.finish(true)
        XCTAssertTrue(checker.isAvailable)
        XCTAssertEqual(changes, [true])
    }

    func testTheResultOfAProbeFromBeforeAReconnectionIsDropped() {
        checker.update(isConnected: true)
        checker.update(isConnected: false)
        checker.update(isConnected: true)
        XCTAssertEqual(probe.started, 1)

        probe.finish(true)
        XCTAssertFalse(checker.isAvailable)
        XCTAssertEqual(probe.started, 2)
        XCTAssertTrue(scheduled.isEmpty)

        probe.finish(true)
        XCTAssertTrue(checker.isAvailable)
    }

    func testAScheduledProbeFromBeforeADisconnectionDoesNotRun() {
        checker.update(isConnected: true)
        probe.finish(true)
        checker.update(isConnected: false)

        scheduled[0].work()
        XCTAssertEqual(probe.started, 1)

        // After a reconnection, the new connection has a schedule of its own.
        checker.update(isConnected: true)
        probe.finish(true)
        scheduled[0].work()

        XCTAssertEqual(probe.started, 2)
        XCTAssertEqual(scheduled.count, 2)
    }

    func testStopDropsLaterResults() {
        checker.update(isConnected: true)
        checker.stop()

        probe.finish(false)

        XCTAssertEqual(probe.started, 1)
        XCTAssertTrue(scheduled.isEmpty)
        XCTAssertEqual(changes, [])
    }
}

private final class ManualInternetProbe: InternetProbing {
    private(set) var started = 0
    private var completions: [(Bool) -> Void] = []

    func probe(completion: @escaping (Bool) -> Void) {
        started += 1
        completions.append(completion)
    }

    func finish(_ hasInternet: Bool) {
        completions.removeFirst()(hasInternet)
    }
}
