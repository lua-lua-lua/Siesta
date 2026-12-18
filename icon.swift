import AppKit

// Значок Siesta: полумесяц, шестерёнка и облако.
// Координаты в долях стороны, начало внизу слева.

func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
  CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath {
  CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil)
}
func gearPath(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, teeth: Int = 8) -> CGMutablePath {
  let p = CGMutablePath(), inner = r * 0.78, n = teeth * 4
  for i in 0..<n {
    let a = CGFloat(i) / CGFloat(n) * 2 * .pi - .pi / CGFloat(teeth * 2) * 0.5
    let rr = (i % 4 == 1 || i % 4 == 2) ? r : inner
    let pt = CGPoint(x: cx + rr * cos(a), y: cy + rr * sin(a))
    i == 0 ? p.move(to: pt) : p.addLine(to: pt)
  }
  p.closeSubpath()
  return p
}
func cloudPath(_ s: CGFloat) -> CGMutablePath {
  let p = CGMutablePath()
  p.addRoundedRect(in: CGRect(x: 0.10 * s, y: 0.10 * s, width: 0.80 * s, height: 0.13 * s), cornerWidth: 0.065 * s, cornerHeight: 0.065 * s)
  for (x, y, r) in [(0.28, 0.22, 0.10), (0.52, 0.26, 0.14), (0.75, 0.21, 0.09)] as [(CGFloat, CGFloat, CGFloat)] {
    p.addPath(circle(x * s, y * s, r * s))
  }
  return p
}
// Полумесяц: большой круг без смещённого круга
func crescent(_ c: CGContext, _ s: CGFloat, _ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, color: CGColor) {
  c.saveGState()
  let cut = CGMutablePath()
  cut.addRect(CGRect(x: -s, y: -s, width: 3 * s, height: 3 * s))
  cut.addPath(circle((cx + r * 0.52) * s, (cy + r * 0.3) * s, r * 0.84 * s))
  c.addPath(cut); c.clip(using: .evenOdd)
  c.setFillColor(color); c.addPath(circle(cx * s, cy * s, r * s)); c.fillPath()
  c.restoreGState()
}
func gearWithHole(_ c: CGContext, _ s: CGFloat, _ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, color: CGColor) {
  let g = gearPath(cx * s, cy * s, r * s)
  g.addPath(circle(cx * s, cy * s, r * 0.36 * s))
  c.setFillColor(color); c.addPath(g); c.fillPath(using: .evenOdd)
}

