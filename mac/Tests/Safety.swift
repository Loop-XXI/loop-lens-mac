import Foundation
import CoreVideo

// Intercept every request in this test session. No network or desktop access.
private final class MarketFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let feed = MarketFeed(rawValue: url.absoluteString) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return
        }
        // Deliberately omit Content-Length to exercise incremental limits.
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(repeating: 32, count: MarketFeed.byteLimit))
        if feed == .kraken { client?.urlProtocol(self, didLoad: Data([32])) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func checkSafety() async {
    let config = MarketFeed.configuration()
    check(config.urlCache == nil && config.httpCookieStorage == nil && !config.httpShouldSetCookies &&
          config.urlCredentialStorage == nil && config.timeoutIntervalForResource == 6, "ephemeral quote policy")
    config.protocolClasses = [MarketFixture.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    for feed in MarketFeed.allCases {
        let request = feed.request
        check(request.url?.scheme == "https" && request.httpMethod == "GET" && request.httpBody == nil &&
              request.httpBodyStream == nil && request.url?.user == nil && request.url?.password == nil &&
              request.value(forHTTPHeaderField: "Cookie") == nil && request.value(forHTTPHeaderField: "Authorization") == nil,
              "fixed GET without credentials or payload")
    }
    let feed = MarketFeed.coinbase
    let origin = feed.request.url!, other = MarketFeed.mempool.request.url!
    func response(_ status: Int = 200, _ headers: [String: String] = [:], url: URL? = nil) -> HTTPURLResponse {
        HTTPURLResponse(url: url ?? origin, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }
    check(feed.accepts(response()) && feed.accepts(response(200, ["Age":"299"])), "fresh response")
    for age in ["300", "-1", "bad", "999999999999999999999999"] {
        check(!feed.accepts(response(200, ["Age": age])), "malformed or stale Age")
    }
    check(!feed.accepts(response(200, ["Content-Length":"64000"])) && !feed.accepts(response(503)) &&
          !feed.accepts(response(url: other)) && !feed.accepts(response(url: origin.appendingPathComponent("other"))),
          "reject oversized, failed or unexpected response")
    let task = session.dataTask(with: feed.request)
    defer { task.cancel() }
    for destination in [other, origin.appendingPathComponent("other")] {
        var denied = false
        let redirect = response(302, ["Location":destination.absoluteString])
        NoQuoteRedirects().urlSession(session, task: task, willPerformHTTPRedirection: redirect,
                                     newRequest: URLRequest(url: destination)) { denied = ($0 == nil) }
        check(denied && !feed.accepts(redirect), "decline redirection before a second request")
    }
    let atLimit = await feed.read(using: session), tooLarge = await MarketFeed.kraken.read(using: session)
    check(atLimit?.count == MarketFeed.byteLimit && tooLarge == nil, "bound unannounced response size")
    print("PASS: GET only, no cookies or saved credentials, redirect denial, Age, status, exact URL and streaming limit")

    var gate = CaptureGate()
    check(!gate.allowsCapture,"launch is private")
    var waiting = true
    gate.updatePermission(approved:false,waiting:&waiting)
    check(waiting && !gate.allowsCapture,"denial leaves Lens off")
    gate.updatePermission(approved:true,waiting:&waiting)
    check(!waiting && !gate.allowsCapture,"grant between click and poll cannot resume capture")
    gate.screensAsleep = true; gate.sessionInactive = true; gate.paused = false
    gate.screensAsleep = false
    check(!gate.allowsCapture, "display wake cannot undo a user switch")
    gate.screensAsleep = true; gate.sessionInactive = false
    check(!gate.allowsCapture, "user switch cannot undo a sleeping display")
    gate.screensAsleep = false
    check(gate.allowsCapture, "resume only when all gates clear")
    let unusable = Delivery()
    let probe = FrameReader(size:CGSize(width:8,height:8),publish:{unusable.add($0)},ended:{})
    probe.queue.sync {
        probe.receive(.idle,pixels:nil)
        check(unusable.receivedCounts().isEmpty,"idle retains valid labels")
        probe.receive(nil,pixels:nil);probe.receive(.complete,pixels:nil);probe.receive(.started,pixels:nil)
        check(unusable.receivedCounts() == [0,0,0],"missing status or pixels clears labels")
    }
    probe.stop()
    let events = Delivery()
    let reader = FrameReader(size: CGSize(width: 8, height: 8), publish: { events.add($0) }, ended: {})
    var bad: CVPixelBuffer?, good: CVPixelBuffer?
    check(CVPixelBufferCreate(nil, 8, 8, kCVPixelFormatType_OneComponent8, nil, &bad) == kCVReturnSuccess &&
          CVPixelBufferCreate(nil, 8, 8, kCVPixelFormatType_32BGRA, nil, &good) == kCVReturnSuccess, "buffer fixtures")
    reader.queue.sync { reader.accept(bad!) }
    check(events.receivedCounts() == [0], "non-BGRA invalidates rather than sampling the wrong stride")
    reader.queue.sync { reader.accept(good!) }
    reader.stop()
    reader.queue.sync { reader.accept(good!) }
    try? await Task.sleep(nanoseconds: 400_000_000)
    check(reader.queue.sync { reader.readCount == 0 } && events.receivedCounts() == [0,0], "stop drops pending and future frames")
    print("PASS: private startup, permission changes, wake, invalid frames, idle and stop with a pending frame")
}
