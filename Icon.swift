import AppKit
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let source = root.appendingPathComponent("Artwork/AppIcon-source.png")
guard let artwork = NSImage(contentsOf: source) else { fatalError("Missing icon artwork: \(source.path)") }
let iconset = root.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = NSImage(size: NSSize(width: pixels, height: pixels))
        image.lockFocus()
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        let rect = NSRect(x: 82, y: 82, width: 860, height: 860)
        NSBezierPath(roundedRect: rect, xRadius: 190, yRadius: 190).addClip()
        NSGraphicsContext.current?.imageInterpolation = .high
        artwork.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        image.unlockFocus()
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        try bitmap.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
    }
}
