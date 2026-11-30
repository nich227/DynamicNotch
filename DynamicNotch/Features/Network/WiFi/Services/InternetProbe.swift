import Foundation

/// Checks once whether the internet can be reached.
protocol InternetProbing: AnyObject {
    func probe(completion: @escaping (Bool) -> Void)
}

/// It asks apple.com whether the internet can be reached. It sends one ping first. When the ping gets no reply, it
/// sends an HTTPS request because some networks block ping.
final class AppleInternetProbe: InternetProbing {
    typealias Check = (@escaping (Bool) -> Void) -> Void

    static let pingHost = "apple.com"
    static let pingTimeoutSeconds = 3
    static let requestURL = URL(string: "https://www.apple.com/library/test/success.html")!
    static let requestTimeout: TimeInterval = 5

    private let ping: Check
    private let request: Check
    private let callbackQueue: DispatchQueue

    init(callbackQueue: DispatchQueue, ping: Check? = nil, request: Check? = nil) {
        self.callbackQueue = callbackQueue
        self.ping = ping ?? Self.systemPing
        self.request = request ?? Self.httpsRequest
    }

    func probe(completion: @escaping (Bool) -> Void) {
        let callbackQueue = self.callbackQueue
        let request = self.request

        ping { hasReply in
            guard !hasReply else {
                callbackQueue.async { completion(true) }
                return
            }

            request { hasResponse in
                callbackQueue.async { completion(hasResponse) }
            }
        }
    }

    static func pingArguments(host: String, timeoutSeconds: Int) -> [String] {
        ["-c", "1", "-t", String(timeoutSeconds), "-q", host]
    }

    static func isSuccessful(statusCode: Int?) -> Bool {
        guard let statusCode else { return false }
        return (200..<400).contains(statusCode)
    }

    private static func systemPing(completion: @escaping (Bool) -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/sbin/ping")
        process.arguments = pingArguments(host: pingHost, timeoutSeconds: pingTimeoutSeconds)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { finished in
            completion(finished.terminationStatus == 0)
        }

        do {
            try process.run()
        } catch {
            process.terminationHandler = nil
            completion(false)
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = requestTimeout
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    private static func httpsRequest(completion: @escaping (Bool) -> Void) {
        var request = URLRequest(url: requestURL)
        request.httpMethod = "HEAD"

        session.dataTask(with: request) { _, response, _ in
            completion(isSuccessful(statusCode: (response as? HTTPURLResponse)?.statusCode))
        }.resume()
    }
}
