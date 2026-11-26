import AppKit
import SwiftUI
import TortureCore
import TorturePlayer

@MainActor final class Model: ObservableObject {
    @Published var config = Configuration()
    @Published var query = ""
    @Published var releases: [Release] = []
    @Published var selection: UUID?
    @Published var status = "Configure your backends in Settings."
    @Published var busy = false
    @Published var searching = false
    @Published var error: String?
    @Published var preparedTitle = ""
    @Published var files: [TorrentFile] = []
    @Published var fileID: Int?
    @Published var playbackState = "No video loaded"
    @Published var muted = true
    @Published var position: Double = 0
    @Published var elapsed: Int64 = 0
    @Published var duration: Int64 = 0
    @Published var playing = false
    @Published var paused = false
    let videoView = NSView()
    let http = HTTPClient()
    private var task: Task<Void, Never>?
    private var player: LibVLC?
    private var hash: String?
    private var timer: Timer?
    private var operation = UUID()
    var seeking = false
    let demo = CommandLine.arguments.contains("--demo")
    var selected: Release? { releases.first { $0.id == selection } }
    var selectedFile: TorrentFile? { files.first { $0.id == fileID } }
    var canPlay: Bool { selectedFile != nil && hash != nil && !busy }

    init() {
        videoView.wantsLayer = true
        videoView.layer?.backgroundColor = NSColor.black.cgColor
        if demo {
            var release = Release()
            release.title = "Example — public-domain film · 1080p"
            release.indexer = "Local demonstration fixture"
            release.published = "Example date"
            release.size = 1_500_000_000
            release.seeders = 24
            release.description = "Demonstration data only. Search results will show the description supplied by your own Torznab feed. No page scraping or metadata service is used."
            release.metadata = ["year": "Example", "category": "2000"]
            releases = [release]; selection = release.id
            status = "Demo · no backends contacted · no settings read"
        } else {
            do {
                config = try SettingsStore.load()
                status = config.apiKey.isEmpty ? "Add your Jackett API key in Settings." : "Ready to search"
            }
            catch { self.error = error.localizedDescription }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updatePlayer() }
        }
    }
    func save(_ value: Configuration) throws {
        guard !demo else { throw AppFailure("Settings are disabled in demonstration mode.") }
        try SettingsStore.save(value)
        cancel(); stop(); player = nil; hash = nil; files = []; fileID = nil
        releases = []; selection = nil;  preparedTitle = ""
        config = value
        status = value.apiKey.isEmpty ? "Settings saved. Add your Jackett API key to search." : "Settings saved to Keychain. Ready to search."
    }
    func cancel() {
        status = searching ? "Search stopped. \(releases.count) results kept." : "Cancelled. Torrents already added may remain on the server."
        operation = UUID(); task?.cancel(); task = nil; busy = false; searching = false
    }
    func search() {
        guard !demo, !busy, !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        busy = true; searching = true; error = nil
        releases = []; selection = nil; status = "Searching trackers…"
        let backend = Backend(config: config, http: http), q = query
        let token = UUID(); operation = token
        task = Task {
            defer { if operation == token { busy = false; searching = false } }
            var unavailable = 0
            do {
                let result = try await backend.search(q) { progress in
                    guard self.operation == token else { return }
                    self.releases.append(contentsOf: progress.releases)
                    if self.selection == nil { self.selection = self.releases.first?.id }
                    unavailable = progress.unavailable
                    self.status = "\(self.releases.count) results · \(progress.completed)/\(progress.total) trackers finished"
                }
                try Task.checkCancellation()
                releases = result
                if selection == nil { selection = result.first?.id }
                let summary = result.isEmpty ? "No results" : "\(result.count) results"
                status = unavailable == 0 ? summary : "\(summary) · \(unavailable) trackers unavailable"
            } catch { if !Task.isCancelled { status = error.localizedDescription } }
        }
    }
    func prepare(_ release: Release) {
        guard (!busy || searching), !demo else { return }
        if searching { cancel() }
        do {
            try config.validate()
            if player == nil { player = try LibVLC(appPath: config.vlcApp); player?.attach(videoView) }
        } catch { self.error = error.localizedDescription; return }
        stop(); files = []; fileID = nil; hash = nil
        busy = true; error = nil; status = "Asking TorrServer for video files…"
        let backend = Backend(config: config, http: http)
        let token = UUID(); operation = token
        task = Task {
            defer { if operation == token { busy = false } }
            do {
                var result = try await backend.prepare(release)
                let infohash = try result.checkedHash()
                // Magnets often return before metadata arrives. Poll up to 60 seconds.
                for _ in 0..<30 {
                    try Task.checkCancellation()
                    if !(result.file_stats ?? []).isEmpty { break }
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    result = try await backend.get(hash: infohash)
                }
                try Task.checkCancellation()
                guard !(result.file_stats ?? []).isEmpty else { throw AppFailure("Torrent metadata is still unavailable after 60 seconds. Check peers on TorrServer and try again.") }
                guard !result.videos.isEmpty else { throw AppFailure("No supported video filenames were returned. Archives and disc images are not playable in this MVP.") }
                files = result.videos; fileID = result.videos.first?.id; hash = infohash
                preparedTitle = release.title
                status = "\(files.count) video file(s) · largest selected · press Play"
            } catch { if !Task.isCancelled { self.error = error.localizedDescription; status = "Could not prepare video" } }
        }
    }
    func openMagnet(_ text: String) throws {
        guard let magnet = SafeURL.magnet(text) else { throw AppFailure("Paste a magnet URI containing a BitTorrent infohash.") }
        var release = Release()
        release.title = "Manually opened magnet"
        release.magnet = magnet
        prepare(release)
    }
    func play() {
        guard let file = selectedFile, let hash else { return }
        do {
            let url = try Backend(config: config, http: http).streamURL(hash: hash, file: file)
            try player?.play(url: url, username: config.username, password: config.password)
            muted = true; playing = true; paused = false; playbackState = "Opening stream…"
        } catch { self.error = error.localizedDescription }
    }
    func togglePause() { paused.toggle(); player?.pause(paused) }
    func toggleMute() { muted.toggle(); player?.mute(muted) }
    func seek() { player?.seek(Float(position)) }
    func stop() { player?.stop(); playing = false; paused = false; playbackState = "Stopped"; position = 0; elapsed = 0 }
    func shutdown() { task?.cancel(); timer?.invalidate(); stop(); http.close() }
    private func updatePlayer() {
        guard playing, let player else { return }
        let states = ["Idle", "Opening stream…", "Buffering…", "Playing", "Paused", "Stopped", "Finished", "Playback failed — check TorrServer and the selected video"]
        playbackState = states[min(7, max(0, player.state))]
        elapsed = max(0, player.time); duration = max(0, player.duration)
        if !seeking { position = Double(player.position) }
        if [5, 6, 7].contains(player.state) { playing = false; paused = false }
    }
    static func time(_ ms: Int64) -> String { String(format: "%d:%02d", ms / 60000, (ms / 1000) % 60) }
}
