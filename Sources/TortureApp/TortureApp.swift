import SwiftUI
import AppKit
import ImageIO
import TortureCore

@main enum Launcher {
    static func main() {
        if CommandLine.arguments == [CommandLine.arguments[0], "--configure-stdin"] {
            exit(SettingsStore.importFromStdin())
        }
        TortureApp.main()
    }
}

struct TortureApp: App {
    @StateObject private var model = Model()
    var body: some Scene {
        Window("Torture", id: "main") {
            MainView(model: model)
                .frame(minWidth: 1000, minHeight: 760)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in model.shutdown() }
        }
        .defaultSize(width: 1120, height: 900)
        .commands { CommandGroup(replacing: .newItem) {} }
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
            }.padding()
            Divider()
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
                }.frame(minWidth: 260, idealWidth: 310, maxWidth: 420)
                VStack(alignment: .leading, spacing: 12) {
                    ScrollView {
                        if let release = model.selected {
                            ReleaseView(release: release, http: model.http) { model.prepare(release) }
                                .disabled(model.busy && !model.searching).id(release.id)
                        } else {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Search, choose a release, then prepare its video.").font(.title2)
                                Text("Connect your own Torznab endpoint and TorrServer in Settings. All BitTorrent traffic stays on that server.")
                                Text("Only play content you are authorized to access. Preparing a release starts peer activity on TorrServer.").foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 16)
                        }
                    }.frame(minHeight: 200)
                    Divider()
                    if !model.files.isEmpty {
                        Text(model.preparedTitle).font(.headline).lineLimit(1).help(model.preparedTitle)
                        Picker("Video", selection: $model.fileID) {
                            ForEach(model.files) { file in Text("\(file.path) · \(file.sizeLabel)").tag(Optional(file.id)) }
                        }
                        .disabled(model.busy)
                        .onChange(of: model.fileID) { _ in if model.playing { model.stop() } }
                    }
                    VideoSurface(view: model.videoView).frame(minHeight: 220, idealHeight: 290, maxHeight: 360)
                        .accessibilityLabel("Embedded libVLC video")
                    HStack {
                        Button("Play") { model.play() }.disabled(!model.canPlay)
                        Button(model.paused ? "Resume" : "Pause") { model.togglePause() }.disabled(!model.playing)
                        Button("Stop") { model.stop() }.disabled(!model.playing)
                        Spacer()
                        Text(model.playbackState).font(.caption).lineLimit(2)
                        Button(model.muted ? "Unmute" : "Mute") { model.toggleMute() }.disabled(!model.playing)
                    }
                    HStack {
                        Text(Model.time(model.elapsed)).monospacedDigit()
                        Slider(value: $model.position, in: 0...1, onEditingChanged: { editing in model.seeking = editing; if !editing { model.seek() } })
                            .disabled(!model.playing || model.duration == 0).accessibilityLabel("Playback position")
                        Text(model.duration == 0 ? "—" : Model.time(model.duration)).monospacedDigit()
                    }.font(.caption)
                }.padding().frame(minWidth: 620)
            }
            Divider()
            HStack {
                Text(model.status).font(.caption).lineLimit(2)
                Spacer()
                if model.busy { Button(model.searching ? "Stop search" : "Cancel") { model.cancel() }.controlSize(.small) }
                Text("Sound starts muted").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal).frame(height: 38)
        }
        .sheet(isPresented: $settings) { SettingsView(model: model) }
        .sheet(isPresented: $magnetSheet) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Open a magnet").font(.title2)
                Text("TorrServer will join its swarm. Use only content you have permission to access.")
                TextField("magnet:?xt=urn:btih:…", text: $magnet)
                HStack { Button("Cancel") { magnetSheet = false }; Spacer(); Button("Prepare video") {
                    do { try model.openMagnet(magnet); magnet = ""; magnetSheet = false }
                    catch { model.error = error.localizedDescription; magnetSheet = false }
                }.keyboardShortcut(.defaultAction) }
            }.padding(24).frame(width: 550)
        }
        .alert("Torture", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(model.error ?? "") }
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

struct ReleaseView: View {
    let release: Release
    let http: HTTPClient
    let prepare: () -> Void
    @State private var showImages = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(release.title).font(.title2).textSelection(.enabled)
            Text("\(release.seedLabel) · \(release.sizeLabel) · \(release.peers.map { "\($0) peers" } ?? "Peers unknown")")
                .font(.headline)
            Text("\(release.indexer) · \(release.published)").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Prepare video…", action: prepare).buttonStyle(.borderedProminent)
                    .disabled(release.magnet == nil && release.download == nil)
                if let original = release.original { Link("Original release ↗", destination: original) }
                if let comments = release.comments { Link("Comments / details ↗", destination: comments) }
            }
            Text("Prepare starts peer activity on your TorrServer. Choose a returned file below, then press Play.")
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
            Text("Stopping video stops this client, not the server’s torrent. Manage server retention, ratio and deletion in TorrServer. Restart Torture after changing VLC installation.").font(.caption)
            if let error { Text(error).foregroundStyle(.red) }
            HStack { Button("Cancel") { dismiss() }; Spacer(); Button("Save to Keychain") {
                do { try model.save(value); dismiss() } catch { self.error = error.localizedDescription }
            }.keyboardShortcut(.defaultAction).disabled(model.demo) }
        }.padding(24).frame(width: 640).onAppear { value = model.config }
    }
}
