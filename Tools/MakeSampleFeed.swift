// Draws the video used by the simulated glasses: a person looking along a goods-in bench,
// past two cartons, an invoice and a carton the ERP does not know.
//
//   swift Tools/MakeSampleFeed.swift | ffmpeg -y -f rawvideo -pixel_format bgra \
//     -video_size 720x1280 -framerate 24 -i - -c:v libx265 -tag:v hvc1 \
//     -pix_fmt yuv420p -crf 24 -an Vision/Resources/SampleFeed.mp4

import AppKit
import CoreGraphics
import Foundation

let frameWidth = 720, frameHeight = 1280, fps = 24.0
let world = CGSize(width: 4600, height: 1900)

// MARK: - EAN-13

func ean13Modules(_ code: String) -> [Bool] {
    let l = ["0001101", "0011001", "0010011", "0111101", "0100011", "0110001", "0101111", "0111011", "0110111", "0001011"]
    let parity = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG", "LGGLLG", "LGGGLL", "LGLGLG", "LGLGGL", "LGGLGL"]
    let digits = code.compactMap(\.wholeNumberValue)
    precondition(digits.count == 13)
    let sum = digits.prefix(12).enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 1 : 3) }
    precondition((10 - sum % 10) % 10 == digits[12], "Bad check digit in \(code)")
    func flip(_ s: String) -> String { String(s.map { $0 == "0" ? "1" : "0" }) }
    var bits = "101"
    for (i, side) in parity[digits[0]].enumerated() {
        let d = l[digits[i + 1]]
        bits += side == "L" ? d : String(flip(d).reversed())
    }
    bits += "01010"
    for i in 7...12 { bits += flip(l[digits[i]]) }
    bits += "101"
    return bits.map { $0 == "1" }
}

// MARK: - Drawing helpers (top-left origin)

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight = .regular, _ c: NSColor = color(0x16181A), right: CGFloat? = nil) {
    let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: c])
    a.draw(at: NSPoint(x: right.map { $0 - a.size().width } ?? x, y: y))
}

func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: NSColor) {
    c.setFill()
    NSRect(x: x, y: y, width: w, height: h).fill()
}

func barcode(_ code: String, _ x: CGFloat, _ y: CGFloat, module: CGFloat, height: CGFloat) {
    for (i, on) in ean13Modules(code).enumerated() where on {
        rect(x + CGFloat(i) * module, y, module, height, color(0x101112))
    }
    text(code, x + 4, y + height + 6, 24, .medium)
}

