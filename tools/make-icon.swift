// Draws the ActaBar app icon (a sheet whose audio wave turns into lines of text) as a
// 1024x1024 PNG. Usage: swift tools/make-icon.swift <output.png>
import AppKit

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write("usage: make-icon.swift <output.png>\n".data(using: .utf8)!)
    exit(2)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r / 255, g / 255, b / 255, a])!
}

// Background: the macOS icon grid's rounded square (824 pt inside 1024) with a blue gradient.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0, 0, 0, 0.30))
ctx.addPath(tilePath)
ctx.setFillColor(color(30, 80, 200))
ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()
let gradient = CGGradient(colorsSpace: space, colors: [color(70, 150, 255), color(25, 70, 190)] as CFArray,
                          locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
ctx.restoreGState()

// The sheet.
let sheet = CGRect(x: 262, y: 210, width: 500, height: 604)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: color(0, 20, 80, 0.35))
ctx.addPath(CGPath(roundedRect: sheet, cornerWidth: 48, cornerHeight: 48, transform: nil))
ctx.setFillColor(color(255, 255, 255))
ctx.fillPath()
ctx.restoreGState()

// The audio wave: vertical rounded bars, tallest in the middle.
let heights: [CGFloat] = [40, 90, 150, 110, 190, 130, 80, 140, 60, 30]
let barWidth: CGFloat = 26, gap: CGFloat = 14
let waveWidth = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * gap
var x = sheet.midX - waveWidth / 2
let waveCenter: CGFloat = 650
ctx.setFillColor(color(40, 105, 230))
for h in heights {
    let bar = CGRect(x: x, y: waveCenter - h / 2, width: barWidth, height: h)
    ctx.addPath(CGPath(roundedRect: bar, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil))
    x += barWidth + gap
}
ctx.fillPath()

// The lines of text the wave becomes.
let lineHeight: CGFloat = 30
let lines: [(y: CGFloat, width: CGFloat)] = [(470, 380), (400, 300), (330, 350)]
ctx.setFillColor(color(170, 185, 210))
for line in lines {
    let rect = CGRect(x: sheet.midX - 190, y: line.y, width: line.width, height: lineHeight)
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: lineHeight / 2, cornerHeight: lineHeight / 2, transform: nil))
}
ctx.fillPath()

guard let image = ctx.makeImage(),
      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { exit(1) }
try data.write(to: output)
