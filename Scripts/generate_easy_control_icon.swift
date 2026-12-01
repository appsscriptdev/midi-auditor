import AppKit
import CoreGraphics
import Foundation

let outputIcnsPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/EasyControlIcon.icns"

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

    // Dark hardware chassis gradient
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        CGColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1.0),
        CGColor(red: 0.15, green: 0.17, blue: 0.22, alpha: 1.0)
    ] as CFArray
    let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])

    // Bottom brushed aluminum transport bar
    let barHeight = s * 0.18
    let barRect = CGRect(x: pad, y: pad, width: rect.width, height: barHeight)
    ctx.setFillColor(CGColor(red: 0.74, green: 0.77, blue: 0.81, alpha: 1.0))
    ctx.fill(barRect)

    // 4 red scene bank LEDs on bottom bar
    for led in 0..<4 {
        let lx = pad + s * (0.14 + CGFloat(led) * 0.055)
        let ly = pad + barHeight * 0.50
        let lr = s * 0.017
        ctx.setFillColor(led == 0
            ? CGColor(red: 1.0, green: 0.22, blue: 0.24, alpha: 1.0)
            : CGColor(red: 0.42, green: 0.14, blue: 0.15, alpha: 1.0))
        ctx.fillEllipse(in: CGRect(x: lx - lr, y: ly - lr, width: lr * 2, height: lr * 2))
    }

    // 3 channel strips: rotary knob + fader + red/grey pad button
    let stripXs: [CGFloat] = [0.30, 0.52, 0.74]
    let faderVals: [CGFloat] = [0.64, 0.38, 0.80]
    let litButtons: [Bool] = [false, true, true]

    for i in 0..<3 {
        let cx = s * stripXs[i]

        // Rotary knob at top
        let ky = s * 0.76
        let kr = s * 0.068
        ctx.setFillColor(CGColor(red: 0.18, green: 0.20, blue: 0.25, alpha: 1.0))
        ctx.fillEllipse(in: CGRect(x: cx - kr, y: ky - kr, width: kr * 2, height: kr * 2))
        ctx.setStrokeColor(CGColor(red: 0.16, green: 0.82, blue: 0.95, alpha: 0.95))
        ctx.setLineWidth(s * 0.018)
        ctx.addArc(center: CGPoint(x: cx, y: ky), radius: kr * 1.12, startAngle: .pi * 0.75, endAngle: .pi * 0.15, clockwise: true)
        ctx.strokePath()

        // Vertical fader track
        let botY = s * 0.38
        let topY = s * 0.64
        let capY = botY + (topY - botY) * faderVals[i]
        ctx.setStrokeColor(CGColor(red: 0.03, green: 0.04, blue: 0.05, alpha: 0.9))
        ctx.setLineWidth(s * 0.026)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: cx, y: botY))
        ctx.addLine(to: CGPoint(x: cx, y: topY))
        ctx.strokePath()

        ctx.setStrokeColor(CGColor(red: 0.12, green: 0.82, blue: 0.54, alpha: 1.0))
        ctx.setLineWidth(s * 0.020)
        ctx.move(to: CGPoint(x: cx, y: botY))
        ctx.addLine(to: CGPoint(x: cx, y: capY))
        ctx.strokePath()

        let capW = s * 0.12
        let capH = s * 0.052
        let capRect = CGRect(x: cx - capW / 2, y: capY - capH / 2, width: capW, height: capH)
        let capPath = CGPath(roundedRect: capRect, cornerWidth: s * 0.015, cornerHeight: s * 0.015, transform: nil)
        ctx.setFillColor(CGColor(red: 0.92, green: 0.95, blue: 0.98, alpha: 1.0))
        ctx.addPath(capPath)
        ctx.fillPath()

        // Lit button below fader
        let btnW = s * 0.12
        let btnH = s * 0.052
        let btnY = s * 0.29
        let btnRect = CGRect(x: cx - btnW / 2, y: btnY - btnH / 2, width: btnW, height: btnH)
        let btnPath = CGPath(roundedRect: btnRect, cornerWidth: s * 0.014, cornerHeight: s * 0.014, transform: nil)
        ctx.setFillColor(litButtons[i]
            ? CGColor(red: 1.0, green: 0.26, blue: 0.28, alpha: 1.0)
            : CGColor(red: 0.42, green: 0.46, blue: 0.52, alpha: 1.0))
        ctx.addPath(btnPath)
        ctx.fillPath()
    }

    // Outer border highlight
    ctx.setStrokeColor(CGColor(red: 0.16, green: 0.82, blue: 0.95, alpha: 0.45))
    ctx.setLineWidth(s * 0.020)
    ctx.addPath(bgPath)
    ctx.strokePath()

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
print("Wrote valid EasyControl AppIcon.icns (\(icns.count) bytes) to \(outputIcnsPath)")
