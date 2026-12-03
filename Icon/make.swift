import AppKit

// Renders AppIcon.icns. Run: swift Icon/make.swift
func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
  CGColor(
    srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
    blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func render(_ size: Int) -> Data {
  let s = CGFloat(size) / 1024
  let space = CGColorSpace(name: CGColorSpace.sRGB)!
  let ctx = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.scaleBy(x: s, y: s)

  let body = CGRect(x: 100, y: 100, width: 824, height: 824)
  let shape = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)
  ctx.saveGState()
  ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.35))
  ctx.addPath(shape)
  ctx.setFillColor(color(0x161A21))
  ctx.fillPath()
  ctx.restoreGState()

  ctx.saveGState()
  ctx.addPath(shape)
  ctx.clip()
  let bg = CGGradient(
    colorsSpace: space, colors: [color(0x262C37), color(0x111419)] as CFArray,
    locations: [0, 1])!
  ctx.drawLinearGradient(
    bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
  let glow = CGGradient(
    colorsSpace: space, colors: [color(0x2B7FFF, 0.30), color(0x2B7FFF, 0)] as CFArray,
    locations: [0, 1])!
  ctx.drawRadialGradient(
    glow, startCenter: CGPoint(x: 560, y: 600), startRadius: 0,
    endCenter: CGPoint(x: 560, y: 600), endRadius: 430, options: [])

  ctx.setStrokeColor(color(0xFFFFFF, 0.05))
  ctx.setLineWidth(3)
  for y in stride(from: 430, through: 790, by: 120) {
    ctx.move(to: CGPoint(x: 190, y: CGFloat(y)))
    ctx.addLine(to: CGPoint(x: 834, y: CGFloat(y)))
  }
  ctx.strokePath()

  let pulse = CGMutablePath()
  let points: [CGPoint] = [
    CGPoint(x: 190, y: 590), CGPoint(x: 360, y: 590), CGPoint(x: 410, y: 660),
    CGPoint(x: 480, y: 410), CGPoint(x: 565, y: 800), CGPoint(x: 630, y: 560),
    CGPoint(x: 670, y: 590), CGPoint(x: 770, y: 590),
  ]
  pulse.addLines(between: points)
  let line = pulse.copy(
    strokingWithWidth: 46, lineCap: .round, lineJoin: .round, miterLimit: 10)
  ctx.saveGState()
  ctx.setShadow(offset: .zero, blur: 40, color: color(0x4D8DF6, 0.75))
  ctx.addPath(line)
  ctx.setFillColor(color(0x4D8DF6))
  ctx.fillPath()
  ctx.restoreGState()
  ctx.saveGState()
  ctx.addPath(line)
  ctx.clip()
  let stroke = CGGradient(
    colorsSpace: space, colors: [color(0x60A5FA), color(0x818CF8), color(0x34D399)] as CFArray,
    locations: [0, 0.55, 1])!
  ctx.drawLinearGradient(
    stroke, start: CGPoint(x: 190, y: 0), end: CGPoint(x: 790, y: 0), options: [])
  ctx.restoreGState()

  ctx.saveGState()
  ctx.setShadow(offset: .zero, blur: 36, color: color(0x34D399, 0.9))
  ctx.setFillColor(color(0x34D399))
  ctx.fillEllipse(in: CGRect(x: 770 - 34, y: 590 - 34, width: 68, height: 68))
  ctx.restoreGState()

  let track = CGRect(x: 190, y: 232, width: 644, height: 44)
  ctx.addPath(CGPath(roundedRect: track, cornerWidth: 22, cornerHeight: 22, transform: nil))
  ctx.setFillColor(color(0xFFFFFF, 0.09))
  ctx.fillPath()
  ctx.saveGState()
  ctx.addPath(CGPath(roundedRect: track, cornerWidth: 22, cornerHeight: 22, transform: nil))
  ctx.clip()
  var x: CGFloat = 190
  for (width, hex) in [(250.0, 0x4D8DF6), (150.0, 0x818CF8), (120.0, 0x34D399)] as [(CGFloat, UInt32)] {
    ctx.setFillColor(color(hex))
    ctx.fill(CGRect(x: x, y: 232, width: width, height: 44))
    x += width + 10
  }
  ctx.restoreGState()
  ctx.restoreGState()

  ctx.addPath(shape)
  ctx.setStrokeColor(color(0xFFFFFF, 0.10))
  ctx.setLineWidth(3)
  ctx.strokePath()

  let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
  return rep.representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let set = FileManager.default.temporaryDirectory.appendingPathComponent(
  "AppIcon-\(ProcessInfo.processInfo.processIdentifier).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
  try render(base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
  try render(base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", set.path, "-o", root.appendingPathComponent("AppIcon.icns").path]
try task.run()
task.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(task.terminationStatus)
