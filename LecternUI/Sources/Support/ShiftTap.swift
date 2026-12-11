import SwiftUI
import AppKit

/// Detects a short tap of ⇧ alone (pressed and released within 0.4 s, with no other key, modifier or click
/// in between) while no text field has focus.
///
/// Apps get `flagsChanged` through a local event monitor. A Quick Look preview runs in an extension whose
/// window belongs to the Quick Look panel, so with `polling` the view also samples `NSEvent.modifierFlags`
/// every 30 ms while it is on screen; polling stops as soon as the monitor proves to receive events.
public struct ShiftTapDetector: NSViewRepresentable {
    let polling: Bool
    let isBlocked: () -> Bool
    let action: () -> Void

    public init(polling: Bool = false, isBlocked: @escaping () -> Bool = { false }, action: @escaping () -> Void) {
        self.polling = polling
        self.isBlocked = isBlocked
        self.action = action
    }

    public func makeNSView(context: Context) -> TapView {
        let v = TapView()
        v.polling = polling
        v.isBlocked = isBlocked
        v.action = action
        return v
    }

    public func updateNSView(_ v: TapView, context: Context) {
        v.isBlocked = isBlocked
        v.action = action
    }

    public static func dismantleNSView(_ v: TapView, coordinator: ()) { v.stop() }

    public final class TapView: NSView {
        var polling = false
        var isBlocked: () -> Bool = { false }
        var action: () -> Void = {}
        private var monitor: Any?
        private var timer: Timer?
        private var downAt: TimeInterval?
        private var monitorWorks = false
        private var pollDownAt: TimeInterval?
        private var pollSawOther = false
        private var lastFire: TimeInterval = 0

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] e in
                MainActor.assumeIsolated { self?.handle(e) }
                return e
            }
            if polling {
                let t = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.poll() }
                }
                RunLoop.main.add(t, forMode: .common)
                timer = t
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            timer?.invalidate()
            timer = nil
        }

        private func fire() {
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastFire > 0.3, !isBlocked(), !textInputFocused() else { return }
            lastFire = now
            action()
        }

        private func handle(_ e: NSEvent) {
            guard e.window === window else { downAt = nil; return }
            guard e.type == .flagsChanged else { downAt = nil; pollSawOther = true; return }
            if polling, !monitorWorks {
                monitorWorks = true
                timer?.invalidate()
                timer = nil
            }
            let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
            if flags == .shift {
                downAt = e.timestamp
            } else if flags.isEmpty, let t = downAt {
                downAt = nil
                if e.timestamp - t < 0.4 { fire() }
            } else {
                downAt = nil
            }
        }

        private func poll() {
            guard let window, window.isVisible, window.occlusionState.contains(.visible) else { pollDownAt = nil; return }
            let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
            let buttons = NSEvent.pressedMouseButtons
            let now = ProcessInfo.processInfo.systemUptime
            if flags == .shift && buttons == 0 {
                if pollDownAt == nil { pollDownAt = now; pollSawOther = false }
            } else if flags.isEmpty {
                if let t = pollDownAt, !pollSawOther, now - t < 0.4 { fire() }
                pollDownAt = nil
            } else {
                pollSawOther = true
            }
        }

        private func textInputFocused() -> Bool {
            guard let r = window?.firstResponder else { return false }
            if let tv = r as? NSTextView { return tv.isEditable || tv.isFieldEditor }
            return r is NSTextField
        }
    }
}