func withShadow(_ blur: CGFloat, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow()
    s.shadowBlurRadius = blur
    s.shadowOffset = NSSize(width: 0, height: -blur * 0.4)
    s.shadowColor = color(0x000000, 0.35)
    s.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

func carton(_ x: CGFloat, _ y: CGFloat, name: String, spec: String, sku: String, code: String) {
    withShadow(40) { rect(x, y, 860, 980, color(0xB98E60)) }
    rect(x, y + 60, 860, 92, color(0xC9A67C))
    rect(x, y + 60, 860, 2, color(0x9C774E))
    rect(x, y + 150, 860, 2, color(0x9C774E))
    withShadow(6) { rect(x + 130, y + 300, 600, 520, .white) }
    text(name, x + 165, y + 330, 44, .bold)
    text(spec, x + 165, y + 388, 30)
    rect(x + 165, y + 446, 530, 3, color(0x16181A))
    text("SKU", x + 165, y + 466, 22, .regular, color(0x666B70))
    text(sku, x + 225, y + 462, 28, .semibold)
    barcode(code, x + 200, y + 530, module: 4.6, height: 200)
}

func invoice(_ x: CGFloat, _ y: CGFloat) {
    withShadow(18) { rect(x, y, 900, 1270, .white) }
    text("Meridian Industrial Supplies", x + 60, y + 60, 40, .bold)
    text("Plot 14, Phase 2, GIDC Estate", x + 60, y + 114, 24, .regular, color(0x555A5F))
    text("TAX INVOICE", x + 60, y + 190, 26, .semibold)
    text("Invoice No.", x + 60, y + 246, 26, .regular, color(0x555A5F))
    text("INV-2025-1042", x + 60, y + 280, 50, .bold)
    rect(x + 60, y + 380, 780, 3, color(0x16181A))
    let rows = [("Ball valve, brass, 25 mm", "40", "24,800.00"), ("Pressure gauge, 0-10 bar", "15", "11,250.00"), ("PTFE thread tape, 19 mm", "110", "4,950.00")]
    for (i, row) in rows.enumerated() {
        let ry = y + 410 + CGFloat(i) * 64
        text(row.0, x + 60, ry, 27)
        text(row.1, 0, ry, 27, right: x + 600)
        text(row.2, 0, ry, 27, right: x + 840)
        rect(x + 60, ry + 48, 780, 1, color(0xC8CCD0))
    }
    text("Subtotal", x + 480, y + 640, 26); text("41,000.00", 0, y + 640, 26, right: x + 840)
    text("GST 18%", x + 480, y + 684, 26); text("7,380.00", 0, y + 684, 26, right: x + 840)
    text("Total", x + 480, y + 736, 34, .bold); text("48,380.00", 0, y + 736, 34, .bold, right: x + 840)
}

// MARK: - The bench

let canvas = CGContext(data: nil, width: Int(world.width), height: Int(world.height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!
canvas.translateBy(x: 0, y: world.height)
canvas.scaleBy(x: 1, y: -1)
NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: true)
rect(0, 0, world.width, world.height, color(0x8D9295))
var rng = SystemRandomNumberGenerator()
for _ in 0..<9000 {
    let v = CGFloat.random(in: 0...1, using: &rng)
    rect(.random(in: 0...world.width), .random(in: 0...world.height), .random(in: 20...160), 1, color(v > 0.5 ? 0xFFFFFF : 0x000000, 0.05))
}
rect(0, 1560, world.width, 340, color(0x565B5F))
rect(0, 1556, world.width, 6, color(0x3F4346))
carton(180, 360, name: "Ball valve 25 mm", spec: "Brass, full bore, BSP", sku: "BV-025-BR", code: "8901234500019")
invoice(1240, 200)
carton(2380, 400, name: "Pressure gauge", spec: "0-10 bar, 63 mm dial", sku: "PG-010-63", code: "8901234500026")
carton(3480, 380, name: "Hose clamp 32 mm", spec: "Stainless, pack of 10", sku: "HC-032-SS", code: "8901234599990")
let bench = canvas.makeImage()!

// MARK: - Where the wearer looks

struct Look { var t, x, y, zoom: Double }
let looks: [Look] = [
    .init(t: 0.0, x: 640, y: 1000, zoom: 0.72), .init(t: 1.6, x: 600, y: 960, zoom: 0.80),
    .init(t: 2.6, x: 610, y: 950, zoom: 1.02), .init(t: 7.6, x: 615, y: 955, zoom: 1.04),
    .init(t: 9.0, x: 1640, y: 820, zoom: 0.78), .init(t: 10.0, x: 1640, y: 640, zoom: 0.98),
    .init(t: 16.0, x: 1650, y: 650, zoom: 1.00),
    .init(t: 17.4, x: 2800, y: 960, zoom: 0.82), .init(t: 18.4, x: 2810, y: 990, zoom: 1.02),
    .init(t: 23.4, x: 2815, y: 995, zoom: 1.03),
    .init(t: 24.8, x: 3900, y: 960, zoom: 0.82), .init(t: 25.8, x: 3910, y: 970, zoom: 1.02),
    .init(t: 30.0, x: 3912, y: 975, zoom: 1.03), .init(t: 32.0, x: 640, y: 1000, zoom: 0.72),
]

func look(at t: Double) -> Look {
    guard let i = looks.lastIndex(where: { $0.t <= t }), i + 1 < looks.count else { return looks.last! }
    let a = looks[i], b = looks[i + 1]
    let p = (t - a.t) / (b.t - a.t), e = p * p * (3 - 2 * p)
    return Look(t: t, x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e, zoom: a.zoom + (b.zoom - a.zoom) * e)
}

let bytesPerRow = frameWidth * 4
let frame = CGContext(data: nil, width: frameWidth, height: frameHeight, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: space, bitmapInfo: info)!
frame.interpolationQuality = .medium
let out = FileHandle.standardOutput
for n in 0..<Int(looks.last!.t * fps) {
    let t = Double(n) / fps, l = look(at: t)
    let next = look(at: t + 1 / fps)
    // A fast head turn smears the picture, as it does on real glasses.
    let speed = hypot(next.x - l.x, next.y - l.y) * l.zoom
    let smears = speed > 6 ? 5 : 1
    for s in 0..<smears {
        let f = Double(s) / Double(smears)
        let x = l.x + (next.x - l.x) * f + sin(t * 1.9) * 5 + sin(t * 5.3) * 1.6
        let y = l.y + (next.y - l.y) * f + cos(t * 1.5) * 5 + cos(t * 6.1) * 1.4
        frame.saveGState()
        frame.setAlpha(1 / CGFloat(s + 1))
        frame.translateBy(x: CGFloat(frameWidth) / 2, y: CGFloat(frameHeight) / 2)
        frame.rotate(by: CGFloat(sin(t * 0.8) * 0.02))
        frame.scaleBy(x: l.zoom, y: l.zoom)
        frame.translateBy(x: -x, y: -(world.height - y))
        frame.draw(bench, in: CGRect(origin: .zero, size: world))
        frame.restoreGState()
    }
    out.write(Data(bytes: frame.data!, count: bytesPerRow * frameHeight))
}
