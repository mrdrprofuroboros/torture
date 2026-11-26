import XCTest
@testable import TortureCore

final class CoreTests: XCTestCase {
    func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")!)
    }
    func testFullFeed() throws {
        let items = try TorznabParser.parse(fixture("releases.xml"))
        XCTAssertEqual(items.count, 2)
        let r = items[0]
        XCTAssertEqual(r.title, "Example film & test — 1080p")
        XCTAssertEqual(r.seeders, 24); XCTAssertEqual(r.peers, 30)
        XCTAssertEqual(r.size, 1_500_000_000)
        XCTAssertEqual(r.indexer, "Fixture indexer")
        XCTAssertEqual(r.description, "Public-domain fixture description.")
        XCTAssertEqual(r.metadata["language"], "en, fr")
        XCTAssertEqual(r.images.count, 3)
        XCTAssertEqual(r.original?.host, "example.invalid")
        XCTAssertEqual(r.comments?.fragment, "comments")
        XCTAssertNotNil(r.magnet); XCTAssertNotNil(r.download)
    }
    func testMissingIsNotZero() throws {
        let r = try TorznabParser.parse(fixture("releases.xml"))[1]
        XCTAssertNil(r.seeders); XCTAssertNil(r.size); XCTAssertNil(r.original)
        XCTAssertEqual(r.seedLabel, "Seeders unknown")
        XCTAssertTrue(r.images.isEmpty); XCTAssertTrue(r.description.isEmpty)
        XCTAssertNotNil(r.magnet)
    }
    func testUntrustedMarkupAndSchemes() throws {
        let xml = """
        <rss><channel><item><title>Hostile fixture</title><guid>file:///etc/passwd</guid>
        <link>javascript:alert(1)</link><comments>https://user:pass@example.invalid/</comments>
        <description><![CDATA[<img src='file:///private/nope'><img src='https://example.invalid/p.png'><style>evil</style><b>Hello</b> &amp; goodbye]]></description>
        </item></channel></rss>
        """
        let r = try TorznabParser.parse(Data(xml.utf8))[0]
        XCTAssertNil(r.original); XCTAssertNil(r.download); XCTAssertNil(r.comments)
        XCTAssertEqual(r.images.count, 1)
        XCTAssertEqual(r.description, "Hello & goodbye")
    }
    func testRejectsDTDAndMalformedFeeds() {
        for xml in ["<!DOCTYPE rss [<!ENTITY x SYSTEM 'file:///etc/passwd'>]><rss>&x;</rss>", "<rss><channel>", "<html>login</html>", "<error code='100' description='private error'/>"] {
            XCTAssertThrowsError(try TorznabParser.parse(Data(xml.utf8)))
        }
        let utf16 = "<!DOCTYPE rss><rss/>".data(using: .utf16)!
        XCTAssertThrowsError(try TorznabParser.parse(utf16))
        XCTAssertThrowsError(try TorznabParser.parse("<!DOCTYPE rss><rss/>".data(using: .utf16LittleEndian)!))
    }
    func testIndexerDiscoveryUsesOnlyConfiguredSafeUniqueIDs() throws {
        let xml = """
        <indexers><indexer id="example-1" configured="true"/><indexer id="example-1" configured="true"/>
        <indexer id="all" configured="true"/><indexer id="second" configured="false"/>
        <indexer id="../etc" configured="true"/><indexer id="example&#10;" configured="true"/></indexers>
        """
        XCTAssertEqual(try TorznabParser.indexers(Data(xml.utf8)), ["example-1"])
        XCTAssertThrowsError(try TorznabParser.indexers(Data("<rss/>".utf8)))
    }
    func testRejectsDeepXML() {
        let xml = "<rss>" + String(repeating: "<a>", count: 70) + String(repeating: "</a>", count: 70) + "</rss>"
        XCTAssertThrowsError(try TorznabParser.parse(Data(xml.utf8)))
    }
    func testFeedLimit() {
        XCTAssertThrowsError(try TorznabParser.parse(Data(repeating: 32, count: 8 * 1024 * 1024 + 1)))
    }
    func testURLValidation() throws {
        XCTAssertEqual(try SafeURL.endpoint("http://localhost:8090/prefix").path, "/prefix")
        for value in ["file:///tmp/test", "https://user:secret@example.invalid/", "https://example.invalid/?apikey=secret", "https://example.invalid/#x", "not a url"] {
            XCTAssertThrowsError(try SafeURL.endpoint(value))
        }
        XCTAssertNil(SafeURL.magnet("https://example.invalid"))
        XCTAssertNil(SafeURL.magnet("magnet:?dn=no-infohash"))
        XCTAssertTrue(SafeURL.sameOrigin(URL(string: "https://example.invalid/a")!, URL(string: "https://example.invalid:443/b")!))
        XCTAssertFalse(SafeURL.sameOrigin(URL(string: "https://example.invalid/a")!, URL(string: "http://example.invalid/b")!))
    }
    func testLocalDefaultsDoNotContainSecrets() throws {
        let config = Configuration()
        try config.validate()
        XCTAssertEqual(try SafeURL.endpoint(config.jackett).host, "127.0.0.1")
        XCTAssertEqual(try SafeURL.endpoint(config.torrServer).port, 8090)
        XCTAssertTrue(config.apiKey.isEmpty && config.username.isEmpty && config.password.isEmpty)
        let http = HTTPClient(); defer { http.close() }
        XCTAssertThrowsError(try Backend(config: config, http: http).searchRequest("example"))
    }
    func testRequestsEncodeSecretsOnlyWhereRequired() throws {
        var config = Configuration()
        config.jackett = "https://indexer.invalid/torznab/api"
        config.apiKey = "fixture&key=+"
        config.torrServer = "https://server.invalid/prefix"
        config.username = "fixture"; config.password = "p:a:ss"
        let http = HTTPClient(); defer { http.close() }
        let backend = Backend(config: config, http: http)
        let search = try backend.searchRequest("a & b/кино")
        let items = URLComponents(url: search.url!, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(items.first { $0.name == "q" }?.value, "a & b/кино")
        XCTAssertEqual(items.first { $0.name == "apikey" }?.value, config.apiKey)
        XCTAssertNil(search.value(forHTTPHeaderField: "Authorization"))
        let server = try backend.serverRequest(path: "torrents", json: ["action": "get", "hash": "fixture"])
        XCTAssertEqual(server.url?.path, "/prefix/torrents")
        XCTAssertEqual(server.value(forHTTPHeaderField: "Authorization"), "Basic " + Data("fixture:p:a:ss".utf8).base64EncodedString())
        XCTAssertFalse(String(data: server.httpBody!, encoding: .utf8)!.contains(config.apiKey))
    }
    func testPreflightRejectsPartialMalformedOrUnavailableLists() throws {
        let hash = String(repeating: "a", count: 40)
        XCTAssertEqual(try Backend.decodeHashes(Data("[]".utf8)), [])
        XCTAssertEqual(try Backend.decodeHashes(Data("[{\"hash\":\"\(hash.uppercased())\"}]".utf8)), [hash])
        for text in ["null", "{}", "<html>error</html>", "[{\"hash\":\"bad\"}]",
                     "[{\"hash\":\"\(hash)\"}, {}]"] {
            XCTAssertThrowsError(try Backend.decodeHashes(Data(text.utf8)))
        }
        let status = try JSONDecoder().decode(TorrentStatus.self, from: fixture("status.json"))
        let checked = try status.checkedHash().lowercased()
        XCTAssertEqual(try WatchEntry(status: status, before: [checked]).retention, .preexisting)
        XCTAssertEqual(try WatchEntry(status: status, before: []).retention, .unownedNew)
        XCTAssertEqual(try WatchEntry(status: status, before: nil).retention, .unknown)
    }
    func testUploadAndStreamUseServerIDsNotArrayOffsets() throws {
        let status = try JSONDecoder().decode(TorrentStatus.self, from: fixture("status.json"))
        XCTAssertEqual(status.videos.map(\.id), [3, 2])
        var config = Configuration(); config.torrServer = "http://localhost:8090/base"
        let http = HTTPClient(); defer { http.close() }
        let backend = Backend(config: config, http: http)
        let stream = try backend.streamURL(hash: status.checkedHash(), file: status.videos[0])
        XCTAssertEqual(stream.path, "/base/stream")
        let items = URLComponents(url: stream, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(items.first { $0.name == "index" }?.value, "3")
        XCTAssertTrue(items.contains { $0.name == "play" }); XCTAssertFalse(items.contains { $0.name == "m3u" })
        XCTAssertNil(stream.user); XCTAssertNil(stream.password)
        let upload = try backend.uploadRequest(Data("d4:infodee".utf8))
        let body = String(data: upload.httpBody!, encoding: .utf8)!
        XCTAssertTrue(body.contains("filename=\"release.torrent\""))
        XCTAssertTrue(body.contains("d4:infodee"))
        XCTAssertFalse(body.contains("name=\"save\""))
        XCTAssertThrowsError(try backend.uploadRequest(Data("<html>login</html>".utf8)))
        XCTAssertThrowsError(try backend.streamURL(hash: "not-a-hash", file: status.videos[0]))
    }
}

final class BackendIntegrationTests: XCTestCase {
    func backend(path: String = "/torznab/api") throws -> Backend {
        guard let base = ProcessInfo.processInfo.environment["TORTURE_FIXTURE_BASE"] else {
            throw XCTSkip("Run scripts/test.sh for loopback HTTP integration tests.")
        }
        var config = Configuration()
        config.jackett = base + path; config.apiKey = "fixture-key"
        config.torrServer = base; config.username = "fixture"; config.password = "fixture-only"
        return Backend(config: config, http: HTTPClient())
    }
    func testSearchMagnetAndUpload() async throws {
        let b = try backend(); defer { b.http.close() }
        let results = try await b.search("fixture")
        XCTAssertEqual(results.count, 2)
        let magnet = try await b.prepare(results[0])
        XCTAssertEqual(magnet.videos.first?.id, 3)
        let upload = try await b.prepare(results[1])
        XCTAssertEqual(upload.videos.count, 2)
        let poll = try await b.get(hash: upload.checkedHash())
        XCTAssertEqual(poll.videos.first?.id, 3)
    }
    func testWatchPreflightsNewExistingAndUnavailableEntries() async throws {
        for (path, expected) in [("new", WatchEntry.Retention.unownedNew), ("existing", .preexisting),
                                 ("bad-list", .unknown), ("unavailable-list", .unknown)] {
            let original = try backend()
            defer { original.http.close() }
            var config = original.config
            config.torrServer += "/" + path
            let b = Backend(config: config, http: original.http)
            var release = Release()
            release.magnet = URL(string: "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567")!
            let entry = try await b.watch(release)
            XCTAssertEqual(entry.retention, expected)
            XCTAssertEqual(entry.status.videos.first?.id, 3)
            // The fixture rejects drop/rem/wipe and records every action, including failures.
            let data = try await b.http.data(URLRequest(url: URL(string: original.config.torrServer + "/audit")!))
            let audit = try JSONSerialization.jsonObject(with: data) as! [[String: String]]
            let actions = audit.filter { $0["path"] == "/\(path)/torrents" }.compactMap { $0["action"] }
            XCTAssertEqual(actions, ["list", "add"])
        }
    }
    func testWatchAddFailureAndCancellationNeverMutateRetention() async throws {
        for path in ["failed-add", "slow-add", "metadata"] {
            let original = try backend()
            defer { original.http.close() }
            var config = original.config; config.torrServer += "/" + path
            let b = Backend(config: config, http: original.http)
            var release = Release()
            release.magnet = URL(string: "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567")!
            let task = Task { try await b.watch(release) }
            if path == "slow-add" {
                try await Task.sleep(nanoseconds: 200_000_000)
                task.cancel()
            }
            do {
                let entry = try await task.value
                XCTAssertEqual(path, "metadata")
                XCTAssertTrue(entry.status.videos.isEmpty)
            } catch { XCTAssertNotEqual(path, "metadata") }
            let data = try await b.http.data(URLRequest(url: URL(string: original.config.torrServer + "/audit")!))
            let audit = try JSONSerialization.jsonObject(with: data) as! [[String: String]]
            let actions = audit.filter { $0["path"] == "/\(path)/torrents" }.compactMap { $0["action"] }
            XCTAssertEqual(actions, ["list", "add"])
        }
    }
    @MainActor func testAggregateDeliversSeparateTrackersAndKeepsPartialResults() async throws {
        let b = try backend(path: "/proxy/api/v2.0/indexers/all/results/torznab/api"); defer { b.http.close() }
        var progress: [SearchProgress] = []
        let results = try await b.search("fixture") { progress.append($0) }
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(progress.map(\.completed), [1, 2])
        XCTAssertEqual(progress.last?.total, 2)
        XCTAssertEqual(progress.last?.unavailable, 1)
        XCTAssertEqual(progress.flatMap(\.releases).map(\.id), results.map(\.id))
    }
    func testRedirectsAndErrorsAreSafe() async throws {
        for path in ["/redirect-api", "/unauthorized", "/malformed", "/oversize"] {
            let b = try backend(path: path); defer { b.http.close() }
            do { _ = try await b.search("fixture"); XCTFail("Accepted bad response") }
            catch { XCTAssertFalse(error.localizedDescription.contains("fixture-key")); XCTAssertFalse(error.localizedDescription.contains("private-server-detail")) }
        }
        let b = try backend(); defer { b.http.close() }
        var release = Release()
        release.download = URL(string: b.config.torrServer + "/redirect-torrent")!
        let result = try await b.prepare(release)
        XCTAssertEqual(result.videos.count, 2)
        release.download = URL(string: b.config.torrServer + "/cross-origin")!
        do { _ = try await b.prepare(release); XCTFail("Followed cross-origin redirect") } catch {}
    }
}
