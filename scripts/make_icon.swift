import AppKit

// 生成 1024x1024 应用图标 PNG：swiftc make_icon.swift -o make_icon && ./make_icon out.png
let size = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)

let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
shadow.shadowBlurRadius = 28
shadow.shadowOffset = NSSize(width: 0, height: -12)
NSGraphicsContext.saveGraphicsState()
shadow.set()
NSColor.white.setFill()
shape.fill()
NSGraphicsContext.restoreGraphicsState()

let gradient = NSGradient(colors: [
    NSColor(srgbRed: 0.22, green: 0.85, blue: 0.68, alpha: 1),
    NSColor(srgbRed: 0.13, green: 0.47, blue: 0.96, alpha: 1),
])!
gradient.draw(in: shape, angle: -65)

func drawSymbol(_ name: String, pointSize: CGFloat, center: NSPoint, color: NSColor) {
    let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        .applying(.init(paletteColors: [color]))
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(cfg) else { return }
    let s = img.size
    img.draw(in: NSRect(x: center.x - s.width / 2, y: center.y - s.height / 2, width: s.width, height: s.height))
}

drawSymbol("trash.fill", pointSize: 420, center: NSPoint(x: 490, y: 480), color: .white)
drawSymbol("sparkles", pointSize: 190, center: NSPoint(x: 735, y: 720), color: NSColor.white.withAlphaComponent(0.95))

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
