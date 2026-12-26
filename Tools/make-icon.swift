import AppKit

// Run with the output .iconset directory as the sole argument, then use iconutil -c icns.
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for (points, scale) in [16, 32, 128, 256, 512].flatMap({ size in [(size, 1), (size, 2)] }) {
    let pixels = points * scale
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: image)!
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(pixels)/1024, y: CGFloat(pixels)/1024)

    let tile = NSRect(x: 87, y: 82, width: 850, height: 850)
    let path = NSBezierPath(roundedRect: tile, xRadius: 196, yRadius: 196)
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.shadowBlurRadius = 24
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.21)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor(srgbRed: 0.81, green: 0.26, blue: 0.22, alpha: 1).setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: NSColor(srgbRed: 0.87, green: 0.30, blue: 0.24, alpha: 1),
               ending: NSColor(srgbRed: 0.98, green: 0.49, blue: 0.36, alpha: 1))!
        .draw(in: path, angle: 85)

    let tint = NSColor(srgbRed: 1, green: 0.98, blue: 0.92, alpha: 1)
    let config = NSImage.SymbolConfiguration(pointSize: 470, weight: .medium)
        .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
    let symbol = NSImage(systemSymbolName: "timer", accessibilityDescription: nil)!
        .withSymbolConfiguration(config)!
    let extent = symbol.size
    let fit = 536 / max(extent.width, extent.height)
    let width = extent.width * fit, height = extent.height * fit
    symbol.draw(in: NSRect(x: (1024 - width)/2, y: (1014 - height)/2, width: width, height: height))
    context.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()

    let suffix = scale == 1 ? "" : "@2x"
    let name = "icon_\(points)x\(points)\(suffix).png"
    try image.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name))
}
