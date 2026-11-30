import XCTest
@testable import DynamicNotch

final class AppleInternetProbeTests: XCTestCase {
    func testAPingReplyMeansInternetWithoutARequest() {
        var requests = 0
        let probe = AppleInternetProbe(
            callbackQueue: .main,
            ping: { $0(true) },
            request: { requests += 1; $0(true) }
        )

        XCTAssertEqual(result(of: probe), true)
        XCTAssertEqual(requests, 0)
    }

    func testARequestDecidesWhenThePingGetsNoReply() {
        let answered = AppleInternetProbe(callbackQueue: .main, ping: { $0(false) }, request: { $0(true) })
        let silent = AppleInternetProbe(callbackQueue: .main, ping: { $0(false) }, request: { $0(false) })

        XCTAssertEqual(result(of: answered), true)
        XCTAssertEqual(result(of: silent), false)
    }

    func testTheResultArrivesOnTheCallbackQueue() {
        let queue = DispatchQueue(label: "AppleInternetProbeTests")
        let key = DispatchSpecificKey<Bool>()
        queue.setSpecific(key: key, value: true)
        let probe = AppleInternetProbe(callbackQueue: queue, ping: { $0(false) }, request: { $0(true) })
        let delivered = expectation(description: "result")
        var wasOnQueue = false

        probe.probe { _ in
            wasOnQueue = DispatchQueue.getSpecific(key: key) == true
            delivered.fulfill()
        }

        wait(for: [delivered], timeout: 2)
        XCTAssertTrue(wasOnQueue)
    }

    func testPingSendsOnePacketWithATimeout() {
        XCTAssertEqual(
            AppleInternetProbe.pingArguments(host: "apple.com", timeoutSeconds: 3),
            ["-c", "1", "-t", "3", "-q", "apple.com"]
        )
        XCTAssertEqual(AppleInternetProbe.pingHost, "apple.com")
        XCTAssertEqual(AppleInternetProbe.requestURL.host, "www.apple.com")
        XCTAssertEqual(AppleInternetProbe.requestURL.scheme, "https")
    }

    func testOnlyASuccessOrARedirectCountsAsAResponse() {
        XCTAssertTrue(AppleInternetProbe.isSuccessful(statusCode: 200))
        XCTAssertTrue(AppleInternetProbe.isSuccessful(statusCode: 399))
        XCTAssertFalse(AppleInternetProbe.isSuccessful(statusCode: 199))
        XCTAssertFalse(AppleInternetProbe.isSuccessful(statusCode: 400))
        XCTAssertFalse(AppleInternetProbe.isSuccessful(statusCode: 503))
        XCTAssertFalse(AppleInternetProbe.isSuccessful(statusCode: nil))
    }

    private func result(of probe: AppleInternetProbe) -> Bool? {
        let delivered = expectation(description: "result")
        var result: Bool?

        probe.probe {
            result = $0
            delivered.fulfill()
        }

        wait(for: [delivered], timeout: 2)
        return result
    }
}
