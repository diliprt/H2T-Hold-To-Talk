// Renders the H2T app icon: the planet and four moons from the recording pop-up.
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

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

/// Fills a shape with a top-to-bottom gradient.
func fill(_ path: CGPath, top: UInt32, bottom: UInt32) {
    let box = path.boundingBox
    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [color(top), color(bottom)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: box.midX, y: box.maxY),
                           end: CGPoint(x: box.midX, y: box.minY), options: [])
    ctx.restoreGState()
}

// macOS icon grid: an 824 pt rounded square centred on the 1024 canvas.
let tile = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 185)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
ctx.addPath(tile); ctx.setFillColor(color(0x14172B)); ctx.fillPath()
ctx.restoreGState()
fill(tile, top: 0x2C3160, bottom: 0x0C0E1E)

// Same layout as OrbitModel, with a steeper view and larger moons so they
// survive at 16 points.
let centre = CGPoint(x: 512, y: 512)
let planetRadius: CGFloat = 170
let tilt: CGFloat = 0.36, roll: CGFloat = 0.30
struct Moon { let distance, angle, radius: CGFloat }
let moons = [Moon(distance: 262, angle: 1.80 * .pi, radius: 32), Moon(distance: 288, angle: 0.82 * .pi, radius: 42),
             Moon(distance: 318, angle: 1.10 * .pi, radius: 34), Moon(distance: 326, angle: 0.12 * .pi, radius: 48)]

/// Angles 0 to pi are the near half of the orbit, lower on screen.
func point(_ distance: CGFloat, _ angle: CGFloat) -> CGPoint {
    let x = distance * cos(angle), y = -distance * tilt * sin(angle)
    return CGPoint(x: centre.x + x * cos(roll) - y * sin(roll), y: centre.y + x * sin(roll) + y * cos(roll))
}

func disc(_ at: CGPoint, _ radius: CGFloat, light: UInt32, dark: UInt32) {
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2)); ctx.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [color(light), color(dark)] as CFArray, locations: [0, 1])!
    let lit = CGPoint(x: at.x - radius * 0.4, y: at.y + radius * 0.45)
    ctx.drawRadialGradient(gradient, startCenter: lit, startRadius: 0, endCenter: lit, endRadius: radius * 1.6,
                           options: [.drawsAfterEndLocation])
    ctx.restoreGState()
}

func half(near: Bool) {
    for moon in moons where (moon.angle <= .pi) == near {
        disc(point(moon.distance, moon.angle), moon.radius * (near ? 1 : 0.88),
             light: near ? 0xFFFFFF : 0xC9CBE0, dark: near ? 0xD5D8EC : 0x8286AE)
    }
}

half(near: false)
disc(centre, planetRadius, light: 0xFFFFFF, dark: 0xC3C8E6)
half(near: true)

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
print("wrote \(output)")
