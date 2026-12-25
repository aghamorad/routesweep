import Foundation

// No sockets, credentials, actual app replacement, or user preferences.
private final class Feed: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var tag = "v999.2.0"
    nonisolated(unsafe) static var mode = ""
    static let slug = "aghamorad/routesweep"
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let u = request.url!, api = u.host == "api.github.com"
        let base = "https://github.com/" + Self.slug + "/releases/download/" + Self.tag + "/"
        let asset = Self.mode == "wrong os" ? "Spare-linux-universal.zip" : "RouteSweep-999.2.0-universal.zip"
        let digest = String(repeating: "a", count: 64)
        let archives = [["name":asset,"browser_download_url":base+asset],["name":"SHA256SUMS.txt","browser_download_url":base+"SHA256SUMS.txt"]]
        let fields = ["tag_name":Self.tag, "assets":Self.mode == "missing sum" ? Array(archives.prefix(1)) : archives] as [String:Any]
        var payload = api ? try! JSONSerialization.data(withJSONObject: fields) : Data((digest + "  " + asset + "\n").utf8)
        if !api && Self.mode == "invalid sum" { payload = Data(("bogus  " + asset).utf8) }
        if !api && Self.mode == "conflicting sums" { payload.append(Data((String(repeating:"b",count:64) + "  " + asset).utf8)) }
        var final = u, status = 200
        if Self.mode == "malformed" && api { payload = Data("{".utf8) }
        if ["down","fallback","wrong repo","invalid sum","conflicting sums"].contains(Self.mode) && api { status = 429 }
        if !api && request.httpMethod == "HEAD" {
            if ["down","malformed"].contains(Self.mode) { status = 503 }
            else { final = URL(string: "https://github.com/" + (Self.mode == "wrong repo" ? "another/project" : Self.slug) + "/releases/tag/" + Self.tag)! }
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: final,statusCode:status,httpVersion:nil,headerFields:nil)!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:payload); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct UpdateFeedFixtures {
 static func main() async {
    let conf = URLSessionConfiguration.ephemeral
    conf.protocolClasses = [Feed.self]
    let session = URLSession(configuration: conf)
    var errors = 0
    for (mode, tag, expect) in [("valid","v999.2.0","offered"), ("down","v999.2.0","unknown"), ("wrong os","v999.2.0","unknown"), ("malformed","v999.2.0","unknown"), ("invalid tag","v999.x.2","unknown"), ("fallback","v999.2.0","offered"), ("wrong repo","v999.2.0","unknown"), ("missing sum","v999.2.0","unknown"), ("invalid sum","v999.2.0","unknown"), ("conflicting sums","v999.2.0","unknown"), ("downgrade","v0.0.1","current")] {
        Feed.mode = mode; Feed.tag = tag
        let answer = await UpdateChecker.check(session: session)
        let got = answer.updateAvailable && answer.downloadURL != nil ? "offered" : (answer.summary.contains("latest version") ? "current" : "unknown")
        print("\(got == expect ? "PASS" : "FAIL") \(mode) expected=\(expect) actual=\(got)")
        if got != expect { errors += 1 }
    }
    exit(errors == 0 ? 0 : 1)
 }
}
