import SwiftUI
import AppKit

/// Fills the whole display, including the strip beside the notch, which macOS's own full screen leaves black.
@Observable final class Wide {
    static let one = Wide()
    var on = false
    @ObservationIgnored private var was = NSRect.zero
    @ObservationIgnored private var black: NSWindow?
    @ObservationIgnored private var keys: Any?
    @ObservationIgnored private var watch: [Any] = []
    private var window: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") ?? false } ?? NSApp.windows.first { $0.frame.width > 900 && $0.isVisible } }
    /// macOS keeps windows with a title bar below the notch strip. This lets ours through while the mode is on, and changes nothing otherwise.
    private static var freed = false
    private static func free(_ c: AnyClass) {
        guard !freed else { return }; freed = true
        let sel = #selector(NSWindow.constrainFrameRect(_:to:)); guard let m = class_getInstanceMethod(c, sel) else { return }
        typealias F = @convention(c) (NSWindow, Selector, NSRect, NSScreen?) -> NSRect
        let old = unsafeBitCast(method_getImplementation(m), to: F.self)
        let new: @convention(block) (NSWindow, NSRect, NSScreen?) -> NSRect = { w, f, s in Wide.one.on && w === Wide.one.window ? f : old(w, sel, f, s) }
        class_replaceMethod(c, sel, imp_implementationWithBlock(new), method_getTypeEncoding(m))
    }
    func toggle() { on ? leave() : enter() }
    func enter() {
        guard !on, let w = window, !w.styleMask.contains(.fullScreen), let s = w.screen ?? NSScreen.main else { return }
        Self.free(type(of: w)); was = w.frame; on = true
        NSApp.presentationOptions = [.hideDock, .autoHideMenuBar]        // macOS shows the menu bar itself when the pointer is pushed to the top edge
        let b = NSWindow(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false)     // behind the window's rounded corners
        b.backgroundColor = .black; b.isReleasedWhenClosed = false; b.ignoresMouseEvents = true; b.setFrame(s.frame, display: true); black = b
        for b in [NSWindow.ButtonType.zoomButton, .miniaturizeButton] { w.standardWindowButton(b)?.isEnabled = false }      // macOS's own full screen would clash with this one
        w.isMovable = false; w.addChildWindow(b, ordered: .below); fill(w)
        DispatchQueue.main.async { self.fill(w) }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.keyCode == 53, w.attachedSheet == nil, e.window === w, !(w.firstResponder is NSTextView) else { return e }
            self.leave(); return nil }
        watch = [NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.leave() },
                 NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in self?.leave() }]
    }
    private func fill(_ w: NSWindow) { if on, let s = w.screen ?? NSScreen.main { w.setFrame(s.frame, display: true, animate: false) } }
    func leave() {
        guard on else { return }; on = false
        NSApp.presentationOptions = []
        if let k = keys { NSEvent.removeMonitor(k); keys = nil }; watch.forEach { NotificationCenter.default.removeObserver($0) }; watch = []
        guard let w = window else { black?.close(); black = nil; return }
        if let b = black { w.removeChildWindow(b); b.close(); black = nil }
        for b in [NSWindow.ButtonType.zoomButton, .miniaturizeButton] { w.standardWindowButton(b)?.isEnabled = true }
        w.isMovable = true; w.setFrame(was, display: true, animate: false)
    }
}
struct WideButton: View {
    var body: some View {
        let on = Wide.one.on
        Button { Wide.one.toggle() } label: { Label(on ? "Leave full screen" : "Fill the screen", systemImage: on ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") }
            .help(on ? "Go back to the window (Escape)" : "Fill the whole display, beside the notch too (Shift-Command-F)").keyboardShortcut("f", modifiers: [.command, .shift])
    }
}
