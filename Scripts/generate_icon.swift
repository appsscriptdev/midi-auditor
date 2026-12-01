import AppKit
import CoreGraphics
import Foundation

let outputIcnsPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/AppIcon.icns"

func renderPNG(size: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    let s = CGFloat(size)
    let pad = s * 0.08
    let rect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let radius = s * 0.22

    let bgPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.addPath(bgPath)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        CGColor(red: 0.06, green: 0.08, blue: 0.14, alpha: 1.0),
        CGColor(red: 0.12, green: 0.10, blue: 0.24, alpha: 1.0)
    ] as CFArray
    let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])

    ctx.setStrokeColor(CGColor(red: 0.13, green: 0.83, blue: 0.93, alpha: 0.55))
    ctx.setLineWidth(s * 0.022)
    ctx.addPath(bgPath)
    ctx.strokePath()

    let trackXs: [CGFloat] = [0.28, 0.50, 0.72]
    let knobFracs: [CGFloat] = [0.68, 0.40, 0.78]
    let accents: [CGColor] = [
        CGColor(red: 0.13, green: 0.83, blue: 0.93, alpha: 1.0),
        CGColor(red: 0.75, green: 0.52, blue: 0.99, alpha: 1.0),
        CGColor(red: 0.06, green: 0.73, blue: 0.51, alpha: 1.0)
    ]

    for i in 0..<3 {
        let cx = s * trackXs[i]
        let bottomY = s * 0.24
        let topY = s * 0.76
        let capY = bottomY + (topY - bottomY) * knobFracs[i]

        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
        ctx.setLineWidth(s * 0.032)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: cx, y: bottomY))
        ctx.addLine(to: CGPoint(x: cx, y: topY))
        ctx.strokePath()

        ctx.setStrokeColor(accents[i])
        ctx.setLineWidth(s * 0.032)
        ctx.move(to: CGPoint(x: cx, y: bottomY))
        ctx.addLine(to: CGPoint(x: cx, y: capY))
        ctx.strokePath()

        let capW = s * 0.13
        let capH = s * 0.065
        let capRect = CGRect(x: cx - capW / 2, y: capY - capH / 2, width: capW, height: capH)
        let capPath = CGPath(roundedRect: capRect, cornerWidth: s * 0.02, cornerHeight: s * 0.02, transform: nil)
        ctx.setFillColor(CGColor(red: 0.96, green: 0.98, blue: 1.0, alpha: 1.0))
        ctx.addPath(capPath)
        ctx.fillPath()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

let chunks: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024)
]

var body = Data()
for (ostype, px) in chunks {
    let png = renderPNG(size: px)
    body.append(contentsOf: ostype.utf8)
    appendUInt32BE(UInt32(8 + png.count), to: &body)
    body.append(png)
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
appendUInt32BE(UInt32(8 + body.count), to: &icns)
icns.append(body)

try icns.write(to: URL(fileURLWithPath: outputIcnsPath))
print("Wrote valid AppIcon.icns (\(icns.count) bytes) to \(outputIcnsPath)")
