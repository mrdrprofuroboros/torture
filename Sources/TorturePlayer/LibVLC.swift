import AppKit
import Darwin
import VLCABI
import TortureCore

/// Dynamically binds the stable libVLC 3 API in a user-installed VLC.app.
/// No VLC executable, playlist, browser, or external player is launched.
public struct MediaTrack: Identifiable, Equatable {
    public let id: Int32
    public let name: String
}

public final class LibVLC {
    private typealias Ptr = UnsafeMutableRawPointer
    private let instance: Ptr
    private let player: Ptr
    // One bounded runtime: macOS output layers can enqueue nested cleanup blocks
    // and autoreleases after stop. Never unload their plugin code underneath them.
    private static var runtime: (path: String, silent: Bool, instance: Ptr, library: Ptr)?
    private static let runtimeLock = NSLock()
    private let releasePlayer: @convention(c) (Ptr?) -> Void
    private let newLocation: @convention(c) (Ptr?, UnsafePointer<CChar>?) -> Ptr?
    private let releaseMedia: @convention(c) (Ptr?) -> Void
    private let addOption: @convention(c) (Ptr?, UnsafePointer<CChar>?) -> Void
    private let setMedia: @convention(c) (Ptr?, Ptr?) -> Void
    private let setView: @convention(c) (Ptr?, Ptr?) -> Void
    private let start: @convention(c) (Ptr?) -> Int32
    private let pausePlayer: @convention(c) (Ptr?, Int32) -> Void
    private let stopPlayer: @convention(c) (Ptr?) -> Void
    private let stateValue: @convention(c) (Ptr?) -> Int32
    private let timeValue: @convention(c) (Ptr?) -> Int64
    private let lengthValue: @convention(c) (Ptr?) -> Int64
    private let positionValue: @convention(c) (Ptr?) -> Float
    private let setPosition: @convention(c) (Ptr?, Float) -> Void
    private let setMute: @convention(c) (Ptr?, Int32) -> Void
    private let hasVout: @convention(c) (Ptr?) -> UInt32
    private let takeSnapshot: @convention(c) (Ptr?, UInt32, UnsafePointer<CChar>?, UInt32, UInt32) -> Int32
    private typealias Tracks = @convention(c) (Ptr?) -> UnsafeMutablePointer<TortureTrackDescription>?
    private let audioDescriptions: Tracks
    private let subtitleDescriptions: Tracks
    private let releaseTracks: @convention(c) (UnsafeMutablePointer<TortureTrackDescription>?) -> Void
    private let audioTrackValue: @convention(c) (Ptr?) -> Int32
    private let subtitleValue: @convention(c) (Ptr?) -> Int32
    private let setAudioTrack: @convention(c) (Ptr?, Int32) -> Int32
    private let setSubtitle: @convention(c) (Ptr?, Int32) -> Int32
    private let setVolume: @convention(c) (Ptr?, Int32) -> Int32
    private let setScale: @convention(c) (Ptr?, Float) -> Void
    private let setAspect: @convention(c) (Ptr?, UnsafePointer<CChar>?) -> Void
    private let setCrop: @convention(c) (Ptr?, UnsafePointer<CChar>?) -> Void
    private let keyInput: @convention(c) (Ptr?, UInt32) -> Void
    private let mouseInput: @convention(c) (Ptr?, UInt32) -> Void
    public let version: String
    private var drawable: NSView?

