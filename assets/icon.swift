import AppKit

// Draws Post's app icon: the Deutsche Bundespost posthorn (posthorn.svg) in black
// on RAL 1032 broom yellow, on Apple's 1024 grid (824 pt squircle, 100 pt inset).
//
// Usage: swift assets/icon.swift assets/posthorn.svg assets/icon.png

let args = CommandLine.arguments
guard args.count == 3, let horn = NSImage(contentsOf: URL(fileURLWithPath: args[1])) else {
    fatalError("usage: icon.swift posthorn.svg out.png")
}

let yellow = NSColor(srgbRed: 0xDD / 255, green: 0xB2 / 255, blue: 0x0F / 255, alpha: 1)
let rim = NSColor(srgbRed: 0x9A / 255, green: 0x7A / 255, blue: 0x00 / 255, alpha: 0.6)

/// Apple's superellipse, exponent 5.
func squircle(_ r: NSRect) -> NSBezierPath {
    let path = NSBezierPath()
    let n = 5.0
    for i in 0..<720 {
        let t = Double(i) / 720 * 2 * .pi
        let (c, s) = (cos(t), sin(t))
        let x = r.midX + r.width / 2 * copysign(pow(abs(c), 2 / n), c)
        let y = r.midY + r.height / 2 * copysign(pow(abs(s), 2 / n), s)
        i == 0 ? path.move(to: NSPoint(x: x, y: y)) : path.line(to: NSPoint(x: x, y: y))
    }
    path.close()
    return path
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let face = squircle(NSRect(x: 100, y: 100, width: 824, height: 824))
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.shadowBlurRadius = 28
shadow.shadowColor = NSColor.black.withAlphaComponent(0.32)
shadow.set()
yellow.setFill()
face.fill()
NSGraphicsContext.restoreGraphicsState()

// A thin rim inside the edge, so the yellow holds on white.
NSGraphicsContext.saveGraphicsState()
face.addClip()
rim.setStroke()
face.lineWidth = 4
face.stroke()
NSGraphicsContext.restoreGraphicsState()

let w = 560.0
let h = w * horn.size.height / horn.size.width

// The ring sits 32 px left of the horn's middle, and the eye centers on the ring.
// Moving the horn 8 px right balances the two.
let nudge = 8.0
horn.draw(in: NSRect(x: (1024 - w) / 2 + nudge, y: (1024 - h) / 2, width: w, height: h))

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
