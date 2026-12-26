import AppKit

// 生成 1024x1024 的 EZuninstall 应用图标。
// swiftc make_icon.swift -o make_icon && ./make_icon out.png [out.icns]
let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current?.imageInterpolation = .high

let tile = NSRect(x: 92, y: 92, width: 840, height: 840)
let shape = NSBezierPath(roundedRect: tile, xRadius: 188, yRadius: 188)

let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
shadow.shadowBlurRadius = 30
shadow.shadowOffset = NSSize(width: 0, height: -14)
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor.white.setFill()
shape.fill()
NSGraphicsContext.restoreGraphicsState()

let gradient = NSGradient(colors: [
    NSColor(srgbRed: 0.24, green: 0.80, blue: 0.70, alpha: 1),
    NSColor(srgbRed: 0.10, green: 0.44, blue: 0.95, alpha: 1),
])!
gradient.draw(in: shape, angle: -55)

// 顶部高光，让图标在深色 Dock 上也保持清晰。
NSGraphicsContext.saveGraphicsState()
shape.addClip()
let highlight = NSGradient(colors: [
    NSColor.white.withAlphaComponent(0.26),
    NSColor.white.withAlphaComponent(0.0),
])!
highlight.draw(in: NSRect(x: 100, y: 520, width: 824, height: 420), angle: -90)
NSGraphicsContext.restoreGraphicsState()

func drawSymbol(_ name: String, pointSize: CGFloat, center: NSPoint, color: NSColor, weight: NSFont.Weight = .semibold) {
    let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        .applying(.init(paletteColors: [color]))
    guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(cfg) else { return }
    let s = image.size
    image.draw(in: NSRect(x: center.x - s.width / 2, y: center.y - s.height / 2, width: s.width, height: s.height))
}

// 一个干净的「废纸篓 + 闪星」标记，和 App 内的监测图标相呼应。
drawSymbol("trash.fill", pointSize: 380, center: NSPoint(x: 485, y: 470), color: .white)
drawSymbol("sparkles", pointSize: 176, center: NSPoint(x: 738, y: 728), color: NSColor(srgbRed: 1.0, green: 0.92, blue: 0.62, alpha: 1))
drawSymbol("sparkle", pointSize: 78, center: NSPoint(x: 682, y: 838), color: NSColor.white.withAlphaComponent(0.92))

NSGraphicsContext.restoreGraphicsState()
let data = rep.representation(using: .png, properties: [:])!
try! data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))

// 可选：第二个参数为 .icns 输出路径（用 ImageIO 直接写入，不依赖 iconutil）
if CommandLine.arguments.count > 2, let full = rep.cgImage {
    let sizes = [16, 32, 64, 128, 256, 512, 1024]
    let url = URL(fileURLWithPath: CommandLine.arguments[2]) as CFURL
    let dest = CGImageDestinationCreateWithURL(url, "com.apple.icns" as CFString, sizes.count, nil)!
    for s in sizes {
        let ctx = CGContext(data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = .high
        ctx.draw(full, in: CGRect(x: 0, y: 0, width: s, height: s))
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    }
    if !CGImageDestinationFinalize(dest) { fatalError("icns 写入失败") }
}
