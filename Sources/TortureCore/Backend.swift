import Foundation

/// No cookies, disk cache, automatic redirects, or raw request/error logging.
public final class HTTPClient: NSObject, URLSessionTaskDelegate {
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 90
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()
    public override init() { super.init() }
    public func close() { session.invalidateAndCancel() }
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    public func response(_ request: URLRequest, limit: Int = 8 * 1024 * 1024) async throws -> (Data, HTTPURLResponse) {
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw AppFailure("The backend did not return HTTP.") }
            guard response.expectedContentLength <= limit else { throw AppFailure("Response exceeds the download limit.") }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else { throw AppFailure("Response exceeds the download limit.") }
                data.append(byte)
            }
            try Task.checkCancellation()
            return (data, http)
        } catch is CancellationError { throw CancellationError() }
        catch let error as AppFailure { throw error }
        catch { throw AppFailure("Network request failed. Check the backend address, TLS certificate and connectivity.") }
    }
    public func data(_ request: URLRequest, limit: Int = 8 * 1024 * 1024) async throws -> Data {
        let (data, response) = try await response(request, limit: limit)
        guard (200...299).contains(response.statusCode) else {
            throw AppFailure("Backend returned HTTP \(response.statusCode). Check its address and credentials. Redirects are not followed for API requests.")
        }
        return data
    }
}

public struct Backend {
    public let config: Configuration
    public let http: HTTPClient
    public init(config: Configuration, http: HTTPClient) { self.config = config; self.http = http }

    public func searchRequest(_ query: String) throws -> URLRequest {
        guard !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AppFailure("Add your Jackett API key in Settings before searching.")
        }
        var c = URLComponents(url: try SafeURL.endpoint(config.jackett), resolvingAgainstBaseURL: false)!
        c.queryItems = [.init(name: "t", value: "search"), .init(name: "q", value: query),
                        .init(name: "apikey", value: config.apiKey), .init(name: "limit", value: "100")]
        var request = URLRequest(url: c.url!)
        request.setValue("application/rss+xml, application/xml", forHTTPHeaderField: "Accept")
        return request
    }
    public func search(_ query: String) async throws -> [Release] {
        try TorznabParser.parse(await http.data(searchRequest(query)))
    }
    public func serverRequest(path: String, json: [String: Any]? = nil) throws -> URLRequest {
        let base = try SafeURL.endpoint(config.torrServer)
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = "POST"
        if !config.username.isEmpty {
            let credentials = Data("\(config.username):\(config.password)".utf8).base64EncodedString()
            request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        }
        if let json {
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }
    private func status(_ data: Data) throws -> TorrentStatus {
        guard let value = try? JSONDecoder().decode(TorrentStatus.self, from: data) else {
            throw AppFailure("TorrServer returned an unexpected status. Check that it supports the documented Matrix API.")
        }
        _ = try value.checkedHash()
        return value
    }
    public func addMagnet(_ magnet: URL, title: String) async throws -> TorrentStatus {
        guard SafeURL.magnet(magnet.absoluteString) != nil else { throw AppFailure("Not a BitTorrent magnet URI.") }
        let request = try serverRequest(path: "torrents", json: ["action": "add", "link": magnet.absoluteString, "title": title, "save_to_db": false])
        return try status(await http.data(request))
    }
    public func uploadRequest(_ torrent: Data) throws -> URLRequest {
        guard torrent.count <= 8 * 1024 * 1024, torrent.first == 100, torrent.last == 101 else {
            throw AppFailure("The download is not a .torrent dictionary (or exceeds 8 MiB). Open the original page; login pages are not scraped.")
        }
        let boundary = "Torture-\(UUID().uuidString)"
        var request = try serverRequest(path: "torrent/upload")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"release.torrent\"\r\nContent-Type: application/x-bittorrent\r\n\r\n".utf8)
        body.append(torrent)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body
        return request
    }
    public func prepare(_ release: Release) async throws -> TorrentStatus {
        if let magnet = release.magnet { return try await addMagnet(magnet, title: release.title) }
        guard var url = release.download else { throw AppFailure("This feed supplies no usable torrent or magnet. Open the original page.") }
        // Download .torrent locally; never disclose a Jackett API URL/key to TorrServer.
        for _ in 0..<6 {
            let (data, response) = try await http.response(URLRequest(url: url))
            if (300...399).contains(response.statusCode), let location = response.value(forHTTPHeaderField: "Location") {
                if let magnet = SafeURL.magnet(location) { return try await addMagnet(magnet, title: release.title) }
                guard let next = URL(string: location, relativeTo: url)?.absoluteURL,
                      SafeURL.web(next.absoluteString) != nil,
                      SafeURL.sameOrigin(url, next) else {
                    throw AppFailure("Torrent download redirects outside its origin. Use a feed magnet or open the original page. Credentials are not forwarded.")
                }
                url = next
                continue
            }
            guard response.statusCode == 200 else { throw AppFailure("Torrent download returned HTTP \(response.statusCode). Open the original page.") }
            return try status(await http.data(uploadRequest(data)))
        }
        throw AppFailure("Too many torrent download redirects.")
    }
    public func get(hash: String) async throws -> TorrentStatus {
        try status(await http.data(serverRequest(path: "torrents", json: ["action": "get", "hash": hash])))
    }
    public func streamURL(hash: String, file: TorrentFile) throws -> URL {
        guard hash.range(of: "^[a-fA-F0-9]{40}$", options: .regularExpression) != nil, file.id > 0, file.isVideo else {
            throw AppFailure("Choose a supported video file with a valid torrent hash.")
        }
        var c = URLComponents(url: try SafeURL.endpoint(config.torrServer).appendingPathComponent("stream"), resolvingAgainstBaseURL: false)!
        c.queryItems = [.init(name: "link", value: hash), .init(name: "index", value: String(file.id)), .init(name: "play", value: "")]
        return c.url!
    }
}
