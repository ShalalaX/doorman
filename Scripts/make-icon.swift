import AppKit

// Draws the app icon: an open door with light behind it. Usage: make-icon <output.png>
let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}
let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
NSGradient(starting: color(0x1F5F57), ending: color(0x123B3A))!.draw(in: tile, angle: -90)
let frame = NSRect(x: 342, y: 250, width: 340, height: 530)
color(0x0B2625).setFill()
NSBezierPath(roundedRect: frame.insetBy(dx: -28, dy: -28).offsetBy(dx: 0, dy: 14), xRadius: 30, yRadius: 30).fill()
NSGradient(starting: color(0xFFE9A8), ending: color(0xF7B955))!.draw(in: frame, angle: -90)
let door = NSBezierPath()
door.move(to: NSPoint(x: 342, y: 780)); door.line(to: NSPoint(x: 560, y: 722))
door.line(to: NSPoint(x: 560, y: 188)); door.line(to: NSPoint(x: 342, y: 250)); door.close()
color(0xF4F1EA).setFill(); door.fill()
color(0x1F5F57).setFill(); NSBezierPath(ovalIn: NSRect(x: 500, y: 436, width: 36, height: 44)).fill()
try rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: CommandLine.arguments[1]))
