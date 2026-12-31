import AppKit

// 生成 1024x1024 应用图标 PNG：渐变底 + 白色扫描仪图形
let canvas: CGFloat = 1024
let image = NSImage(size: NSSize(width: canvas, height: canvas))
image.lockFocus()
guard let ctx = NSGraphicsContext.current?.cgContext else { exit(1) }

let bgRect = CGRect(x: 40, y: 40, width: 944, height: 944)
let bgPath = CGPath(roundedRect: bgRect, cornerWidth: 210, cornerHeight: 210, transform: nil)
ctx.addPath(bgPath)
ctx.clip()

let space = CGColorSpaceCreateDeviceRGB()
let colors = [
    NSColor(calibratedRed: 0.16, green: 0.44, blue: 0.96, alpha: 1).cgColor,
    NSColor(calibratedRed: 0.43, green: 0.30, blue: 0.90, alpha: 1).cgColor,
] as CFArray
if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1]) {
    ctx.drawLinearGradient(gradient,
                           start: CGPoint(x: 80, y: 980),
                           end: CGPoint(x: 960, y: 60),
                           options: [])
}

// 纸张
let paper = CGRect(x: 300, y: 520, width: 424, height: 330)
NSColor.white.withAlphaComponent(0.96).setFill()
NSBezierPath(roundedRect: paper, xRadius: 26, yRadius: 26).fill()

// 纸上的文字线条
NSColor(calibratedRed: 0.35, green: 0.42, blue: 0.72, alpha: 0.55).setFill()
for (index, width) in [250.0, 300.0, 200.0].enumerated() {
    let line = CGRect(x: 350, y: 770 - CGFloat(index) * 58, width: width, height: 20)
    NSBezierPath(roundedRect: line, xRadius: 10, yRadius: 10).fill()
}

// 扫描仪上盖
NSColor.white.withAlphaComponent(0.72).setFill()
NSBezierPath(roundedRect: CGRect(x: 150, y: 452, width: 724, height: 108), xRadius: 40, yRadius: 40).fill()

// 扫描仪底座
NSColor.white.withAlphaComponent(0.98).setFill()
NSBezierPath(roundedRect: CGRect(x: 178, y: 208, width: 668, height: 198), xRadius: 44, yRadius: 44).fill()

// 出纸口
NSColor(calibratedRed: 0.20, green: 0.33, blue: 0.85, alpha: 0.9).setFill()
NSBezierPath(roundedRect: CGRect(x: 262, y: 262, width: 500, height: 34), xRadius: 17, yRadius: 17).fill()

// 扫描灯光点
NSColor(calibratedRed: 0.16, green: 0.44, blue: 0.96, alpha: 1).setFill()
NSBezierPath(ovalIn: CGRect(x: 742, y: 330, width: 44, height: 44)).fill()

image.unlockFocus()

guard CommandLine.arguments.count > 1,
      let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("icon render failed\n".utf8))
    exit(1)
}
do {
    try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
} catch {
    FileHandle.standardError.write(Data("icon write failed: \(error)\n".utf8))
    exit(1)
}
