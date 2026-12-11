import SwiftUI
import AppKit
import WebKit

// Native adaptation of the layered motion in React Bits Aurora/Particles.
struct RealmBackdrop: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    var body: some View {
        ZStack {
        AuroraLayer()
        TimelineView(.animation(minimumInterval: 1 / 24, paused: reduceMotion || phase != .active)) { timeline in
            Canvas { context, size in
                let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate * 0.12
                for i in 0..<65 {
                    let x = Double((i * 173 + 29) % 997) / 997 * size.width
                    let y = Double((i * 97 + 71) % 607) / 607 * size.height
                    let radius = i % 7 == 0 ? 1.5 : 0.7
                    let opacity = 0.14 + (sin(time + Double(i)) + 1) * 0.13
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: radius * 2, height: radius * 2)), with: .color(Theme.ink.opacity(opacity)))
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
private struct AuroraLayer: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.setValue(false, forKey: "drawsBackground")
        if let url = Bundle.main.url(forResource: "Aurora", withExtension: "html") { web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) }
        return web
    }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

struct BackSwipe: NSViewRepresentable {
    var back: () -> Void
    var escape: (() -> Bool)? = nil
    func makeNSView(context: Context) -> SwipeView { let view = SwipeView(); view.back = back; view.escape = escape; return view }
    func updateNSView(_ view: SwipeView, context: Context) { view.back = back; view.escape = escape }
    final class SwipeView: NSView {
        var back: (() -> Void)?
        var escape: (() -> Bool)?
        private var monitor: Any?
        private var distance: CGFloat = 0
        private var fired = false
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.swipe, .scrollWheel, .keyDown]) { [weak self] event in
                guard let self, event.window === self.window, self.window?.attachedSheet == nil else { return event }
                if event.type == .keyDown {
                    if event.keyCode == 53, self.escape?() == true { return nil }
                } else if event.type == .swipe {
                    if event.deltaX > 0 { self.back?(); return nil }
                } else if event.hasPreciseScrollingDeltas && event.momentumPhase.isEmpty {
                    if event.phase == .began { self.distance = 0; self.fired = false }
                    if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.8 {
                        self.distance += event.scrollingDeltaX
                        if self.distance > 90 && !self.fired { self.fired = true; self.back?() }
                    }
                    if event.phase == .ended || event.phase == .cancelled { self.distance = 0 }
                }
                return event
            }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
