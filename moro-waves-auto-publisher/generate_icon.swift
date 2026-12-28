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

func c(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(calibratedRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: x, y: y, width: w, height: h) }
func rounded(_ rect: NSRect, _ radius: CGFloat, _ fill: NSColor, _ border: NSColor? = nil, _ line: CGFloat = 1) {
    let p = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    fill.setFill(); p.fill()
    if let border { border.setStroke(); p.lineWidth = line; p.stroke() }
}
func gradient(_ colors: [NSColor], _ rect: NSRect, _ angle: CGFloat = 90) {
    NSGradient(colors: colors)!.draw(in: rect, angle: angle)
}
func line(_ points: [NSPoint], _ width: CGFloat, _ color: NSColor) {
    let p = NSBezierPath()
    p.lineCapStyle = .round; p.lineJoinStyle = .round; p.lineWidth = width
    p.move(to: points[0])
    for point in points.dropFirst() { p.line(to: point) }
    color.setStroke(); p.stroke()
}

// Deep navy studio surface with subtle blue edge lighting.
gradient([c(0x020817), c(0x071D3A), c(0x092D4C), c(0x030B1B)], r(0, 0, 1024, 1024), 45)
for i in 0..<18 {
    let inset = CGFloat(i * 9)
    let glow = NSBezierPath(roundedRect: r(38 + inset, 38 + inset, 948 - inset * 2, 948 - inset * 2), xRadius: 190 - inset * 0.45, yRadius: 190 - inset * 0.45)
    c(0x0B9BCB, CGFloat(max(0.008, 0.028 - Double(i) * 0.001))).setStroke()
    glow.lineWidth = 8; glow.stroke()
}

// Headphone arch and padded ear cups.
let arch = NSBezierPath()
arch.lineWidth = 58; arch.lineCapStyle = .round
arch.appendArc(withCenter: NSPoint(x: 512, y: 650), radius: 350, startAngle: 38, endAngle: 142, clockwise: false)
c(0x123B69).setStroke(); arch.stroke()
let archInner = NSBezierPath()
archInner.lineWidth = 22; archInner.lineCapStyle = .round
archInner.appendArc(withCenter: NSPoint(x: 512, y: 650), radius: 350, startAngle: 40, endAngle: 140, clockwise: false)
c(0x48B8F4).setStroke(); archInner.stroke()
gradient([c(0x0B1A31), c(0x15518A), c(0x061326)], r(100, 360, 170, 330), 0)
rounded(r(105, 350, 170, 320), 72, c(0x123B68), c(0x28BDF2), 9)
rounded(r(126, 382, 128, 250), 55, c(0x07172B), c(0x267DB8), 5)
rounded(r(754, 350, 170, 320), 72, c(0x123B68), c(0x28BDF2), 9)
rounded(r(770, 382, 128, 250), 55, c(0x07172B), c(0x267DB8), 5)

// Glowing equalizer behind the waveform.
let bars: [CGFloat] = [78, 120, 175, 112, 230, 320, 215, 130, 190, 115, 78]
for (i, h) in bars.enumerated() {
    let x = CGFloat(260 + i * 51)
    rounded(r(x, 490, 22, h), 10, c(0x0A9BCB, 0.22))
}
let wave = [NSPoint(x: 240, y: 570), NSPoint(x: 300, y: 570), NSPoint(x: 340, y: 655), NSPoint(x: 390, y: 570), NSPoint(x: 430, y: 520), NSPoint(x: 470, y: 710), NSPoint(x: 512, y: 570), NSPoint(x: 554, y: 430), NSPoint(x: 596, y: 570), NSPoint(x: 638, y: 710), NSPoint(x: 680, y: 570), NSPoint(x: 730, y: 520), NSPoint(x: 780, y: 570)]
line(wave, 20, c(0x20DDF5))
line(wave, 6, c(0xC8FAFF))

// Mixer deck in the foreground.
let deck = NSBezierPath()
deck.move(to: NSPoint(x: 170, y: 390))
deck.line(to: NSPoint(x: 854, y: 390))
deck.line(to: NSPoint(x: 960, y: 105))
deck.line(to: NSPoint(x: 64, y: 105))
deck.close()
gradient([c(0x174B79), c(0x0B2B4D), c(0x06172D)], r(64, 105, 896, 285), 90)
c(0x2CBDEB).setStroke(); deck.lineWidth = 7; deck.stroke()
for i in 0..<3 {
    let x = CGFloat(270 + i * 242)
    rounded(r(x, 180, 28, 170), 13, c(0x031021), c(0x277CA9), 4)
    rounded(r(x - 25, 245 + CGFloat([30, -5, 48][i]), 78, 48), 13, c(0xC6E8F8), c(0xFFFFFF), 3)
    rounded(r(x + 8, 190, 12, 60 + CGFloat([30, -5, 48][i])), 5, c(0x16D7F2))
}
for i in 0..<3 {
    let x = CGFloat(300 + i * 212)
    let knob = NSBezierPath(ovalIn: r(x - 45, 92, 90, 90))
    gradient([c(0xD8F1FF), c(0x315D83), c(0x07182C)], r(x - 45, 92, 90, 90), 90)
    c(0x2CCDF1).setStroke(); knob.lineWidth = 6; knob.stroke()
    line([NSPoint(x: x, y: 155), NSPoint(x: x + 15, y: 125)], 6, c(0xEAFBFF))
}
for i in 0..<3 {
    rounded(r(145, 125 + CGFloat(i * 30), 28, 12), 6, c(0x12D9F4))
    rounded(r(850, 125 + CGFloat(i * 30), 28, 12), 6, c(0xFFB34A))
}
NSGraphicsContext.restoreGraphicsState()
let data = rep.representation(using: .png, properties: [:])!
let url = URL(fileURLWithPath: output).appendingPathComponent("MoroWavesIcon.png")
try data.write(to: url)
print("Generated distinct MORO WAVES STUDIO icon: \(url.path)")
