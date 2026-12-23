// Makes the App Store screenshots from plain iPhone 17 captures of the app.
//
//   swift Tools/MakeStoreScreenshots.swift AppStore/captures AppStore/screenshots
//
// The result is 1320 × 2868 without transparency, the size App Store Connect takes for the
// large iPhone display.

import AppKit
import SwiftUI

let size = CGSize(width: 1320, height: 2868)
let paper = Color(red: 0xEE / 255, green: 0xF1 / 255, blue: 0xF2 / 255)
let ink = Color(red: 0x14 / 255, green: 0x18 / 255, blue: 0x1B / 255)
let marker = Color(red: 1, green: 0xE1 / 255, blue: 0x4A / 255)

struct Shot {
    let file: String
    let capture: String
    /// Words between asterisks are marked.
    let lines: [String]
    var ground = paper
    var text = ink
    var mark = marker
    var markedText = ink
}

let shots = [
    Shot(file: "1-product", capture: "product", lines: ["Scan a product.", "*See stock and price.*"]),
    Shot(file: "2-invoice", capture: "invoice", lines: ["Point at an invoice.", "*Know what is due.*"], ground: marker, mark: ink, markedText: marker),
    Shot(file: "3-question", capture: "question", lines: ["Ask out loud.", "*Hear the answer.*"], ground: ink, text: .white),
    Shot(file: "4-camera", capture: "camera", lines: ["Pull the details down.", "*Keep scanning.*"]),
    Shot(file: "5-start", capture: "start", lines: ["Use your glasses", "or *your iPhone.*"], ground: marker, mark: ink, markedText: marker),
]

struct Line: View {
    let parts: [(text: String, isMarked: Bool)]
    let shot: Shot

    init(_ line: String, in shot: Shot) {
        parts = line.components(separatedBy: "*").enumerated().map { ($1, $0 % 2 == 1) }.filter { !$0.0.isEmpty }
        self.shot = shot
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(parts.indices, id: \.self) { i in
                let part = parts[i]
                Text(part.text)
                    .foregroundStyle(part.isMarked ? shot.markedText : shot.text)
                    .padding(.horizontal, part.isMarked ? 22 : 0)
                    .background {
                        if part.isMarked {
                            RoundedRectangle(cornerRadius: 14).fill(shot.mark).padding(.vertical, 4)
                        }
                    }
                    // The words line up with the line above; only the mark sticks out.
                    .padding(.leading, part.isMarked && i == 0 ? -22 : 0)
            }
        }
        .font(.system(size: 112, weight: .semibold))
        .tracking(-2.5)
        .lineLimit(1)
        .fixedSize()
    }
}

struct Page: View {
    let shot: Shot
    let screen: NSImage

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(shot.lines, id: \.self) { Line($0, in: shot) }
            }
            .frame(width: 1040, alignment: .leading)
            .frame(height: 560, alignment: .center)
            .padding(.top, 60)

            Image(nsImage: screen)
                .resizable()
                .interpolation(.high)
                .frame(width: 980, height: 980 * 2622 / 1206)
                .clipShape(RoundedRectangle(cornerRadius: 134, style: .continuous))
                .padding(22)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 156, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 156, style: .continuous)
                        .strokeBorder(Color(white: shot.ground == ink ? 0.42 : 0.28), lineWidth: 5)
                }
                .shadow(color: .black.opacity(shot.ground == ink ? 0 : 0.2), radius: 44, y: 26)
            Spacer(minLength: 0)
        }
        .frame(width: size.width, height: size.height)
        .background(shot.ground)
    }
}

@MainActor func make() throws {
    let from = URL(filePath: CommandLine.arguments[1]), to = URL(filePath: CommandLine.arguments[2])
    for shot in shots {
        guard let screen = NSImage(contentsOf: from.appending(path: shot.capture + ".png")) else { fatalError("No \(shot.capture).png") }
        let renderer = ImageRenderer(content: Page(shot: shot, screen: screen).environment(\.colorScheme, .light))
        renderer.scale = 1
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        // App Store Connect refuses images with an alpha channel.
        guard let image = renderer.cgImage,
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { fatalError("Could not draw \(shot.file)") }
        context.draw(image, in: CGRect(origin: .zero, size: size))
        let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: to.appending(path: shot.file + ".png"))
    }
}

try MainActor.assumeIsolated { try make() }
