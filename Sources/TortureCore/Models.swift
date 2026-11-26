import Foundation

public struct AppFailure: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum SafeURL {
    public static func web(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        return url
    }
    public static func endpoint(_ text: String) throws -> URL {
        guard let url = web(text), url.query == nil, url.fragment == nil else {
            throw AppFailure("Enter an HTTP(S) backend URL without credentials, query or fragment. Put secrets in their separate fields.")
        }
        return url
    }
    public static func magnet(_ text: String) -> URL? {
        guard let c = URLComponents(string: text), c.scheme?.lowercased() == "magnet",
              c.queryItems?.contains(where: { $0.name == "xt" && ($0.value?.hasPrefix("urn:btih:") == true || $0.value?.hasPrefix("urn:btmh:") == true) }) == true else { return nil }
        return c.url
    }
    public static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        func port(_ u: URL) -> Int { u.port ?? (u.scheme?.lowercased() == "https" ? 443 : 80) }
        return a.scheme?.lowercased() == b.scheme?.lowercased() && a.host?.lowercased() == b.host?.lowercased() && port(a) == port(b)
    }
}

public struct Configuration: Codable, Equatable {
    public var jackett = "http://127.0.0.1:9117/api/v2.0/indexers/all/results/torznab/api"
    public var apiKey = ""
    public var torrServer = "http://127.0.0.1:8090"
    public var username = ""
    public var password = ""
    public var vlcApp = "/Applications/VLC.app"
    public init() {}
    public func validate() throws {
        _ = try SafeURL.endpoint(jackett)
        _ = try SafeURL.endpoint(torrServer)
        guard !username.contains(":"), !username.contains("\n"), !password.contains("\n") else {
            throw AppFailure("The server username cannot contain a colon; credentials cannot contain newlines.")
        }
        guard !vlcApp.isEmpty else { throw AppFailure("Choose the installed VLC.app path.") }
    }
}

public struct Release: Identifiable, Hashable {
    public let id = UUID()
    public var title = "Untitled release"
    public var indexer = "Unknown indexer"
    public var published = "Unknown date"
    public var size: Int64?
    public var seeders: Int?
    public var peers: Int?
    public var description = ""
    public var download: URL?
    public var magnet: URL?
    public var original: URL?
    public var comments: URL?
    public var images: [URL] = []
    public var metadata: [String: String] = [:]
    public init() {}
    public var sizeLabel: String { size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "Size unknown" }
    public var seedLabel: String { seeders.map { "\($0) seeders" } ?? "Seeders unknown" }
}

public struct TorrentFile: Decodable, Identifiable, Hashable {
    public let id: Int
    public let path: String
    public let length: Int64
    public var isVideo: Bool {
        ["mkv", "mp4", "m4v", "avi", "mov", "webm", "ts", "m2ts", "mpg", "mpeg", "ogv", "wmv", "vob"].contains((path as NSString).pathExtension.lowercased())
    }
    public var sizeLabel: String { ByteCountFormatter.string(fromByteCount: length, countStyle: .file) }
}
public struct TorrentStatus: Decodable {
    public let hash: String?
    public let file_stats: [TorrentFile]?
    public var videos: [TorrentFile] { (file_stats ?? []).filter { $0.id > 0 && $0.isVideo }.sorted { $0.length > $1.length } }
    public func checkedHash() throws -> String {
        guard let hash, hash.range(of: "^[a-fA-F0-9]{40}$", options: .regularExpression) != nil else {
            throw AppFailure("TorrServer did not return a supported v1 infohash.")
        }
        return hash
    }
}

/// No retention state grants permission to drop a shared TorrServer torrent.
public struct WatchEntry {
    public enum Retention: Equatable {
        case preexisting, unownedNew, unknown
        public var note: String {
            switch self {
            case .preexisting: return "Existing server entry kept."
            case .unownedNew: return "Not saved. Server expiry handles the shared cache."
            case .unknown: return "Server ownership unknown. Retention is left to TorrServer."
            }
        }
    }
    public let status: TorrentStatus
    public let retention: Retention
    public init(status: TorrentStatus, before: Set<String>?) throws {
        self.status = status
        let hash = try status.checkedHash().lowercased()
        retention = before.map { $0.contains(hash) ? .preexisting : .unownedNew } ?? .unknown
    }
}
