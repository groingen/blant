import AppKit

final class PhotoScrollView: NSScrollView {
    let picture = NSImageView()
    var onZoom: ((CGFloat) -> Void)?
    private var pointer: NSPoint?
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        drawsBackground = false
        contentView.drawsBackground = false
        borderType = .noBorder
        hasVerticalScroller = true; hasHorizontalScroller = true
        scrollerStyle = .overlay
        allowsMagnification = true; minMagnification = 1; maxMagnification = 5
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.setAccessibilityLabel("Фотография")
        documentView = picture
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layout() {
        super.layout()
        let size = contentView.frame.size
        if picture.frame.size != size { picture.setFrameSize(size) }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area
    }
    override func mouseMoved(with event: NSEvent) { pointer = convert(event.locationInWindow, from: nil) }
    func zoom(to value: CGFloat, at point: NSPoint? = nil) {
        let anchor = point ?? pointer ?? NSPoint(x: bounds.midX, y: bounds.midY)
        // AppKit keeps this content point at the same screen location during magnification.
        setMagnification(min(5, max(1, value)), centeredAt: contentView.convert(anchor, from: self))
        onZoom?(magnification)
    }
    override func magnify(with event: NSEvent) {
        pointer = convert(event.locationInWindow, from: nil)
        zoom(to: magnification * (1 + event.magnification), at: pointer)
    }
    override func scrollWheel(with event: NSEvent) {
        if !event.hasPreciseScrollingDeltas || event.modifierFlags.contains(.command) {
            pointer = convert(event.locationInWindow, from: nil)
            zoom(to: magnification * pow(1.08, event.scrollingDeltaY), at: pointer)
        } else { super.scrollWheel(with: event) }
    }
}
