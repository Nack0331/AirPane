import AppKit
import CoreGraphics
import Foundation

/// CoreGraphics / AppKit で AirPane のアプリアイコン（`app-icon.png` と `AppIcon.icns`）を生成するスクリプト。
let size = CGSize(width: 1024, height: 1024)
let rect = CGRect(origin: .zero, size: size)

/// 1024x1024 の角丸スクワークル内に Mac と無線接続 iPad のモチーフを描画したビットマップを返す。
func makeIconBitmap() -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size.width),
        pixelsHigh: Int(size.height),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!

    NSGraphicsContext.saveGraphicsState()
    let nsContext = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsContext
    let ctx = nsContext.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // macOS standard icon inset (~100px padding) with rounded squircle-like rectangle
    let iconRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let cornerRadius: CGFloat = 186
    let bgPath = CGPath(roundedRect: iconRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Subtle outer drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.42))
    ctx.addPath(bgPath)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.11, blue: 0.22, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Background gradient
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.05, green: 0.08, blue: 0.18, alpha: 1.0),
        CGColor(red: 0.09, green: 0.15, blue: 0.34, alpha: 1.0),
        CGColor(red: 0.07, green: 0.26, blue: 0.46, alpha: 1.0)
    ] as CFArray
    let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: iconRect.minX, y: iconRect.minY),
        end: CGPoint(x: iconRect.maxX, y: iconRect.maxY),
        options: []
    )

    // Soft ambient radial glow behind displays
    let glowColors = [
        CGColor(red: 0.18, green: 0.72, blue: 1.0, alpha: 0.38),
        CGColor(red: 0.18, green: 0.72, blue: 1.0, alpha: 0.0)
    ] as CFArray
    let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: 615, y: 490),
        startRadius: 20,
        endCenter: CGPoint(x: 615, y: 490),
        endRadius: 360,
        options: []
    )

    // Subtle top rim highlight on icon card
    let topHighlight = CGPath(roundedRect: iconRect.insetBy(dx: 2, dy: 2), cornerWidth: cornerRadius - 2, cornerHeight: cornerRadius - 2, transform: nil)
    ctx.addPath(topHighlight)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.setLineWidth(4)
    ctx.strokePath()

    // 1. Back display (Mac screen)
    let macRect = CGRect(x: 185, y: 365, width: 455, height: 300)
    let macStandNeck = CGRect(x: 382, y: 315, width: 61, height: 55)
    let macStandBase = CGRect(x: 318, y: 298, width: 189, height: 22)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 32, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
    ctx.setFillColor(CGColor(red: 0.78, green: 0.84, blue: 0.94, alpha: 0.9))
    ctx.fill(macStandNeck)
    ctx.addPath(CGPath(roundedRect: macStandBase, cornerWidth: 11, cornerHeight: 11, transform: nil))
    ctx.fillPath()

    let macOuterPath = CGPath(roundedRect: macRect, cornerWidth: 28, cornerHeight: 28, transform: nil)
    ctx.addPath(macOuterPath)
    ctx.setFillColor(CGColor(red: 0.12, green: 0.15, blue: 0.24, alpha: 0.96))
    ctx.fillPath()
    ctx.restoreGState()

    let macScreenRect = macRect.insetBy(dx: 14, dy: 14)
    let macScreenPath = CGPath(roundedRect: macScreenRect, cornerWidth: 18, cornerHeight: 18, transform: nil)
    ctx.saveGState()
    ctx.addPath(macScreenPath)
    ctx.clip()
    let macScreenColors = [
        CGColor(red: 0.15, green: 0.27, blue: 0.56, alpha: 1.0),
        CGColor(red: 0.14, green: 0.47, blue: 0.78, alpha: 1.0)
    ] as CFArray
    let macGrad = CGGradient(colorsSpace: colorSpace, colors: macScreenColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        macGrad,
        start: CGPoint(x: macScreenRect.minX, y: macScreenRect.minY),
        end: CGPoint(x: macScreenRect.maxX, y: macScreenRect.maxY),
        options: []
    )
    // Subtle frosted window card inside Mac screen
    let innerWin = CGRect(x: macScreenRect.minX + 34, y: macScreenRect.minY + 40, width: 225, height: 165)
    ctx.addPath(CGPath(roundedRect: innerWin, cornerWidth: 16, cornerHeight: 16, transform: nil))
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.addPath(macOuterPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.24))
    ctx.setLineWidth(3)
    ctx.strokePath()

    // 2. Wireless bridge arcs connecting Mac -> iPad
    ctx.saveGState()
    ctx.setLineCap(.round)
    let arcCenter = CGPoint(x: 472, y: 690)
    for (radius, alpha, width) in [(CGFloat(38), CGFloat(0.95), CGFloat(8)), (CGFloat(66), CGFloat(0.65), CGFloat(7)), (CGFloat(94), CGFloat(0.35), CGFloat(6))] {
        ctx.addArc(center: arcCenter, radius: radius, startAngle: 0.15 * .pi, endAngle: 0.52 * .pi, clockwise: false)
        ctx.setStrokeColor(CGColor(red: 0.42, green: 0.88, blue: 1.0, alpha: alpha))
        ctx.setLineWidth(width)
        ctx.strokePath()
    }
    ctx.restoreGState()

    // 3. Foreground 4:3 display (iPad Air 2)
    let ipadRect = CGRect(x: 505, y: 318, width: 345, height: 274)
    let ipadOuterPath = CGPath(roundedRect: ipadRect, cornerWidth: 34, cornerHeight: 34, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.55))
    ctx.addPath(ipadOuterPath)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.10, blue: 0.16, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    let ipadScreenRect = ipadRect.insetBy(dx: 22, dy: 20)
    let ipadScreenPath = CGPath(roundedRect: ipadScreenRect, cornerWidth: 18, cornerHeight: 18, transform: nil)
    ctx.saveGState()
    ctx.addPath(ipadScreenPath)
    ctx.clip()
    let ipadColors = [
        CGColor(red: 0.10, green: 0.46, blue: 0.86, alpha: 1.0),
        CGColor(red: 0.19, green: 0.78, blue: 0.96, alpha: 1.0),
        CGColor(red: 0.48, green: 0.92, blue: 1.0, alpha: 1.0)
    ] as CFArray
    let ipadGrad = CGGradient(colorsSpace: colorSpace, colors: ipadColors, locations: [0.0, 0.62, 1.0])!
    ctx.drawLinearGradient(
        ipadGrad,
        start: CGPoint(x: ipadScreenRect.minX, y: ipadScreenRect.minY),
        end: CGPoint(x: ipadScreenRect.maxX, y: ipadScreenRect.maxY),
        options: []
    )
    // Glossy diagonal sheen
    ctx.beginPath()
    ctx.move(to: CGPoint(x: ipadScreenRect.minX, y: ipadScreenRect.maxY))
    ctx.addLine(to: CGPoint(x: ipadScreenRect.minX + 190, y: ipadScreenRect.maxY))
    ctx.addLine(to: CGPoint(x: ipadScreenRect.minX + 40, y: ipadScreenRect.minY))
    ctx.addLine(to: CGPoint(x: ipadScreenRect.minX, y: ipadScreenRect.minY))
    ctx.closePath()
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.fillPath()

    // Minimal glass window card inside iPad screen
    let ipadCard = CGRect(x: ipadScreenRect.minX + 28, y: ipadScreenRect.minY + 34, width: 245, height: 158)
    ctx.addPath(CGPath(roundedRect: ipadCard, cornerWidth: 18, cornerHeight: 18, transform: nil))
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.24))
    ctx.fillPath()

    // Two subtle UI lines suggesting chat/browser pane
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.55))
    ctx.addPath(CGPath(roundedRect: CGRect(x: ipadCard.minX + 24, y: ipadCard.maxY - 50, width: 136, height: 16), cornerWidth: 8, cornerHeight: 8, transform: nil))
    ctx.fillPath()
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.36))
    ctx.addPath(CGPath(roundedRect: CGRect(x: ipadCard.minX + 24, y: ipadCard.maxY - 82, width: 188, height: 14), cornerWidth: 7, cornerHeight: 7, transform: nil))
    ctx.fillPath()
    ctx.addPath(CGPath(roundedRect: CGRect(x: ipadCard.minX + 24, y: ipadCard.maxY - 110, width: 160, height: 14), cornerWidth: 7, cornerHeight: 7, transform: nil))
    ctx.fillPath()
    ctx.restoreGState()

    // Subtle bezel stroke on iPad
    ctx.addPath(ipadOuterPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.34))
    ctx.setLineWidth(3.5)
    ctx.strokePath()

    // Small Home-button dot nod to iPad Air 2 (right bezel center)
    ctx.addEllipse(in: CGRect(x: ipadRect.maxX - 15, y: ipadRect.midY - 5, width: 10, height: 10))
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.35))
    ctx.setLineWidth(1.8)
    ctx.strokePath()

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let projectDir = FileManager.default.currentDirectoryPath
let assetsDir = URL(fileURLWithPath: projectDir).appendingPathComponent("assets")
try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

