// Draws the app icon: a yellow label, as in the overlay, with its arrow pointing up.
// Usage: build/make-icon <output.icns>   (see scripts/make-icon.sh)
import AppKit

let size: CGFloat = 1024
/// Pixels per point of the image being drawn. Shadows are given in pixels, not points, so they are
/// scaled by hand.
var pixelScale: CGFloat = 1

func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// The macOS icon body: an 824-point rounded square centered in 1024 points, with a drop shadow.
func drawBackground() {
    let path = NSBezierPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowBlurRadius = 30 * pixelScale
    shadow.shadowOffset = NSSize(width: 0, height: -10 * pixelScale)
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.4)
    shadow.set()
    rgb(0x1E1F24).setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: rgb(0x3A3D45), ending: rgb(0x18191D))!.draw(in: path, angle: 90)
}

/// A label body with an arrow centered on its top edge; coordinates are flipped (y down).
func labelPath(_ body: CGRect, arrowHeight: CGFloat, arrowHalfWidth: CGFloat, radius: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: CGPoint(x: body.minX + radius, y: body.minY))
    path.line(to: CGPoint(x: body.midX - arrowHalfWidth, y: body.minY))
    path.line(to: CGPoint(x: body.midX, y: body.minY - arrowHeight))
    path.line(to: CGPoint(x: body.midX + arrowHalfWidth, y: body.minY))
    path.appendArc(from: CGPoint(x: body.maxX, y: body.minY), to: CGPoint(x: body.maxX, y: body.maxY), radius: radius)
    path.appendArc(from: CGPoint(x: body.maxX, y: body.maxY), to: CGPoint(x: body.minX, y: body.maxY), radius: radius)
    path.appendArc(from: CGPoint(x: body.minX, y: body.maxY), to: CGPoint(x: body.minX, y: body.minY), radius: radius)
    path.appendArc(from: CGPoint(x: body.minX, y: body.minY), to: CGPoint(x: body.maxX, y: body.minY), radius: radius)
    path.close()
    return path
}

func drawLabel() {
    let body = CGRect(x: 192, y: 365, width: 640, height: 380)
    let path = labelPath(body, arrowHeight: 100, arrowHalfWidth: 110, radius: 76)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowBlurRadius = 24 * pixelScale
    shadow.shadowOffset = NSSize(width: 0, height: -8 * pixelScale)
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
    shadow.set()
    rgb(0xFFD940).setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: rgb(0xFFE27A), ending: rgb(0xF5C82E))!.draw(in: path, angle: 90)
    rgb(0x000000, 0.35).setStroke()
    path.lineWidth = 6
    path.stroke()

    let fontSize: CGFloat = 270
    let kern = fontSize * 0.05
    let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
    let text = NSAttributedString(string: "QK", attributes: [.font: font, .foregroundColor: rgb(0x111111), .kern: kern])
    let width = text.size().width - kern
    text.draw(at: CGPoint(x: body.midX - width / 2, y: body.midY + font.capHeight / 2 - font.ascender))
}

func bitmap(pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    pixelScale = CGFloat(pixels) / size
    let icon = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
        drawBackground()
        drawLabel()
        return true
    }
    icon.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func png(pixels: Int) -> Data {
    bitmap(pixels: pixels).representation(using: .png, properties: [:])!
}

/// The 16 and 32 pixel images in the old raw format, which Finder's title bar and path bar read
/// (PNG there shows as noise): red, green and blue run-length encoded one after another, and the
/// alpha channel as a separate mask entry.
func rawEntries(pixels: Int) -> (rgb: Data, mask: Data) {
    let rep = bitmap(pixels: pixels)
    var channels = [[UInt8]](repeating: [], count: 4)
    for y in 0..<pixels {
        for x in 0..<pixels {
            var pixel = [Int](repeating: 0, count: 4)
            rep.getPixel(&pixel, atX: x, y: y)
            let alpha = pixel[3]
            // The bitmap is premultiplied; the raw format is not.
            for channel in 0..<3 {
                channels[channel].append(UInt8(alpha == 0 ? 0 : min(255, pixel[channel] * 255 / alpha)))
            }
            channels[3].append(UInt8(alpha))
        }
    }
    // Runs of literal bytes only: a count byte n, then n + 1 bytes, at most 128 at a time.
    var rgb = Data()
    for channel in channels[0..<3] {
        var start = 0
        while start < channel.count {
            let end = min(start + 128, channel.count)
            rgb.append(UInt8(end - start - 1))
            rgb.append(contentsOf: channel[start..<end])
            start = end
        }
    }
    return (rgb, Data(channels[3]))
}

/// An .icns file is "icns" and its total length, then entries of a type, their length and data.
func icns(_ entries: [(type: String, data: Data)]) -> Data {
    func bigEndian(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
    var body = Data()
    for entry in entries {
        body += Data(entry.type.utf8) + bigEndian(entry.data.count + 8) + entry.data
    }
    return Data("icns".utf8) + bigEndian(body.count + 8) + body
}

let small = rawEntries(pixels: 16)
let medium = rawEntries(pixels: 32)
let output = URL(fileURLWithPath: CommandLine.arguments[1])
try icns([
    ("is32", small.rgb), ("s8mk", small.mask), ("il32", medium.rgb), ("l8mk", medium.mask),
    ("ic11", png(pixels: 32)), ("ic12", png(pixels: 64)), ("ic07", png(pixels: 128)),
    ("ic13", png(pixels: 256)), ("ic08", png(pixels: 256)), ("ic14", png(pixels: 512)),
    ("ic09", png(pixels: 512)), ("ic10", png(pixels: 1024)),
]).write(to: output)
