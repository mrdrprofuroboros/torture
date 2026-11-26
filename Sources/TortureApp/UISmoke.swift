import AppKit
import SwiftUI
import OpenGL.GL
import QuartzCore
import TortureCore

/// Explicit fixture-only mode: no Keychain, real backends, desktop capture or sound.
@MainActor enum UISmoke {
    static func run() -> Int32 {
        let args = CommandLine.arguments
        guard args.count == 5, let base = URL(string: args[3]), base.scheme == "http",
              base.host == "127.0.0.1", base.user == nil, base.password == nil,
              base.query == nil, base.fragment == nil else {
            fputs("Usage: Torture --ui-smoke VLC.app http://127.0.0.1:PORT output-directory\n", stderr)
            return 2
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        var config = Configuration()
        config.torrServer = base.absoluteString
        config.jackett = base.appendingPathComponent("torznab/api").absoluteString
        config.apiKey = "fixture-key"
        config.username = "fixture"; config.password = "fixture-only"; config.vlcApp = args[2]
        let model = Model(configuration: config, silentTest: true)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1120, height: 900),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: MainView(model: model))
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.orderFront(nil)
        defer { model.shutdown(); window.orderOut(nil) }
        func wait(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
            if !condition() { throw AppFailure(message) }
        }
        func image(_ name: String) throws {
            let url = URL(fileURLWithPath: args[4]).appendingPathComponent(name + ".png")
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw AppFailure("No fixture bitmap.") }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: url)
        }
        do {
            try FileManager.default.createDirectory(atPath: args[4], withIntermediateDirectories: true)
            // Supply a real query and exercise the normal incremental search path.
            model.query = "fixture"; model.search()
            for _ in 0..<100 where model.busy { wait(0.1) }
            try require(model.releases.count == 2, "Fixture search did not finish.")
            guard let release = model.selected else { throw AppFailure("No fixture selection.") }
            model.watch(release) // This must be the ONLY start gesture.
            for _ in 0..<150 where model.elapsed < 1000 && model.error == nil { wait(0.1) }
            try require(model.playing && model.elapsed >= 1000 && model.muted && model.error == nil, "Watch did not autoplay silently.")
            let parent = model.videoView.superview
            let output = model.videoView.subviews.first
            try require(output != nil, "No embedded VLC view.")
            try image("detail")
            _ = model.videoView.keyAction?(49); wait(0.3)
            try require(model.paused, "Pause failed.")
            _ = model.videoView.keyAction?(49)
            _ = model.videoView.keyAction?(46)
            try require(!model.muted, "Mute shortcut failed.") // Dummy output, digital silence only.
            _ = model.videoView.keyAction?(46)
            model.position = 0.4; model.seek(); wait(0.6)
            try require(model.elapsed > 5000, "Seek failed.")
            // Exercise the actual video-first layout without entering the user's desktop Space.
            // Native fullscreen animation / Escape remain an interactive acceptance check.
            for (name, size, full) in [("compact", NSSize(width: 1000, height: 760), false),
                                       ("video-first", NSSize(width: 1280, height: 720), true),
                                       ("restored", NSSize(width: 1120, height: 900), false)] {
                model.fullscreen = full
                window.setContentSize(size); wait(0.7)
                try require(model.videoView.superview === parent && model.videoView.subviews.first === output,
                            "Fullscreen layout moved or replaced the live video host.")
                try require(output?.frame == model.videoView.bounds, "Video child failed to follow SwiftUI resize.")
                let rect = model.videoView.convert(model.videoView.bounds, to: host)
                try require(rect.minX >= -1 && rect.maxX <= host.bounds.maxX + 1, "Video extends outside detail pane.")
                if full { try require(rect.width >= host.bounds.width - 4, "Fullscreen still contains sidebar.") }
                // Check the real VLC GL viewport inside SwiftUI, not just the NSView frame.
                guard let output else { throw AppFailure("Video output disappeared.") }
                let context: CGLContextObj
                if let gl = output as? NSOpenGLView, let cgl = gl.openGLContext?.cglContextObj {
                    context = CGLRetainContext(cgl)
                } else if let layer = output.layer as? CAOpenGLLayer {
                    let format = layer.copyCGLPixelFormat(forDisplayMask: 0)
                    context = layer.copyCGLContext(forPixelFormat: format)
                    layer.releaseCGLPixelFormat(format)
                } else { throw AppFailure("Unknown video output.") }
                var viewport = [GLint](repeating: 0, count: 4)
                var expected: [CGFloat] = []
                var fitted = false
                // CAOpenGLLayer briefly installs a full-layer viewport before VLC draws.
                // Inspect a settled frame, not that intermediate compositor state.
                for _ in 0..<20 {
                    CGLLockContext(context); CGLSetCurrentContext(context)
                    glGetIntegerv(GLenum(GL_VIEWPORT), &viewport)
                    CGLSetCurrentContext(nil); CGLUnlockContext(context)
                    let bounds = output.convertToBacking(output.bounds)
                    let scale = min(bounds.width / 640, bounds.height / 360)
                    expected = [(bounds.width - 640 * scale) / 2, (bounds.height - 360 * scale) / 2, 640 * scale, 360 * scale]
                    fitted = zip(viewport, expected).allSatisfy { abs(Double($0.0) - $0.1) <= 2 }
                    if fitted { break }
                    wait(0.1)
                }
                CGLReleaseContext(context)
                try require(fitted, "SwiftUI \(name) viewport \(viewport) is not centered aspect-fit \(expected).")
                try image(name)
            }
            // Replacing a live stream must retire its drawable before a new output appears.
            model.watch(release)
            for _ in 0..<100 where model.elapsed < 500 && model.error == nil { wait(0.1) }
            try require(model.playing && model.muted && model.videoView.subviews.count == 1, "Replacing a stream retained its old output.")
            model.stop(); wait(0.3)
            try require(!model.playing && model.videoView.subviews.isEmpty, "Stop did not release VLC.")
            model.watch(release)
            for _ in 0..<100 where model.elapsed < 500 && model.error == nil { wait(0.1) }
            model.position = 0.98; model.seek()
            for _ in 0..<100 where model.playing { wait(0.1) }
            wait(0.3) // VLC removes its macOS layer on the next main-queue turn.
            try require(!model.playing && model.playbackState == "Finished" && model.videoView.subviews.isEmpty,
                        "Natural end did not release VLC: \(model.playbackState), playing=\(model.playing), outputs=\(model.videoView.subviews.count).")
            for path in ["slow-add", "metadata"] {
                model.config.torrServer = base.appendingPathComponent(path).absoluteString
                model.watch(release); wait(0.3); model.stop(); wait(1.2)
                try require(!model.playing && !model.opening && !model.busy && model.videoView.subviews.isEmpty,
                            "Cancelled Watch started late or retained VLC.")
            }
            model.config = config
            model.watch(release)
            for _ in 0..<100 where model.elapsed < 500 && model.error == nil { wait(0.1) }
            model.shutdown(); wait(0.3)
            try require(!model.playing && model.videoView.subviews.isEmpty, "Orderly shutdown retained VLC output.")
            print("PASS: release UI; fixture search; one Watch autoplays largest file muted; keyboard pause/mute; seek; 3 centered GL viewports in SwiftUI; stable live host; video-first sidebar collapse; Stop/replacement/natural-end/quit release; cancel during add/metadata. Native Space transition not exercised.")
            return 0
        } catch {
            fputs("FAIL: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }
}
