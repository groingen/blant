import AppKit
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let iconset = root.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = NSImage(size: NSSize(width: pixels, height: pixels))
        image.lockFocus()
        let ctx = NSGraphicsContext.current!.cgContext; ctx.scaleBy(x: CGFloat(pixels)/1024, y: CGFloat(pixels)/1024)
        let rect = NSRect(x: 82, y: 82, width: 860, height: 860)
        let shape = NSBezierPath(roundedRect: rect, xRadius: 205, yRadius: 205)
        NSGradient(colors: [NSColor(calibratedRed: 0.03, green: 0.13, blue: 0.07, alpha: 1), NSColor(calibratedRed: 0.10, green: 0.65, blue: 0.28, alpha: 1)])!.draw(in: shape, angle: 60)
        NSColor.white.withAlphaComponent(0.16).setFill(); NSBezierPath(roundedRect: NSRect(x: 270, y: 310, width: 490, height: 475), xRadius: 75, yRadius: 75).fill()
        NSColor.white.withAlphaComponent(0.30).setFill(); NSBezierPath(roundedRect: NSRect(x: 233, y: 267, width: 490, height: 475), xRadius: 75, yRadius: 75).fill()
        NSColor.white.setFill(); NSBezierPath(roundedRect: NSRect(x: 196, y: 224, width: 490, height: 475), xRadius: 75, yRadius: 75).fill()
        let check = NSBezierPath(); check.move(to: NSPoint(x: 305, y: 468)); check.line(to: NSPoint(x: 406, y: 366)); check.line(to: NSPoint(x: 575, y: 558)); check.lineWidth = 42; check.lineCapStyle = .round; check.lineJoinStyle = .round; NSColor(calibratedRed: 0.04, green: 0.40, blue: 0.16, alpha: 1).setStroke(); check.stroke()
        NSColor.white.withAlphaComponent(0.9).setFill(); NSBezierPath(ovalIn: NSRect(x: 747, y: 218, width: 40, height: 40)).fill()
        image.unlockFocus()
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        try bitmap.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
    }
}
