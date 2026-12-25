import AppKit
import CoreGraphics

let output = CommandLine.arguments.dropFirst().first ?? "."
let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
let context = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = context
context.imageInterpolation = .high
let cg = context.cgContext
cg.setAllowsAntialiasing(true)
cg.setShouldAntialias(true)

func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(calibratedRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: x, y: y, width: w, height: h) }
func gradient(_ colors: [NSColor], from start: NSPoint, to end: NSPoint, in r: NSRect) {
    NSGradient(colors: colors)!.draw(in: r, angle: atan2(end.y - start.y, end.x - start.x) * 180 / .pi)
}
func strokeWave(_ points: [NSPoint], width: CGFloat, stroke: NSColor) {
    let p = NSBezierPath()
    p.lineCapStyle = .round
    p.lineJoinStyle = .round
    p.lineWidth = width
    p.move(to: points[0])
    p.curve(to: points[3], controlPoint1: points[1], controlPoint2: points[2])
    stroke.setStroke()
    p.stroke()
}

gradient([color(0x020B25), color(0x071B43), color(0x17234C), color(0xF07832)], from: NSPoint(x: 0, y: 1024), to: NSPoint(x: 0, y: 390), in: rect(0, 0, 1024, 1024))
gradient([color(0x061B3C), color(0x07345A), color(0x04142F)], from: NSPoint(x: 0, y: 430), to: NSPoint(x: 0, y: 0), in: rect(0, 0, 1024, 430))
for i in 0..<70 {
    let x = CGFloat((i * 137 + 43) % 1000) + 12
    let y = CGFloat((i * 83 + 29) % 390) + 560
    let d: CGFloat = i % 9 == 0 ? 4.2 : 2.1
    color(0xFFE5B0, alpha: i % 4 == 0 ? 0.95 : 0.55).setFill()
    NSBezierPath(ovalIn: rect(x, y, d, d)).fill()
}
for k in (1...7).reversed() {
    let d = CGFloat(210 + k * 34)
    color(0xFF9A3B, alpha: 0.025).setFill()
    NSBezierPath(ovalIn: rect(512 - d/2, 390 - d/2, d, d)).fill()
}
gradient([color(0xFFF5B4), color(0xFFD45D), color(0xFF9D36)], from: NSPoint(x: 512, y: 570), to: NSPoint(x: 512, y: 390), in: rect(365, 390, 294, 180))
NSBezierPath(ovalIn: rect(365, 390, 294, 294)).fill()
color(0xFFB74A, alpha: 0.5).setFill()
NSBezierPath(ovalIn: rect(350, 375, 324, 324)).fill()
color(0xFFB34B, alpha: 0.8).setStroke()
let horizon = NSBezierPath()
horizon.lineWidth = 3
horizon.move(to: NSPoint(x: 0, y: 390))
horizon.line(to: NSPoint(x: 1024, y: 390))
horizon.stroke()
gradient([color(0x0A315A), color(0x062345), color(0x03142F)], from: NSPoint(x: 0, y: 390), to: NSPoint(x: 0, y: 0), in: rect(0, 0, 1024, 390))
for i in 0..<28 {
    let y = CGFloat(372 - i * 11)
    let half = max(12, 112 - CGFloat(i) * 3.3)
    color(0xFFC45A, alpha: max(0.04, 0.48 - CGFloat(i) * 0.014)).setStroke()
    let line = NSBezierPath()
    line.lineWidth = i < 5 ? 5 : 2
    line.lineCapStyle = .round
    line.move(to: NSPoint(x: 512 - half, y: y))
    line.curve(to: NSPoint(x: 512 + half, y: y + CGFloat((i % 3) - 1) * 2), controlPoint1: NSPoint(x: 512 - half/2, y: y + 3), controlPoint2: NSPoint(x: 512 + half/2, y: y - 3))
    line.stroke()
}
let heights: [CGFloat] = [44, 70, 100, 136, 92, 72, 118, 174, 132, 100, 76, 52, 34]
for side in 0...1 {
    for i in heights.indices {
        let x = side == 0 ? CGFloat(30 + i * 34) : CGFloat(994 - i * 34)
        let h = heights[i]
        let bar = rect(x, 160, 15, h)
        gradient([color(0xFFD36A, alpha: 0.92), color(0xF29A3F, alpha: 0.58), color(0x1599B8, alpha: 0.48)], from: NSPoint(x: x, y: 160 + h), to: NSPoint(x: x, y: 160), in: bar)
        NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3).fill()
    }
}
strokeWave([NSPoint(x: -40, y: 170), NSPoint(x: 180, y: 300), NSPoint(x: 300, y: 55), NSPoint(x: 540, y: 190)], width: 24, stroke: color(0xF5A944, alpha: 0.95))
strokeWave([NSPoint(x: 540, y: 190), NSPoint(x: 720, y: 315), NSPoint(x: 860, y: 65), NSPoint(x: 1060, y: 190)], width: 24, stroke: color(0xF5A944, alpha: 0.95))
strokeWave([NSPoint(x: -40, y: 105), NSPoint(x: 180, y: 245), NSPoint(x: 340, y: 15), NSPoint(x: 530, y: 120)], width: 12, stroke: color(0x20B6C2, alpha: 0.9))
strokeWave([NSPoint(x: 530, y: 120), NSPoint(x: 710, y: 245), NSPoint(x: 860, y: 15), NSPoint(x: 1060, y: 105)], width: 12, stroke: color(0x20B6C2, alpha: 0.9))
strokeWave([NSPoint(x: -30, y: 30), NSPoint(x: 210, y: 130), NSPoint(x: 350, y: -35), NSPoint(x: 540, y: 45)], width: 6, stroke: color(0xE9B95F, alpha: 0.8))
strokeWave([NSPoint(x: 540, y: 45), NSPoint(x: 710, y: 130), NSPoint(x: 860, y: -35), NSPoint(x: 1050, y: 30)], width: 6, stroke: color(0xE9B95F, alpha: 0.8))
strokeWave([NSPoint(x: -20, y: 215), NSPoint(x: 180, y: 340), NSPoint(x: 330, y: 110), NSPoint(x: 520, y: 220)], width: 3, stroke: color(0xFFE5A0, alpha: 0.85))
strokeWave([NSPoint(x: 520, y: 220), NSPoint(x: 710, y: 340), NSPoint(x: 850, y: 110), NSPoint(x: 1040, y: 215)], width: 3, stroke: color(0xFFE5A0, alpha: 0.85))
NSGraphicsContext.restoreGraphicsState()
let data = rep.representation(using: .png, properties: [:])!
let url = URL(fileURLWithPath: output).appendingPathComponent("MoroWavesIcon.png")
try data.write(to: url)
print("Generated \(url.path)")
