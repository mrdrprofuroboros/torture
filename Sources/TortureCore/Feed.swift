import Foundation

/// Feed HTML is never rendered. Extract a small text/image subset, then use native Text/Image.
public enum FeedText {
    private static func replace(_ text: String, _ pattern: String, _ value: String) -> String {
        text.replacingOccurrences(of: pattern, with: value, options: .regularExpression)
    }
    public static func plain(_ html: String) -> String {
        var s = replace(html, "(?is)<(script|style|iframe)\\b[^>]*>.*?</\\1\\s*>", "")
        s = replace(s, "(?i)<(?:br\\s*/?|/p|/div|/li)>", "\n")
        s = replace(s, "(?s)<[^>]*>", "")
        for (entity, value) in [("&nbsp;", " "), ("&quot;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: entity, with: value)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    public static func images(_ html: String) -> [URL] {
        guard let re = try? NSRegularExpression(pattern: "(?is)<img\\b[^>]*?\\bsrc\\s*=\\s*([\"'])(.*?)\\1") else { return [] }
        let ns = html as NSString
        return re.matches(in: html, range: NSRange(location: 0, length: ns.length)).compactMap {
            SafeURL.web(ns.substring(with: $0.range(at: 2)).replacingOccurrences(of: "&amp;", with: "&"))
        }
    }
}

public final class TorznabParser: NSObject, XMLParserDelegate {
    private var releases: [Release] = []
    private var current: Release?
    private var stack: [String] = []
    private var texts: [String] = []
    private var apiError = false
    private var sawRSS = false
    private var guidIsPermalink = true
    private var sawIndexers = false
    private var configuredIndexers: [String] = []

    static func indexers(_ data: Data) throws -> [String] {
        let delegate = TorznabParser()
        try delegate.read(data)
        guard delegate.sawIndexers else { throw AppFailure("The backend did not return a Jackett indexer list.") }
        return delegate.configuredIndexers
    }

    public static func parse(_ data: Data) throws -> [Release] {
        let delegate = TorznabParser()
        try delegate.read(data)
        guard delegate.sawRSS else { throw AppFailure("The backend did not return a valid RSS/Torznab feed.") }
        return delegate.releases
    }
    private func read(_ data: Data) throws {
        guard data.count <= 8 * 1024 * 1024 else { throw AppFailure("Feed exceeds the 8 MiB limit.") }
        // Accept UTF-8 only; NUL/UTF-16 input must not bypass declaration checks.
        guard let source = String(data: data, encoding: .utf8), !source.isEmpty,
              !source.contains("\u{0000}"), source.range(of: "<!DOCTYPE|<!ENTITY", options: [.regularExpression, .caseInsensitive]) == nil else {
            throw AppFailure("Unsupported feed encoding or unsafe XML declarations.")
        }
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard parser.parse() else { throw AppFailure("The backend returned invalid XML.") }
        guard !apiError else { throw AppFailure("Torznab rejected the request. Check the API key and indexer in Settings.") }
    }
    public func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        let name = element.components(separatedBy: ":").last!.lowercased()
        guard stack.count < 64, releases.count < 1000 else { parser.abortParsing(); return }
        stack.append(name); texts.append("")
        if stack.count == 1 {
            sawRSS = name == "rss"
            sawIndexers = name == "indexers"
        }
        if sawIndexers, stack == ["indexers", "indexer"], a["configured"] == "true",
           let id = a["id"], id.lowercased() != "all", configuredIndexers.count < 100,
           id.range(of: "^[a-zA-Z0-9][a-zA-Z0-9_-]{0,79}\\z", options: .regularExpression) != nil,
           !configuredIndexers.contains(id) { configuredIndexers.append(id) }
        if name == "error" { apiError = true }
        if name == "item" { current = Release(); guidIsPermalink = true }
        guard current != nil else { return }
        if name == "guid" { guidIsPermalink = a["isPermaLink"]?.lowercased() != "false" }
        if name == "attr", let key = a["name"]?.lowercased(), let value = a["value"] {
            switch key {
            case "seeders": current?.seeders = Int(value)
            case "peers": current?.peers = Int(value)
            case "size": current?.size = Int64(value)
            case "magneturl": current?.magnet = SafeURL.magnet(value)
            case "coverurl", "poster", "screenshot": addImage(value)
            case "year", "genre", "language", "subs", "category", "imdbid", "tmdbid", "minimumratio", "minimumseedtime", "downloadvolumefactor", "uploadvolumefactor":
                let combined = [current?.metadata[key], value].compactMap { $0 }.joined(separator: ", ")
                current?.metadata[key] = combined
            default: break
            }
        }
        if name == "enclosure", let value = a["url"] {
            if a["type"]?.hasPrefix("image/") == true { addImage(value) }
            else if a["type"] == "application/x-bittorrent" || a["type"] == "application/x-torrent" {
                current?.download = SafeURL.web(value)
                if let magnet = SafeURL.magnet(value) { current?.magnet = magnet }
                if current?.size == nil { current?.size = a["length"].flatMap(Int64.init) }
            }
        }
        if element.lowercased().hasPrefix("media:"), ["thumbnail", "content"].contains(name),
           name == "thumbnail" || a["medium"] == "image" || a["type"]?.hasPrefix("image/") == true,
           let url = a["url"] { addImage(url) }
    }
    private func addImage(_ value: String) {
        if let url = SafeURL.web(value), current?.images.contains(url) == false, (current?.images.count ?? 0) < 12 { current?.images.append(url) }
    }
    public func parser(_ parser: XMLParser, foundCharacters string: String) {
        if !texts.isEmpty { texts[texts.count - 1] += string }
    }
    public func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let text = String(data: CDATABlock, encoding: .utf8) { self.parser(parser, foundCharacters: text) }
    }
    public func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        guard !stack.isEmpty else { parser.abortParsing(); return }
        let name = stack.removeLast()
        let raw = texts.removeLast()
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if current != nil {
            switch name {
            case "title": if !text.isEmpty { current?.title = FeedText.plain(text) }
            case "jackettindexer": current?.indexer = text
            case "pubdate": current?.published = text
            case "size": current?.size = Int64(text)
            case "description", "encoded":
                if !text.isEmpty {
                    current?.description = FeedText.plain(text)
                    FeedText.images(text).forEach { addImage($0.absoluteString) }
                }
            case "guid": if guidIsPermalink { current?.original = SafeURL.web(text) }
            case "comments": current?.comments = SafeURL.web(text)
            case "link":
                if current?.download == nil { current?.download = SafeURL.web(text) }
                if let magnet = SafeURL.magnet(text) { current?.magnet = magnet }
            case "item":
                if var release = current {
                    if release.original == nil { release.original = release.comments }
                    releases.append(release)
                }
                current = nil
            default: break
            }
        }
        // Preserve textual children of descriptions without interpreting their markup.
        if !texts.isEmpty, stack.contains("description") || stack.contains("encoded") { texts[texts.count - 1] += raw }
    }
}
