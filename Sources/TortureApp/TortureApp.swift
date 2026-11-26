import SwiftUI
import AppKit
import ImageIO
import TortureCore
import TorturePlayer

@main enum Launcher {
    static func main() {
        if CommandLine.arguments == [CommandLine.arguments[0], "--configure-stdin"] {
            exit(SettingsStore.importFromStdin())
        }
        if CommandLine.arguments.dropFirst().first == "--ui-smoke" {
            exit(UISmoke.run())
        }
        TortureApp.main()
    }
}

struct TortureApp: App {
    @StateObject private var model = Model()
    var body: some Scene {
        Window("Torture", id: "main") {
            MainView(model: model)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in model.shutdown() }
        }
        .defaultSize(width: 1120, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Playback") {
                Button(model.paused ? "Resume" : "Pause") { model.togglePause() }
                    .keyboardShortcut("p", modifiers: [.command]).disabled(!model.playing)
                Button("Stop") { model.stop() }.disabled(!model.playing && !model.opening)
                Button("Toggle video fullscreen") { model.toggleFullscreen() }
                    .keyboardShortcut("f", modifiers: [.control, .command])
            }
        }
    }
}

struct VideoSurface: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct MainView: View {
    @ObservedObject var model: Model
    @State private var settings = false
    @State private var magnetSheet = false
    @State private var magnet = ""
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search your indexer", text: $model.query).onSubmit { model.search() }
                Button("Search") { model.search() }.keyboardShortcut(.return).disabled(model.busy || model.demo || model.query.isEmpty)
                Button("Open magnet…") { magnetSheet = true }.disabled(model.busy || model.demo)
                Button("Settings…") { settings = true }
            }.padding().frame(height: model.fullscreen ? 0 : nil).clipped()
                .disabled(model.fullscreen).accessibilityHidden(model.fullscreen)
            Divider().opacity(model.fullscreen ? 0 : 1)
            HSplitView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(model.releases.count) releases").font(.caption).foregroundStyle(.secondary).padding(12)
                    List(selection: $model.selection) {
                        ForEach(model.releases) { release in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(release.title).font(.headline).lineLimit(3)
                                Text("\(release.seedLabel) · \(release.sizeLabel)").font(.caption).monospacedDigit()
                                Text(release.indexer).font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical, 5).tag(release.id)
                        }
                    }.listStyle(.sidebar)
                }.frame(minWidth: model.fullscreen ? 0 : 260, idealWidth: model.fullscreen ? 0 : 310, maxWidth: model.fullscreen ? 0 : 420)
                    .clipped().disabled(model.fullscreen).accessibilityHidden(model.fullscreen)
                VStack(alignment: .leading, spacing: model.fullscreen ? 0 : 12) {
                    ScrollView {
                        if let release = model.selected {
                            ReleaseView(release: release, http: model.http) { model.watch(release) }
                                .disabled(model.busy && !model.searching).id(release.id)
                        } else {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Search, choose a release, then Watch.").font(.title2)
                                Text("Connect your own Torznab endpoint and TorrServer in Settings. All BitTorrent traffic stays on that server.")
                                Text("Only play content you are authorized to access. Watching a release starts peer activity on TorrServer.").foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 16)
                        }
                    }.frame(minHeight: model.fullscreen ? 0 : 160, maxHeight: model.fullscreen ? 0 : 280)
                        .clipped().disabled(model.fullscreen).accessibilityHidden(model.fullscreen)
                    if !model.fullscreen {
                        if !model.videoTitle.isEmpty && model.videoTitle != model.selected?.title {
                            Text(model.videoTitle).font(.headline).lineLimit(1).help(model.videoTitle)
                        }
                    }
                    VideoSurface(view: model.videoView)
                        .frame(maxWidth: .infinity, minHeight: 180, maxHeight: .infinity)
                        .accessibilityLabel("Video. Space to pause, arrows to seek, M to mute, F for fullscreen, Escape to exit fullscreen.")
                    MediaToolbar(model: model)
                }.padding(model.fullscreen ? 0 : 16).frame(minWidth: model.fullscreen ? 0 : 620)
            }

            Divider()
            HStack {
                Text(model.status).font(.caption).lineLimit(2)
                Spacer()
                if model.busy { Button(model.searching ? "Stop search" : "Cancel") { model.cancel() }.controlSize(.small) }
                Text("Sound starts muted").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal).frame(height: model.fullscreen ? 0 : 38).clipped().accessibilityHidden(model.fullscreen)
        }
        .frame(minWidth: model.fullscreen ? 0 : 1000, minHeight: model.fullscreen ? 0 : 760)
        .sheet(isPresented: $settings) { SettingsView(model: model) }
        .sheet(isPresented: $magnetSheet) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Open a magnet").font(.title2)
                Text("TorrServer will join its swarm. Use only content you have permission to access.")
                TextField("magnet:?xt=urn:btih:…", text: $magnet)
                HStack { Button("Cancel") { magnetSheet = false }; Spacer(); Button("Watch") {
                    do { try model.openMagnet(magnet); magnet = ""; magnetSheet = false }
                    catch { model.error = error.localizedDescription; magnetSheet = false }
                }.keyboardShortcut(.defaultAction) }
            }.padding(24).frame(width: 550)
        }
        .alert("Torture", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
            if let window = note.object as? NSWindow, window === model.videoView.window {
                model.fullscreen = true
                window.makeFirstResponder(model.videoView)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            if let window = note.object as? NSWindow, window === model.videoView.window { model.fullscreen = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let window = note.object as? NSWindow, window === model.videoView.window {
                model.cancel(); model.stop()
            }
        }
        .onExitCommand { model.exitFullscreen() }
        .onAppear {
            // Capture only this app's own content, never the desktop. Explicit development mode.
            if model.demo, let i = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > i + 1 {
                let path = CommandLine.arguments[i + 1]
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    guard let view = NSApp.windows.first(where: { $0.title == "Torture" })?.contentView,
                          let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                    NSApp.terminate(nil)
                }
            }
        }
    }
}

