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
    @Published var videoTitle = ""
    @Published var playbackState = "No video loaded"
    @Published var muted = true
    @Published var position: Double = 0
    @Published var elapsed: Int64 = 0
    @Published var duration: Int64 = 0
    @Published var playing = false
    @Published var paused = false
    @Published var volume: Double = 100
    @Published var audioTracks: [MediaTrack] = []
    @Published var subtitles: [MediaTrack] = []
    @Published var audioTrack: Int32 = -1
    @Published var subtitle: Int32 = -1
    @Published var fullscreen = false
    @Published var opening = false
    let videoView = VideoView()
    private var retentionNote = "Server expiry handles any unsaved stream."
    let http = HTTPClient()
    private var task: Task<Void, Never>?
    private var player: LibVLC?
    private var timer: Timer?
    private var operation = UUID()
    var seeking = false
    let demo = CommandLine.arguments.contains("--demo")
    private let silentTest: Bool
    var selected: Release? { releases.first { $0.id == selection } }

    init(configuration: Configuration? = nil, silentTest: Bool = false) {
        self.silentTest = silentTest
        videoView.fullscreenAction = { [weak self] in self?.toggleFullscreen() }
        videoView.keyAction = { [weak self] key in self?.videoKey(key) ?? false }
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
        } else if let configuration {
            config = configuration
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
        cancel(); stop()
        releases = []; selection = nil;  videoTitle = ""
        config = value
        status = value.apiKey.isEmpty ? "Settings saved. Add your Jackett API key to search." : "Settings saved to Keychain. Ready to search."
    }
    func cancel() {
        if !searching { stop(); return }
        status = "Search stopped. \(releases.count) results kept."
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
    func watch(_ release: Release) {
        guard (!busy || searching), !demo else { return }
        if searching { cancel() }
        stop()
        do {
            try config.validate()
            let newPlayer = try LibVLC(appPath: config.vlcApp, silentTest: silentTest)
            newPlayer.attach(videoView)
            player = newPlayer
        } catch { self.error = error.localizedDescription; return }
        busy = true; opening = true; error = nil
        videoTitle = release.title
        playbackState = "Finding video…"; status = "Opening the largest video…"
        retentionNote = "Server expiry handles any unsaved stream."
        let backend = Backend(config: config, http: http)
        let token = UUID(); operation = token
        task = Task {
            defer { if operation == token { busy = false; opening = false; task = nil } }
            do {
                let entry = try await backend.watch(release)
                // An old/cancelled request must never start playback in a newer Watch.
                try Task.checkCancellation()
                guard operation == token else { return }
                retentionNote = entry.retention.note
                var result = entry.status
                let infohash = try result.checkedHash()
                for _ in 0..<30 {
                    try Task.checkCancellation()
                    if !(result.file_stats ?? []).isEmpty { break }
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    result = try await backend.get(hash: infohash)
                }
                try Task.checkCancellation()
                guard operation == token else { return }
                guard !(result.file_stats ?? []).isEmpty else { throw AppFailure("Torrent metadata is still unavailable after 60 seconds. Check peers on TorrServer and try again.") }
                guard let file = result.videos.first else { throw AppFailure("No playable video was returned. Archives and disc images are not supported.") }
                let url = try backend.streamURL(hash: infohash, file: file)
                try player?.play(url: url, username: config.username, password: config.password)
                player?.volume(volume)
                muted = true; playing = true; paused = false; playbackState = "Opening stream…"
                status = retentionNote
                videoView.window?.makeFirstResponder(videoView)
            } catch {
                guard operation == token else { return }
                player?.stop(); player = nil
                playing = false; paused = false
                playbackState = "Could not open video"
                if !Task.isCancelled { self.error = error.localizedDescription }
                status = retentionNote
            }
        }
    }
    func openMagnet(_ text: String) throws {
        guard let magnet = SafeURL.magnet(text) else { throw AppFailure("Paste a magnet URI containing a BitTorrent infohash.") }
        var release = Release()
        release.title = "Manually opened magnet"
        release.magnet = magnet
        watch(release)
    }
    func togglePause() {
        guard playing else { return }
        paused.toggle(); player?.pause(paused)
    }
    func toggleMute() {
        guard playing else { return }
        muted.toggle(); player?.mute(muted)
    }
    func changeVolume() { player?.volume(volume) } // Volume never silently unmutes.
    func selectAudio(_ id: Int32) {
        if player?.selectAudio(id) == true { audioTrack = id }
        else { error = "This audio track is unavailable." }
    }
    func selectSubtitle(_ id: Int32) {
        if player?.selectSubtitle(id) == true { subtitle = id }
        else { error = "This subtitle track is unavailable." }
    }
    func seek() { player?.seek(Float(position)) }
    func stop() {
        if opening {
            operation = UUID(); task?.cancel(); task = nil; busy = false; opening = false
        }
        player?.stop(); player = nil
        playing = false; paused = false; playbackState = "Stopped"
        position = 0; elapsed = 0; duration = 0; muted = true
        audioTracks = []; subtitles = []; audioTrack = -1; subtitle = -1
        if !videoTitle.isEmpty { status = retentionNote }
    }
    func shutdown() { operation = UUID(); task?.cancel(); timer?.invalidate(); stop(); http.close() }
    func toggleFullscreen() {
        guard let window = videoView.window else { return }
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.toggleFullScreen(nil)
    }
    func exitFullscreen() {
        if videoView.window?.styleMask.contains(.fullScreen) == true { toggleFullscreen() }
    }
    private func videoKey(_ key: UInt16) -> Bool {
        switch key {
        case 53: if fullscreen { exitFullscreen(); return true }; return false
        case 3: toggleFullscreen() // F
        case 49: togglePause() // Space, only while video has focus.
        case 46: toggleMute() // M
        case 123, 124:
            guard playing, duration > 0 else { return false }
            position = min(1, max(0, position + (key == 123 ? -1 : 1) * 10000 / Double(duration)))
            seek()
        default: return false
        }
        return true
    }
    func snapshot() {
        guard playing, let player, player.videoOutputs > 0 else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Snapshot.png"
        panel.title = "Save video frame"
        guard let window = videoView.window else { return }
        panel.beginSheetModal(for: window) { [weak self, weak player] response in
            guard response == .OK, let url = panel.url, let player else { return }
            if !player.snapshot(to: url.path) { self?.error = "Could not save the video frame." }
        }
    }
    private func updatePlayer() {
        guard playing, let player else { return }
        let state = player.state
        let states = ["Idle", "Opening stream…", "Buffering…", "Playing", "Paused", "Stopped", "Finished", "Playback failed"]
        playbackState = states[min(7, max(0, state))]
        elapsed = max(0, player.time); duration = max(0, player.duration)
        if !seeking { position = min(1, Double(player.position)) }
        audioTracks = player.audioTracks; subtitles = player.subtitles
        audioTrack = player.audioTrack; subtitle = player.subtitle
        if [5, 6, 7].contains(state) {
            let finalState = playbackState
            stop() // Also release the HTTP reader on natural end or decoder failure.
            playbackState = finalState
            if state == 7 { error = "Playback failed. Check TorrServer and try Watch again." }
        }
    }
    static func time(_ ms: Int64) -> String {
        let seconds = max(0, ms) / 1000
        if seconds >= 3600 { return String(format: "%lld:%02lld:%02lld", seconds / 3600, seconds / 60 % 60, seconds % 60) }
        return String(format: "%lld:%02lld", seconds / 60, seconds % 60)
    }
}