func drawAppIcon(_ c: CGContext, _ s: CGFloat) {
  let space = CGColorSpace(name: CGColorSpace.sRGB)!
  func grad(_ cols: [CGColor], _ locs: [CGFloat]) -> CGGradient { CGGradient(colorsSpace: space, colors: cols as CFArray, locations: locs)! }
  func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
  func R(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect { CGRect(x: x0 * s, y: y0 * s, width: (x1 - x0) * s, height: (y1 - y0) * s) }

  // Подложка: пастельный градиент лаванда → голубой → мята
  let body = R(0.0977, 0.0977, 0.9023, 0.9023)
  let shape = CGPath(roundedRect: body, cornerWidth: 0.2 * s, cornerHeight: 0.2 * s, transform: nil)
  c.saveGState()
  c.setShadow(offset: CGSize(width: 0, height: -0.015 * s), blur: 0.035 * s, color: rgb(0x1a0308, 0.45))
  c.addPath(shape); c.setFillColor(rgb(0x4e0011)); c.fillPath()
  c.restoreGState()
  c.saveGState(); c.addPath(shape); c.clip()
  c.drawLinearGradient(grad([rgb(0x77112c), rgb(0x670620), rgb(0x4e0011), rgb(0x3b0007)], [0, 0.35, 0.7, 1]), start: P(0.1, 0.9), end: P(0.9, 0.25), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
  
  // Большой персиковый месяц
  func crescentPath(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, cut: (CGFloat, CGFloat, CGFloat)) -> CGPath {
    let full = CGMutablePath(); full.addPath(circle(cx * s, cy * s, r * s))
    return full.subtracting(circle(cut.0 * s, cut.1 * s, cut.2 * s))
  }
  let moon = crescentPath(0.5, 0.49, 0.31, cut: (0.6, 0.6, 0.29))
  c.saveGState()
  c.setShadow(offset: CGSize(width: 0.004 * s, height: -0.014 * s), blur: 0.04 * s, color: rgb(0x2a050f, 0.5))
  c.addPath(moon); c.setFillColor(rgb(0xfde9d4)); c.fillPath()
  c.restoreGState()
  c.saveGState(); c.addPath(moon); c.clip()
  c.drawLinearGradient(grad([rgb(0xfff2e3), rgb(0xfde9d4), rgb(0xf1d6ba)], [0, 0.55, 1]), start: P(0.25, 0.75), end: P(0.7, 0.2), options: [])
  c.restoreGState()

  // Батарейка: стеклянный мятный корпус с белой рамкой
  let shell = CGPath(roundedRect: R(0.355, 0.326, 0.734, 0.601), cornerWidth: 0.045 * s, cornerHeight: 0.045 * s, transform: nil)
  let capR = CGPath(roundedRect: R(0.726, 0.405, 0.764, 0.525), cornerWidth: 0.016 * s, cornerHeight: 0.016 * s, transform: nil)
  c.saveGState()
  c.setShadow(offset: CGSize(width: 0, height: -0.012 * s), blur: 0.035 * s, color: rgb(0x2a050f, 0.45))
  c.addPath(capR); c.setFillColor(rgb(0xf1dcc4)); c.fillPath()
  c.addPath(shell); c.setFillColor(rgb(0xfaeedf)); c.fillPath()
  c.restoreGState()
  let inner = CGPath(roundedRect: R(0.371, 0.342, 0.718, 0.585), cornerWidth: 0.032 * s, cornerHeight: 0.032 * s, transform: nil)
  c.saveGState(); c.addPath(inner); c.clip()
  c.drawLinearGradient(grad([rgb(0xf7e8d5), rgb(0xf0dcc5), rgb(0xe8d0b5)], [0, 0.5, 1]), start: P(0.4, 0.585), end: P(0.7, 0.342), options: [])
  c.restoreGState()

  // Лицо: закрытые глаза и улыбка
  c.setStrokeColor(rgb(0x461f19)); c.setLineWidth(0.0085 * s); c.setLineCap(.round)
  for x in [0.476, 0.581] as [CGFloat] {
    c.addArc(center: P(x, 0.531), radius: 0.027 * s, startAngle: .pi * 1.18, endAngle: .pi * 1.82, clockwise: false); c.strokePath()
  }
  c.addArc(center: P(0.5285, 0.497), radius: 0.022 * s, startAngle: .pi * 1.2, endAngle: .pi * 1.8, clockwise: false); c.strokePath()

  // Полоски заряда
  for (y, x1) in [(0.433, 0.644), (0.403, 0.565), (0.373, 0.52)] as [(CGFloat, CGFloat)] {
    let bar = CGPath(roundedRect: R(0.387, y - 0.0105, x1, y + 0.0105), cornerWidth: 0.0105 * s, cornerHeight: 0.0105 * s, transform: nil)
    c.saveGState(); c.addPath(bar); c.clip()
    c.drawLinearGradient(grad([rgb(0x64382e), rgb(0x3e1d16)], [0, 1]), start: P(0.387, 0), end: P(0.644, 0), options: [])
    c.restoreGState()
  }

  // Маленький мятный месяц на углу батарейки
  let small = crescentPath(0.672, 0.598, 0.058, cut: (0.645, 0.627, 0.051))
  c.saveGState()
  c.setShadow(offset: CGSize(width: 0, height: -0.006 * s), blur: 0.015 * s, color: rgb(0x2a050f, 0.4))
  c.addPath(small); c.setFillColor(rgb(0xfdebd8)); c.fillPath()
  c.restoreGState()
  c.saveGState(); c.addPath(small); c.clip()
  c.drawLinearGradient(grad([rgb(0xfff4e8), rgb(0xf0d8bd)], [0, 1]), start: P(0.62, 0.66), end: P(0.7, 0.53), options: [])
  c.restoreGState()

  // Фиолетовые «Z»: скруглённый жирный шрифт
  let ns = NSGraphicsContext(cgContext: c, flipped: false)
  NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ns
  for (x, y, cap) in [(0.492, 0.669, 0.06), (0.562, 0.705, 0.052), (0.62, 0.733, 0.04), (0.664, 0.761, 0.033)] as [(CGFloat, CGFloat, CGFloat)] {
    let base = NSFont.systemFont(ofSize: cap / 0.72 * s, weight: .black)
    let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: base.pointSize) } ?? base
    let shadow = NSShadow(); shadow.shadowColor = NSColor(srgbRed: 0.16, green: 0.02, blue: 0.06, alpha: 0.6)
    shadow.shadowOffset = NSSize(width: 0, height: -0.004 * s); shadow.shadowBlurRadius = 0.01 * s
    let str = NSAttributedString(string: "Z", attributes: [.font: font, .foregroundColor: NSColor(srgbRed: 0.988, green: 0.914, blue: 0.839, alpha: 1), .shadow: shadow])
    let sz = str.size()
    str.draw(at: NSPoint(x: x * s - sz.width / 2, y: y * s - sz.height / 2))
  }
  NSGraphicsContext.restoreGraphicsState()
  c.restoreGState()
}

// Одноцветный значок для строки меню: macOS сама красит его под тему
func drawMenuGlyph(_ c: CGContext, _ s: CGFloat) {
  let ink = rgb(0x000000)
  crescent(c, s, 0.42, 0.5, 0.42, color: ink)
  gearWithHole(c, s, 0.7, 0.57, 0.22, color: ink)
}

func menuIcon() -> NSImage {
  let img = NSImage(size: NSSize(width: 19, height: 19), flipped: false) { r in
    if let c = NSGraphicsContext.current?.cgContext { drawMenuGlyph(c, r.width) }
    return true
  }
  img.isTemplate = true
  img.accessibilityDescription = "Siesta"
  return img
}

func renderPNG(_ px: Int, _ path: String, _ draw: (CGContext, CGFloat) -> Void) {
  let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  draw(c, CGFloat(px))
  try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
