// Renders the H2T app icon: a keyboard key, held down, with a voice on it.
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
ctx.addPath(tile); ctx.setFillColor(color(0x0B5C63)); ctx.fillPath()
ctx.restoreGState()
fill(tile, top: 0x18A5A0, bottom: 0x07474F)

// The well the key sinks into.
fill(rounded(CGRect(x: 202, y: 196, width: 620, height: 632), 142), top: 0x05343A, bottom: 0x0A5159)

// The key: its front edge, then the face, set slightly high so the edge shows below.
fill(rounded(CGRect(x: 230, y: 222, width: 564, height: 574), 118), top: 0xBFD3D2, bottom: 0x8FB0B0)
fill(rounded(CGRect(x: 230, y: 268, width: 564, height: 528), 118), top: 0xFFFFFF, bottom: 0xE6F1EF)

// The voice: five bars, centred on the key's face.
let heights: [CGFloat] = [118, 236, 336, 196, 118]
let width: CGFloat = 52, gap: CGFloat = 36
var x = 512 - (width * 5 + gap * 4) / 2
for height in heights {
    fill(rounded(CGRect(x: x, y: 532 - height / 2, width: width, height: height), width / 2),
         top: 0xFF7A66, bottom: 0xF0445A)
    x += width + gap
}

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
print("wrote \(output)")
