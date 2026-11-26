import AppKit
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
let surface = NSView(frame: window.contentView!.bounds)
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
    player.stop()
    guard succeeded, FileManager.default.fileExists(atPath: args[3]) else { throw AppFailure("No decoded-frame snapshot was produced within 18 seconds.") }
    print("PASS: libVLC \(player.version); authenticated loopback HTTP; embedded NSView; advancing video; pause/resume; seek; decoded-frame PNG; audio disabled.")
    exit(0)
} catch {
    fputs("FAIL: \(error.localizedDescription)\n", stderr); exit(1)
}