struct MediaButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Label(title, systemImage: symbol).labelStyle(.iconOnly).frame(width: 20, height: 20) }
            .buttonStyle(.borderless).help(title).accessibilityLabel(title)
    }
}

struct MediaToolbar: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(Model.time(model.elapsed)).frame(minWidth: 40, alignment: .trailing)
                Slider(value: $model.position, in: 0...1, onEditingChanged: { editing in
                    model.seeking = editing
                    if !editing { model.seek() }
                }).disabled(!model.playing || model.duration == 0)
                    .accessibilityLabel("Playback position").help("Seek")
                Text(model.duration == 0 ? "--:--" : Model.time(model.duration)).frame(minWidth: 40, alignment: .leading)
            }.font(.caption).monospacedDigit()
            HStack(spacing: 12) {
                MediaButton(title: model.paused ? "Resume (Space)" : "Pause (Space)", symbol: model.paused ? "play.fill" : "pause.fill", action: model.togglePause)
                    .disabled(!model.playing)
                MediaButton(title: "Stop", symbol: "stop.fill", action: model.stop).disabled(!model.playing && !model.opening)
                Text(model.playbackState).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    MediaButton(title: model.muted ? "Unmute (M)" : "Mute (M)", symbol: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", action: model.toggleMute)
                    Slider(value: $model.volume, in: 0...100).frame(width: 64)
                        .onChange(of: model.volume) { _ in model.changeVolume() }
                        .accessibilityLabel("Volume").help("Volume. Use Unmute to enable sound.")
                }.disabled(!model.playing)
                trackMenu("Audio track", symbol: "waveform", tracks: model.audioTracks,
                          selection: Binding(get: { model.audioTrack }, set: { model.selectAudio($0) }))
                trackMenu("Subtitles", symbol: "captions.bubble", tracks: model.subtitles,
                          selection: Binding(get: { model.subtitle }, set: { model.selectSubtitle($0) }))
                MediaButton(title: "Save video frame…", symbol: "camera", action: model.snapshot).disabled(!model.playing)
                MediaButton(title: model.fullscreen ? "Exit fullscreen (Esc)" : "Video fullscreen (F)",
                            symbol: model.fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", action: model.toggleFullscreen)
            }
        }.controlSize(.small).padding(.horizontal, 12).padding(.vertical, 10)
            .background(.bar)
    }
    private func trackMenu(_ title: String, symbol: String, tracks: [MediaTrack], selection: Binding<Int32>) -> some View {
        Menu {
            Picker(title, selection: selection) {
                ForEach(tracks) { track in Text(track.name).tag(track.id) }
            }
        } label: { Label(title, systemImage: symbol).labelStyle(.iconOnly) }
            .menuStyle(.borderlessButton).fixedSize().disabled(!model.playing)
            .help(title).accessibilityLabel(title)
    }
}

