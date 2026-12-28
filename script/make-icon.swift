// Renders the H2T app icon: a h2t writing a voice waveform.
// Usage: swift script/make-icon.swift <output-1024.png>
import AppKit

let size: CGFloat = 1024
let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

// macOS icon grid: an 824 pt rounded square centred on the 1024 canvas.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
ctx.addPath(tilePath); ctx.setFillColor(color(0x3B2BB8)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
let gradient = CGGradient(colorsSpace: space, colors: [color(0x8B7CFF), color(0x4B36D6), color(0x2A1E8F)] as CFArray,
                          locations: [0, 0.55, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 300, y: 924), end: CGPoint(x: 724, y: 100),
                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
// Soft top highlight.
let glow = CGGradient(colorsSpace: space, colors: [color(0xFFFFFF, 0.18), color(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 420, y: 860), startRadius: 0,
                       endCenter: CGPoint(x: 420, y: 860), endRadius: 520, options: [])

// Centre the h2t and waveform as one group on the tile (measured bounding box).
ctx.translateBy(x: -58, y: -59)

// Waveform written by the h2t: the ink line leaves the nib and swells like a voice.
// Matches the nib tip after the h2t's rotation below.
let nib = CGPoint(x: 356, y: 346)
let wave = CGMutablePath()
wave.move(to: nib)
let length: CGFloat = 430
let steps = 220
for i in 1...steps {
    let t = CGFloat(i) / CGFloat(steps)
    let envelope = sin(.pi * t) * (0.55 + 0.45 * sin(.pi * t * 3))
    let y = nib.y + 78 * envelope * sin(t * .pi * 9)
    wave.addLine(to: CGPoint(x: nib.x + length * t, y: y))
}
ctx.addPath(wave)
ctx.setLineCap(.round); ctx.setLineJoin(.round)
ctx.setLineWidth(20)
ctx.setStrokeColor(color(0xE4DEFF, 0.95))
ctx.strokePath()

// H2T, drawn upright in its own space and tilted toward the top right.
ctx.saveGState()
ctx.translateBy(x: 560, y: 590)
ctx.rotate(by: -40 * .pi / 180)
ctx.setShadow(offset: CGSize(width: 6, height: -10), blur: 22, color: color(0x140C52, 0.45))
ctx.beginTransparencyLayer(auxiliaryInfo: nil)

let vane = CGMutablePath()
vane.move(to: CGPoint(x: 0, y: -190))
vane.addCurve(to: CGPoint(x: -128, y: 70), control1: CGPoint(x: -96, y: -140), control2: CGPoint(x: -138, y: -30))
vane.addCurve(to: CGPoint(x: 0, y: 330), control1: CGPoint(x: -118, y: 190), control2: CGPoint(x: -46, y: 290))
vane.addCurve(to: CGPoint(x: 92, y: 50), control1: CGPoint(x: 44, y: 270), control2: CGPoint(x: 102, y: 160))
vane.addCurve(to: CGPoint(x: 0, y: -190), control1: CGPoint(x: 82, y: -60), control2: CGPoint(x: 34, y: -150))
vane.closeSubpath()
ctx.addPath(vane); ctx.setFillColor(color(0xFFFFFF)); ctx.fillPath()

// Barb splits cut out of the vane.
ctx.setBlendMode(.clear)
ctx.setLineCap(.round)
for (y, side) in [(150.0, -1.0), (-10.0, -1.0), (90.0, 1.0)] as [(CGFloat, CGFloat)] {
    ctx.move(to: CGPoint(x: side * 150, y: y - 34))
    ctx.addLine(to: CGPoint(x: side * 48, y: y + 6))
    ctx.setLineWidth(11)
    ctx.strokePath()
}
ctx.setBlendMode(.normal)

// Shaft and nib.
ctx.setStrokeColor(color(0xC9C0FF))
ctx.setLineWidth(9)
ctx.move(to: CGPoint(x: 0, y: -205)); ctx.addLine(to: CGPoint(x: 0, y: 300)); ctx.strokePath()
let nibPath = CGMutablePath()
nibPath.move(to: CGPoint(x: -17, y: -196))
nibPath.addLine(to: CGPoint(x: 0, y: -318))
nibPath.addLine(to: CGPoint(x: 17, y: -196))
nibPath.closeSubpath()
ctx.addPath(nibPath); ctx.setFillColor(color(0xFFFFFF)); ctx.fillPath()
ctx.endTransparencyLayer()
ctx.restoreGState()
ctx.restoreGState()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
print("wrote \(output)")