let sourceRep = makeIconBitmap()
let pngURL = assetsDir.appendingPathComponent("app-icon.png")
let pngData = sourceRep.representation(using: .png, properties: [:])!
try pngData.write(to: pngURL)
print("Generated: \(pngURL.path)")

// macOS の Finder / Dock で必要な全解像度を含む `.iconset` を作成し、`iconutil` で `.icns` に変換する。
let iconsetURL = assetsDir.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconsetURL)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

let sourceImage = NSImage(size: size)
sourceImage.addRepresentation(sourceRep)

for (filename, px) in sizes {
    let targetSize = CGSize(width: px, height: px)
    let scaledRep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: scaledRep)
    NSGraphicsContext.current?.imageInterpolation = .high
    sourceImage.draw(in: CGRect(origin: .zero, size: targetSize), from: rect, operation: .copy, fraction: 1.0)
    NSGraphicsContext.restoreGraphicsState()
    let data = scaledRep.representation(using: .png, properties: [:])!
    try data.write(to: iconsetURL.appendingPathComponent(filename))
}

let icnsURL = assetsDir.appendingPathComponent("AppIcon.icns")
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetURL.path, "-o", icnsURL.path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else {
    fputs("iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(1)
}
try? FileManager.default.removeItem(at: iconsetURL)
print("Generated: \(icnsURL.path)")
