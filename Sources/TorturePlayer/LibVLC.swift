import AppKit
import Darwin
import TortureCore

/// Dynamically binds the stable libVLC 3 API in a user-installed VLC.app.
/// No VLC executable, playlist, browser, or external player is launched.
public final class LibVLC {
    private typealias Ptr = UnsafeMutableRawPointer
    private let library: Ptr
    private let instance: Ptr
    private let player: Ptr
    private let releaseInstance: @convention(c) (Ptr?) -> Void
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
    public let version: String
    private var drawable: NSView?

    public init(appPath: String, silentTest: Bool = false) throws {
        let base = URL(fileURLWithPath: appPath).appendingPathComponent("Contents/MacOS")
        let path = base.appendingPathComponent("lib/libvlc.dylib").path
        // libVLC modules must be from the same installation/architecture as the loaded library.
        setenv("VLC_PLUGIN_PATH", base.appendingPathComponent("plugins").path, 1)
        // VLC.app uses @rpath/libvlccore.dylib. Preload its exact sibling so dyld
        // resolves that install name without altering the user's installation or environment.
        guard dlopen(base.appendingPathComponent("lib/libvlccore.dylib").path, RTLD_NOW | RTLD_GLOBAL) != nil,
              let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
            throw AppFailure("Cannot load libVLC. Choose an installed VLC 3.x app matching this build's architecture. See README; restart after changing VLC.")
        }
        library = handle
        func symbol<T>(_ name: String, _: T.Type) throws -> T {
            guard let address = dlsym(handle, name) else { throw AppFailure("This VLC installation is missing a required libVLC 3 symbol.") }
            return unsafeBitCast(address, to: T.self)
        }
        // Deliberately keep the library loaded for process lifetime: plugin threads/TLS may outlive a player.
        let getVersion = try symbol("libvlc_get_version", (@convention(c) () -> UnsafePointer<CChar>?).self)
        version = getVersion().map(String.init(cString:)) ?? "unknown"
        guard version.hasPrefix("3.") else { throw AppFailure("This MVP requires VLC 3.x; VLC 4 is not supported yet.") }
        let create = try symbol("libvlc_new", (@convention(c) (Int32, UnsafePointer<UnsafePointer<CChar>?>?) -> Ptr?).self)
        releaseInstance = try symbol("libvlc_release", (@convention(c) (Ptr?) -> Void).self)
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
        var args = ["--ignore-config", "--quiet", "--no-video-title-show", "--no-metadata-network-access", "--no-media-library", "--no-lua", "--keystore=memory", "--no-plugins-cache", "--vout=macosx"]
        if silentTest { args += ["--no-audio", "--aout=dummy"] }
        let strings = args.map { strdup($0) }
        defer { strings.forEach { free($0) } }
        let pointers: [UnsafePointer<CChar>?] = strings.map { pointer in pointer.map { UnsafePointer<CChar>($0) } }
        guard let created = pointers.withUnsafeBufferPointer({ create(Int32($0.count), $0.baseAddress) }) else {
            throw AppFailure("libVLC initialization failed. Check the installation and plugin architecture.")
        }
        instance = created
        guard let createdPlayer = createPlayer(created) else {
            releaseInstance(created)
            throw AppFailure("libVLC could not create a player.")
        }
        player = createdPlayer
        setMute(player, 1)
    }
    deinit {
        stopPlayer(player)
        setView(player, nil)
        releasePlayer(player)
        releaseInstance(instance)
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
    public func stop() { stopPlayer(player) }
    public func pause(_ value: Bool) { pausePlayer(player, value ? 1 : 0) }
    public func mute(_ value: Bool) { setMute(player, value ? 1 : 0) }
    public func seek(_ fraction: Float) { setPosition(player, min(1, max(0, fraction))) }
    public var state: Int { Int(stateValue(player)) }
    public var time: Int64 { timeValue(player) }
    public var duration: Int64 { lengthValue(player) }
    public var position: Float { max(0, positionValue(player)) }
    public var videoOutputs: UInt32 { hasVout(player) }
    public func snapshot(to path: String) -> Bool { path.withCString { takeSnapshot(player, 0, $0, 0, 0) == 0 } }
}
