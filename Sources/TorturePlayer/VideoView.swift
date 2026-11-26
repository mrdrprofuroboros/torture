import AppKit

/// One drawable for the lifetime of playback, including native window fullscreen.
/// Do not let VLC's source size become SwiftUI's ideal size. Pin its child to our bounds.
public final class VideoView: NSView {
    public var keyAction: ((UInt16) -> Bool)?
    public var fullscreenAction: (() -> Void)?
    public override var acceptsFirstResponder: Bool { true }
    public override var intrinsicContentSize: NSSize { .zero }
    public override var fittingSize: NSSize { .zero }
    public override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill(); dirtyRect.fill()
    }
    public override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        subview.autoresizingMask = [.width, .height]
        subview.frame = bounds
    }
    public override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        for child in subviews { child.frame = bounds }
    }
    public override func layout() {
        super.layout()
        for child in subviews where child.frame != bounds { child.frame = bounds }
    }
    public override func hitTest(_ point: NSPoint) -> NSView? {
        // Let the app, not VLC's video output, handle clicks and keyboard focus.
        bounds.contains(convert(point, from: superview)) ? self : nil
    }
    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 { fullscreenAction?() }
    }
    public override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           keyAction?(event.keyCode) == true { return }
        super.keyDown(with: event)
    }
}
