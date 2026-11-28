// アプリアイコンを描画して PNG (1024x1024) を書き出す。
// usage: swift scripts/make-icon.swift <out.png>
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.dropFirst().first ?? "icon.png"

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

func roundedRect(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

// macOS のアイコングリッド: 1024 キャンバスに 824 の本体
let body = CGRect(x: 100, y: 100, width: 824, height: 824)

// 本体の影
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.28))
ctx.addPath(roundedRect(body, 185))
ctx.setFillColor(color(0xffffff))
ctx.fillPath()
ctx.restoreGState()

// 本体の背景（淡いグラデーション）
ctx.saveGState()
ctx.addPath(roundedRect(body, 185))
ctx.clip()
let bg = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                    colors: [color(0xf4f7fb), color(0xdfe6ef)] as CFArray,
                    locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])

// ドットグリッド
ctx.setFillColor(color(0x9aa8ba, 0.45))
var gx = body.minX + 46
while gx < body.maxX {
    var gy = body.minY + 46
    while gy < body.maxY {
        ctx.fillEllipse(in: CGRect(x: gx - 5, y: gy - 5, width: 10, height: 10))
        gy += 68
    }
    gx += 68
}
ctx.restoreGState()

// 図のブロック（青・緑）と矢印
func block(_ r: CGRect, _ fill: UInt32) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: color(0x000000, 0.18))
    ctx.addPath(roundedRect(r, 30))
    ctx.setFillColor(color(fill))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(roundedRect(r, 30))
    ctx.setStrokeColor(color(0x000000, 0.08))
    ctx.setLineWidth(4)
    ctx.strokePath()
}

let blue = CGRect(x: 190, y: 600, width: 250, height: 170)
let green = CGRect(x: 190, y: 250, width: 250, height: 170)
block(blue, 0xc2e0ff)
block(green, 0xc8f0c8)

// 青 → 緑 の矢印
ctx.setStrokeColor(color(0x55606e))
ctx.setFillColor(color(0x55606e))
ctx.setLineWidth(16)
ctx.setLineCap(.round)
ctx.move(to: CGPoint(x: blue.midX, y: blue.minY - 16))
ctx.addLine(to: CGPoint(x: green.midX, y: green.maxY + 52))
ctx.strokePath()
ctx.move(to: CGPoint(x: green.midX, y: green.maxY + 14))
ctx.addLine(to: CGPoint(x: green.midX - 36, y: green.maxY + 66))
ctx.addLine(to: CGPoint(x: green.midX + 36, y: green.maxY + 66))
ctx.closePath()
ctx.fillPath()

// 手前の黄色い付箋（少し傾けて、角を折る）
ctx.saveGState()
ctx.translateBy(x: 650, y: 470)
ctx.rotate(by: -0.10)
let note = CGRect(x: -200, y: -210, width: 400, height: 420)
let fold: CGFloat = 80

let notePath = CGMutablePath()
notePath.move(to: CGPoint(x: note.minX, y: note.maxY))
notePath.addLine(to: CGPoint(x: note.maxX, y: note.maxY))
notePath.addLine(to: CGPoint(x: note.maxX, y: note.minY + fold))
notePath.addLine(to: CGPoint(x: note.maxX - fold, y: note.minY))
notePath.addLine(to: CGPoint(x: note.minX, y: note.minY))
notePath.closeSubpath()

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 26, color: color(0x000000, 0.28))
ctx.addPath(notePath)
ctx.setFillColor(color(0xffe27a))
ctx.fillPath()
ctx.restoreGState()

// 付箋の上部の帯（のり部分）
ctx.saveGState()
ctx.addPath(notePath)
ctx.clip()
ctx.setFillColor(color(0xffd54a))
ctx.fill(CGRect(x: note.minX, y: note.maxY - 70, width: note.width, height: 70))
ctx.restoreGState()

// 折り返し
let flap = CGMutablePath()
flap.move(to: CGPoint(x: note.maxX, y: note.minY + fold))
flap.addLine(to: CGPoint(x: note.maxX - fold, y: note.minY + fold))
flap.addLine(to: CGPoint(x: note.maxX - fold, y: note.minY))
flap.closeSubpath()
ctx.addPath(flap)
ctx.setFillColor(color(0xe9bf3c))
ctx.fillPath()

// 手書き風の行
ctx.setStrokeColor(color(0x8a6a12, 0.55))
ctx.setLineWidth(18)
ctx.setLineCap(.round)
for (i, w) in [260.0, 300.0, 200.0].enumerated() {
    let y = note.maxY - 140 - CGFloat(i) * 70
    ctx.move(to: CGPoint(x: note.minX + 50, y: y))
    ctx.addLine(to: CGPoint(x: note.minX + 50 + w, y: y))
    ctx.strokePath()
}

// ピン
ctx.setShadow(offset: CGSize(width: 0, height: -5), blur: 8, color: color(0x000000, 0.35))
ctx.setFillColor(color(0xe5484d))
ctx.fillEllipse(in: CGRect(x: -34, y: note.maxY - 62, width: 68, height: 68))
ctx.setShadow(offset: .zero, blur: 0, color: nil)
ctx.setFillColor(color(0xffffff, 0.45))
ctx.fillEllipse(in: CGRect(x: -16, y: note.maxY - 30, width: 22, height: 22))
ctx.restoreGState()

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