    public init(appPath: String, silentTest: Bool = false) throws {
        let base = URL(fileURLWithPath: appPath).appendingPathComponent("Contents/MacOS")
        Self.runtimeLock.lock()
        defer { Self.runtimeLock.unlock() }
        if let runtime = Self.runtime, runtime.path != base.path || runtime.silent != silentTest {
            throw AppFailure("Restart Torture after changing the VLC installation.")
        }
        let path = base.appendingPathComponent("lib/libvlc.dylib").path
        // libVLC modules must be from the same installation/architecture as the loaded library.
        setenv("VLC_PLUGIN_PATH", base.appendingPathComponent("plugins").path, 1)
        // VLC.app uses @rpath/libvlccore.dylib. Preload its exact sibling so dyld
        // resolves that install name without altering the user's installation or environment.
        let handle: Ptr
        if let runtime = Self.runtime { handle = runtime.library }
        else {
            guard dlopen(base.appendingPathComponent("lib/libvlccore.dylib").path, RTLD_NOW | RTLD_GLOBAL) != nil,
                  let loaded = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
                throw AppFailure("Cannot load libVLC. Choose an installed VLC 3.x app matching this build's architecture. See README; restart after changing VLC.")
            }
            handle = loaded
        }
        func symbol<T>(_ name: String, _: T.Type) throws -> T {
            guard let address = dlsym(handle, name) else { throw AppFailure("This VLC installation is missing a required libVLC 3 symbol.") }
            return unsafeBitCast(address, to: T.self)
        }
        // Deliberately keep the library loaded for process lifetime: plugin threads/TLS may outlive a player.
        let getVersion = try symbol("libvlc_get_version", (@convention(c) () -> UnsafePointer<CChar>?).self)
        version = getVersion().map(String.init(cString:)) ?? "unknown"
        guard version.hasPrefix("3.") else { throw AppFailure("This MVP requires VLC 3.x; VLC 4 is not supported yet.") }
        let create = try symbol("libvlc_new", (@convention(c) (Int32, UnsafePointer<UnsafePointer<CChar>?>?) -> Ptr?).self)
        let createPlayer = try symbol("libvlc_media_player_new", (@convention(c) (Ptr?) -> Ptr?).self)
        releasePlayer = try symbol("libvlc_media_player_release", (@convention(c) (Ptr?) -> Void).self)
        newLocation = try symbol("libvlc_media_new_location", (@convention(c) (Ptr?, UnsafePointer<CChar>?) -> Ptr?).self)
        releaseMedia = try symbol("libvlc_media_release", (@convention(c) (Ptr?) -> Void).self)
        addOption = try symbol("libvlc_media_add_option", (@convention(c) (Ptr?, UnsafePointer<CChar>?) -> Void).self)
        setMedia = try symbol("libvlc_media_player_set_media", (@convention(c) (Ptr?, Ptr?) -> Void).self)
        setView = try symbol("libvlc_media_player_set_nsobject", (@convention(c) (Ptr?, Ptr?) -> Void).self)
        start = try symbol("libvlc_media_player_play", (@convention(c) (Ptr?) -> Int32).self)
        pausePlayer = try symbol("libvlc_media_player_set_pause", (@convention(c) (Ptr?, Int32) -> Void).self)
        stopPlayer = try symbol("libvlc_media_player_stop", (@convention(c) (Ptr?) -> Void).self)
        stateValue = try symbol("libvlc_media_player_get_state", (@convention(c) (Ptr?) -> Int32).self)
        timeValue = try symbol("libvlc_media_player_get_time", (@convention(c) (Ptr?) -> Int64).self)
        lengthValue = try symbol("libvlc_media_player_get_length", (@convention(c) (Ptr?) -> Int64).self)
        positionValue = try symbol("libvlc_media_player_get_position", (@convention(c) (Ptr?) -> Float).self)
        setPosition = try symbol("libvlc_media_player_set_position", (@convention(c) (Ptr?, Float) -> Void).self)
        setMute = try symbol("libvlc_audio_set_mute", (@convention(c) (Ptr?, Int32) -> Void).self)
        hasVout = try symbol("libvlc_media_player_has_vout", (@convention(c) (Ptr?) -> UInt32).self)
        takeSnapshot = try symbol("libvlc_video_take_snapshot", (@convention(c) (Ptr?, UInt32, UnsafePointer<CChar>?, UInt32, UInt32) -> Int32).self)
        audioDescriptions = try symbol("libvlc_audio_get_track_description", Tracks.self)
        subtitleDescriptions = try symbol("libvlc_video_get_spu_description", Tracks.self)
        releaseTracks = try symbol("libvlc_track_description_list_release", (@convention(c) (UnsafeMutablePointer<TortureTrackDescription>?) -> Void).self)
        audioTrackValue = try symbol("libvlc_audio_get_track", (@convention(c) (Ptr?) -> Int32).self)
        subtitleValue = try symbol("libvlc_video_get_spu", (@convention(c) (Ptr?) -> Int32).self)
        setAudioTrack = try symbol("libvlc_audio_set_track", (@convention(c) (Ptr?, Int32) -> Int32).self)
        setSubtitle = try symbol("libvlc_video_set_spu", (@convention(c) (Ptr?, Int32) -> Int32).self)
        setVolume = try symbol("libvlc_audio_set_volume", (@convention(c) (Ptr?, Int32) -> Int32).self)
        setScale = try symbol("libvlc_video_set_scale", (@convention(c) (Ptr?, Float) -> Void).self)
        setAspect = try symbol("libvlc_video_set_aspect_ratio", (@convention(c) (Ptr?, UnsafePointer<CChar>?) -> Void).self)
        setCrop = try symbol("libvlc_video_set_crop_geometry", (@convention(c) (Ptr?, UnsafePointer<CChar>?) -> Void).self)
        keyInput = try symbol("libvlc_video_set_key_input", (@convention(c) (Ptr?, UInt32) -> Void).self)
        mouseInput = try symbol("libvlc_video_set_mouse_input", (@convention(c) (Ptr?, UInt32) -> Void).self)
        var args = ["--ignore-config", "--quiet", "--no-video-title-show", "--no-metadata-network-access", "--no-media-library", "--no-lua", "--keystore=memory", "--no-plugins-cache", "--vout=macosx"]
        if silentTest { args += ["--no-audio", "--aout=dummy"] }
        let strings = args.map { strdup($0) }
        defer { strings.forEach { free($0) } }
        let pointers: [UnsafePointer<CChar>?] = strings.map { pointer in pointer.map { UnsafePointer<CChar>($0) } }
        let created: Ptr
        if let runtime = Self.runtime {
            created = runtime.instance
        } else {
            guard let value = pointers.withUnsafeBufferPointer({ create(Int32($0.count), $0.baseAddress) }) else {
                throw AppFailure("libVLC initialization failed. Check the installation and plugin architecture.")
            }
            created = value
            Self.runtime = (base.path, silentTest, created, handle)
        }
        instance = created
        guard let createdPlayer = createPlayer(created) else {
            throw AppFailure("libVLC could not create a player.")
        }
        player = createdPlayer
        setMute(player, 1)
        keyInput(player, 0); mouseInput(player, 0)
        setScale(player, 0) // Fit the drawable, not the source's pixel size.
        setAspect(player, nil); setCrop(player, nil)
    }
    deinit {
        stopPlayer(player)
        setView(player, nil)
        releasePlayer(player)
    }
    public func attach(_ view: NSView) {
        drawable = view // libVLC does not own the NSView; keep it alive until stopped.
        setView(player, Unmanaged.passUnretained(view).toOpaque())
    }
    public func play(url: URL, username: String = "", password: String = "") throws {
        stop()
        var c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        if !username.isEmpty { c.user = username; c.password = password }
        guard let location = c.url?.absoluteString,
              let media = location.withCString({ newLocation(instance, $0) }) else { throw AppFailure("libVLC could not open the stream.") }
        defer { releaseMedia(media) }
        ":network-caching=1500".withCString { addOption(media, $0) }
        setMedia(player, media)
        setMute(player, 1) // Every new stream starts muted; only a human can enable sound.
        guard start(player) == 0 else { throw AppFailure("libVLC could not start the stream.") }
    }
    public func stop() { stopPlayer(player); setMedia(player, nil) }
    public func pause(_ value: Bool) { pausePlayer(player, value ? 1 : 0) }
    public func mute(_ value: Bool) { setMute(player, value ? 1 : 0) }
    public func seek(_ fraction: Float) { setPosition(player, min(1, max(0, fraction))) }
    public func volume(_ value: Double) { _ = setVolume(player, Int32(min(100, max(0, value)))) }
    public var audioTracks: [MediaTrack] { tracks(audioDescriptions) }
    public var subtitles: [MediaTrack] { tracks(subtitleDescriptions) }
    public var audioTrack: Int32 { audioTrackValue(player) }
    public var subtitle: Int32 { subtitleValue(player) }
    public func selectAudio(_ id: Int32) -> Bool { setAudioTrack(player, id) == 0 }
    public func selectSubtitle(_ id: Int32) -> Bool { setSubtitle(player, id) == 0 }
    private func tracks(_ get: Tracks) -> [MediaTrack] {
        let head = get(player)
        defer { releaseTracks(head) }
        var result = [MediaTrack(id: -1, name: "Off")]
        var node = head
        while let current = node {
            let item = current.pointee
            if item.i_id != -1 {
                let name = item.psz_name.map { String(cString: $0) } ?? "Track \(item.i_id)"
                result.append(MediaTrack(id: item.i_id, name: name))
            }
            node = item.p_next
        }
        return result
    }
    public var state: Int { Int(stateValue(player)) }
    public var time: Int64 { timeValue(player) }
    public var duration: Int64 { lengthValue(player) }
    public var position: Float { max(0, positionValue(player)) }
    public var videoOutputs: UInt32 { hasVout(player) }
    public func snapshot(to path: String) -> Bool { path.withCString { takeSnapshot(player, 0, $0, 0, 0) == 0 } }
}