struct ReleaseView: View {
    let release: Release
    let http: HTTPClient
    let watch: () -> Void
    @State private var showImages = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(release.title).font(.title2).textSelection(.enabled)
            Text("\(release.seedLabel) · \(release.sizeLabel) · \(release.peers.map { "\($0) peers" } ?? "Peers unknown")")
                .font(.headline)
            Text("\(release.indexer) · \(release.published)").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(action: watch) { Label("Watch", systemImage: "play.fill") }.buttonStyle(.borderedProminent)
                    .disabled(release.magnet == nil && release.download == nil)
                if let original = release.original { Link("Original release ↗", destination: original) }
                if let comments = release.comments { Link("Comments / details ↗", destination: comments) }
            }
            Text("Watch starts the largest video, muted. TorrServer handles peer traffic and cache expiry; nothing is saved to its library.")
                .font(.caption).foregroundStyle(.secondary)
            if release.original == nil && release.comments == nil {
                Text("No original-page or comments link in this feed.").font(.caption)
            }
            if release.metadata.isEmpty { Text("No additional release metadata in this feed.").foregroundStyle(.secondary) }
            else {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 5) {
                    ForEach(release.metadata.keys.sorted(), id: \.self) { key in
                        GridRow { Text(key).foregroundStyle(.secondary); Text(release.metadata[key] ?? "") }
                    }
                }.font(.caption).textSelection(.enabled)
            }
            Text(release.description.isEmpty ? "No description in this feed. Open the original page for details." : release.description)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            if release.images.isEmpty { Text("No poster or screenshots in this feed.").foregroundStyle(.secondary) }
            else if !showImages {
                Button("Load \(release.images.count) feed image(s)") { showImages = true }
                Text("Contacts the image hosts directly, without your backend credentials or browser cookies.").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(release.images, id: \.self) { url in FeedImage(url: url, http: http) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8)
    }
}

struct FeedImage: View {
    let url: URL
    let http: HTTPClient
    @State private var image: NSImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 320).accessibilityLabel("Image supplied by release feed") }
            else { Text(failed ? "Feed image unavailable (redirects and login pages are not followed)." : "Loading feed image…").font(.caption) }
        }.task {
            do {
                let data = try await http.data(URLRequest(url: url), limit: 5 * 1024 * 1024)
                // ImageIO only; reject huge pixel dimensions before allocating decoded image storage.
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let width = properties[kCGImagePropertyPixelWidth] as? Int,
                      let height = properties[kCGImagePropertyPixelHeight] as? Int,
                      width > 0, height > 0, width <= 8192, height <= 8192,
                      let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1600] as CFDictionary) else { failed = true; return }
                image = NSImage(cgImage: cg, size: .zero)
            } catch { failed = true }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: Model
    @Environment(\.dismiss) private var dismiss
    @State private var value = Configuration()
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Your backends").font(.title2)
            Form {
                TextField("Torznab API endpoint", text: $value.jackett)
                SecureField("Torznab API key", text: $value.apiKey)
                TextField("TorrServer base URL", text: $value.torrServer)
                TextField("TorrServer user (optional)", text: $value.username)
                SecureField("TorrServer password", text: $value.password)
                TextField("Installed VLC.app path", text: $value.vlcApp)
            }
            Text("Paste Jackett’s complete Torznab API path, ending in /api, without ?apikey=… . Use the separate key field. TorrServer accepts a base URL, including a reverse-proxy prefix if needed.").font(.caption)
            Text("All settings are saved only in your macOS Keychain. HTTP is unencrypted: use HTTPS or a trusted local/VPN network. Use only trusted backends and a current VLC 3.x installation.").font(.caption)
            Text("Watch does not save torrents to the server library. Stop releases this player; shared server entries are never deleted. TorrServer controls cache expiry, including after a crash or lost connection. Restart Torture after changing VLC installation.").font(.caption)
            if let error { Text(error).foregroundStyle(.red) }
            HStack { Button("Cancel") { dismiss() }; Spacer(); Button("Save to Keychain") {
                do { try model.save(value); dismiss() } catch { self.error = error.localizedDescription }
            }.keyboardShortcut(.defaultAction).disabled(model.demo) }
        }.padding(24).frame(width: 640).onAppear { value = model.config }
    }
}
