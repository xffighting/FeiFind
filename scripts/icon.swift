import AppKit

// Render at every scale so the small Finder icons retain crisp edges.
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func color(_ rgb: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
}
func draw(_ size: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = context
    let scale = CGFloat(size) / 1024
    context.cgContext.scaleBy(x: scale, y: scale)
    let tile = NSBezierPath(roundedRect: NSRect(x: 94, y: 94, width: 836, height: 836), xRadius: 190, yRadius: 190)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowColor = .black.withAlphaComponent(0.22)
    shadow.shadowOffset = NSSize(width: 0, height: -10 * scale); shadow.shadowBlurRadius = 18 * scale; shadow.set()
    color(0x123367).setFill(); tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [color(0x132056), color(0x114D8C), color(0x008EAB)])!.draw(in: tile, angle: 65)
    let handle = NSBezierPath()
    handle.move(to: NSPoint(x: 614, y: 411)); handle.line(to: NSPoint(x: 763, y: 262))
    handle.lineWidth = 96; handle.lineCapStyle = .round
    NSColor.white.setStroke(); handle.stroke()
    let lens = NSBezierPath(ovalIn: NSRect(x: 237, y: 348, width: 440, height: 440))
    lens.lineWidth = 68; lens.stroke()
    let wing = NSBezierPath()
    wing.move(to: NSPoint(x: 315, y: 560))
    for (x, y) in [(582, 690), (463, 435), (430, 526), (513, 621), (409, 543)] {
        wing.line(to: NSPoint(x: x, y: y))
    }
    wing.close(); color(0x70FFE1).setFill(); wing.fill()
    context.flushGraphics()
    return bitmap.representation(using: .png, properties: [:])!
}
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 1 ? "" : "@2x"
        try draw(points * scale).write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
    }
}
