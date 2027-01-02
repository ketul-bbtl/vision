// Draws the app icon: the orb, with the same shaders as in the app.
//
//     swift Tools/MakeAppIcon.swift Vision/UI/Orb.swift Vision/Resources/Assets.xcassets/AppIcon.appiconset/icon.png [moment]
//
// `moment` picks another shape of the clouds.

import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count >= 3 else { fatalError("Give Orb.swift and the picture to write") }
let source = try String(contentsOfFile: arguments[1], encoding: .utf8)
let moment = arguments.count > 3 ? Float(arguments[3])! : 31
guard let begin = source.range(of: "shaders = \"\"\"\n"), let end = source.range(of: "\n    \"\"\"", range: begin.upperBound..<source.endIndex) else {
    fatalError("No shaders in \(arguments[1])")
}

let side = 1024
/// The orb leaves room for its glow. This makes the ball itself about four fifths of the icon.
let box = 1140

let device = MTLCreateSystemDefaultDevice()!
let options = MTLCompileOptions()
options.mathMode = .safe
let library = try device.makeLibrary(source: String(source[begin.upperBound..<end.lowerBound]), options: options)
let plan = MTLRenderPipelineDescriptor()
plan.vertexFunction = library.makeFunction(name: "ballVertex")
plan.fragmentFunction = library.makeFunction(name: "ballFragment")
let target = plan.colorAttachments[0]!
target.pixelFormat = .bgra8Unorm
target.isBlendingEnabled = true
target.sourceRGBBlendFactor = .one
target.sourceAlphaBlendFactor = .one
target.destinationRGBBlendFactor = .oneMinusSourceAlpha
target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
let pipeline = try device.makeRenderPipelineState(descriptor: plan)

let canvas = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: box, height: box, mipmapped: false)
canvas.usage = .renderTarget
canvas.storageMode = .managed
let texture = device.makeTexture(descriptor: canvas)!
let pass = MTLRenderPassDescriptor()
pass.colorAttachments[0].texture = texture
pass.colorAttachments[0].loadAction = .clear
pass.colorAttachments[0].storeAction = .store
pass.colorAttachments[0].clearColor = MTLClearColor(red: 1, green: 1, blue: 1, alpha: 1)

// In the order of `Look` in the shaders: time, level, scatter, mark, dim, trouble, size, dark.
let look: [Float] = [moment, 0.3, 0, 0, 0, 0, Float(box), 0]
let commands = device.makeCommandQueue()!.makeCommandBuffer()!
let encoder = commands.makeRenderCommandEncoder(descriptor: pass)!
encoder.setRenderPipelineState(pipeline)
encoder.setFragmentBytes(look, length: look.count * MemoryLayout<Float>.stride, index: 0)
encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
encoder.endEncoding()
let copy = commands.makeBlitCommandEncoder()!
copy.synchronize(resource: texture)
copy.endEncoding()
commands.commit()
commands.waitUntilCompleted()

var pixels = [UInt8](repeating: 0, count: side * side * 4)
let margin = (box - side) / 2
texture.getBytes(&pixels, bytesPerRow: side * 4, from: MTLRegionMake2D(margin, margin, side, side), mipmapLevel: 0)
// Without an alpha channel, which the App Store does not accept in an icon.
let layout = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
let picture = CGImage(
    width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: layout,
    provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent
)!
let file = CGImageDestinationCreateWithURL(URL(fileURLWithPath: arguments[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(file, picture, nil)
guard CGImageDestinationFinalize(file) else { fatalError("Could not write the picture") }
