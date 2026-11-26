import AppKit
import OpenGL.GL
import QuartzCore
import TorturePlayer
import TortureCore

// This process disables audio output at libVLC initialization, not merely at the UI.
let args = CommandLine.arguments
if args.count != 4 {
    fputs("Usage: PlaybackSmoke /path/to/VLC.app http://127.0.0.1:PORT/fixture.mkv snapshot.png\n", stderr)
    exit(2)
}
guard let url = URL(string: args[2]), url.scheme == "http", url.host == "127.0.0.1" else {
    fputs("Only an explicit loopback fixture is accepted.\n", stderr); exit(2)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 360), styleMask: [.borderless], backing: .buffered, defer: false)
let surface = VideoView(frame: window.contentView!.bounds)
window.contentView = surface
window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
window.orderFront(nil)
// Only an offscreen test window is created; no desktop capture and no audio output.
do {
    let player = try LibVLC(appPath: args[1], silentTest: true)
    player.attach(surface)
    try player.play(url: url, username: "fixture", password: "fixture-only")
    let deadline = Date().addingTimeInterval(18)
    var succeeded = false
    var checkedPause = false
    var seekTime: Date?
    while Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        if player.state == 7 { break }
        if player.videoOutputs > 0 && player.time > 1000 && !checkedPause {
            player.pause(true)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            guard player.state == 4 else { throw AppFailure("Pause state was not observed.") }
            player.pause(false)
            player.seek(0.4)
            checkedPause = true
            seekTime = Date()
        }
        if let seekTime, Date().timeIntervalSince(seekTime) > 1.5 && player.time > 4000 && player.videoOutputs > 0 {
            succeeded = player.snapshot(to: args[3])
            if succeeded { break }
        }
    }
    guard checkedPause else { throw AppFailure("Pause/seek was not verified.") }
    guard player.audioTracks.filter({ $0.id != -1 }).count == 2,
          let subtitle = player.subtitles.first(where: { $0.id != -1 }) else {
        throw AppFailure("Expected two audio tracks and a subtitle track.")
    }
    for audio in player.audioTracks where audio.id != -1 {
        guard player.selectAudio(audio.id) else { throw AppFailure("Audio selection failed.") }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        guard player.audioTrack == audio.id else { throw AppFailure("Audio selection did not stick.") }
    }
    guard player.selectAudio(-1), player.selectSubtitle(subtitle.id) else { throw AppFailure("Track controls failed.") }
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    guard player.subtitle == subtitle.id, player.selectSubtitle(-1) else { throw AppFailure("Subtitle selection/Off failed.") }
    player.volume(35); player.mute(true)
    // Inspect this fixture's GL viewport, not the desktop. It must be centered and fit
    // at both wide and tall sizes, with the same host and VLC output throughout.
    guard let output = surface.subviews.first else { throw AppFailure("No embedded video view.") }
    for size in [NSSize(width: 800, height: 600), NSSize(width: 900, height: 360), NSSize(width: 640, height: 480)] {
        window.setContentSize(size)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        guard output.superview === surface, output.frame == surface.bounds else { throw AppFailure("VLC view did not resize with its host.") }
        let context: CGLContextObj
        if let gl = output as? NSOpenGLView, let cgl = gl.openGLContext?.cglContextObj {
            context = CGLRetainContext(cgl)
        } else if let layer = output.layer as? CAOpenGLLayer {
            let format = layer.copyCGLPixelFormat(forDisplayMask: 0)
            context = layer.copyCGLContext(forPixelFormat: format)
            layer.releaseCGLPixelFormat(format)
        } else { throw AppFailure("Unknown VLC video output.") }
        CGLLockContext(context)
        CGLSetCurrentContext(context)
        var viewport = [GLint](repeating: 0, count: 4)
        glGetIntegerv(GLenum(GL_VIEWPORT), &viewport)
        CGLSetCurrentContext(nil)
        CGLUnlockContext(context)
        CGLReleaseContext(context)
        let bounds = output.convertToBacking(output.bounds)
        let scale = min(bounds.width / 640, bounds.height / 360)
        let expected = [ (bounds.width - 640 * scale) / 2, (bounds.height - 360 * scale) / 2, 640 * scale, 360 * scale ]
        guard zip(viewport, expected).allSatisfy({ abs(Double($0.0) - $0.1) <= 2 }) else {
            throw AppFailure("OpenGL viewport is not centered aspect-fit: \(viewport), expected \(expected).")
        }
    }
    player.stop()
    guard succeeded, FileManager.default.fileExists(atPath: args[3]) else { throw AppFailure("No decoded-frame snapshot was produced within 18 seconds.") }
    print("PASS: libVLC \(player.version); authenticated loopback HTTP; embedded NSView; advancing video; pause/resume; seek; decoded-frame PNG; two audio tracks; subtitles/Off; three centered aspect-fit GL viewports; dummy audio output only.")
    exit(0)
} catch {
    fputs("FAIL: \(error.localizedDescription)\n", stderr); exit(1)
}
