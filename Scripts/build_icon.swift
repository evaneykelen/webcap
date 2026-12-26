import AppKit
import CoreGraphics
import Foundation
import ImageIO

// Generates a macOS HIG squircle AppIcon.png (1024x1024) and optional AppIcon.icns
// from a square full-bleed source PNG/JPEG.
// Usage: swift Scripts/build_icon.swift <input> <output.png> [output.icns]

guard CommandLine.arguments.count == 3 || CommandLine.arguments.count == 4 else {
    fputs("Usage: swift Scripts/build_icon.swift <input> <output.png> [output.icns]\n", stderr)
    exit(1)
}

let inputURL = URL(fileURLWithPath: CommandLine.arguments[1])
let outputPNGURL = URL(fileURLWithPath: CommandLine.arguments[2])
let outputICNSURL = CommandLine.arguments.count == 4
    ? URL(fileURLWithPath: CommandLine.arguments[3])
    : nil

guard let src = NSImage(contentsOf: inputURL) else {
    fputs("Error: failed to read input image at \(inputURL.path)\n", stderr)
    exit(1)
}

var proposed = CGRect(x: 0, y: 0, width: 1024, height: 1024)
guard let cgSrc = src.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
    fputs("Error: failed to extract CGImage from input.\n", stderr)
    exit(1)
}

let canvasSize = 1024
let iconSize: CGFloat = 824
let inset = (CGFloat(canvasSize) - iconSize) / 2.0
let cornerRadius: CGFloat = 185

guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(
          data: nil,
          width: canvasSize,
          height: canvasSize,
          bitsPerComponent: 8,
          bytesPerRow: canvasSize * 4,
          space: colorSpace,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
      ) else {
    fputs("Error: failed to allocate bitmap context.\n", stderr)
    exit(1)
}

ctx.clear(CGRect(x: 0, y: 0, width: canvasSize, height: canvasSize))

let iconRect = CGRect(x: inset, y: inset, width: iconSize, height: iconSize)
let squircle = CGPath(roundedRect: iconRect,
                      cornerWidth: cornerRadius,
                      cornerHeight: cornerRadius,
                      transform: nil)

// Subtle macOS Dock elevation shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12),
              blur: 28,
              color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28))
ctx.addPath(squircle)
ctx.setFillColor(red: 0.08, green: 0.16, blue: 0.30, alpha: 1.0)
ctx.fillPath()
ctx.restoreGState()

// Clip to squircle and draw source artwork
ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()
ctx.interpolationQuality = .high
ctx.draw(cgSrc, in: iconRect)
ctx.restoreGState()

// Crisp inner hairline rim for glass polish on light and dark Docks
ctx.saveGState()
ctx.addPath(squircle)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
ctx.setLineWidth(2.0)
ctx.strokePath()
ctx.restoreGState()

guard let masterImage = ctx.makeImage() else {
    fputs("Error: failed to create output CGImage.\n", stderr)
    exit(1)
}

func encodePNG(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
        return nil
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        return nil
    }
    return data as Data
}

func resize(_ image: CGImage, size: Int) -> CGImage? {
    guard let rctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: size * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    ) else {
        return nil
    }
    rctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
    rctx.interpolationQuality = .high
    rctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    return rctx.makeImage()
}

func be32(_ v: UInt32) -> Data {
    var b = v.bigEndian
    return Data(bytes: &b, count: 4)
}

guard let masterPNG = encodePNG(masterImage) else {
    fputs("Error: failed to encode master PNG.\n", stderr)
    exit(1)
}

try FileManager.default.createDirectory(at: outputPNGURL.deletingLastPathComponent(),
                                        withIntermediateDirectories: true)
try masterPNG.write(to: outputPNGURL)
print("Wrote \(outputPNGURL.path)")

if let outputICNSURL {
    let specs: [(String, Int)] = [
        ("icp4", 16),
        ("ic11", 32),
        ("icp5", 32),
        ("ic12", 64),
        ("ic07", 128),
        ("ic13", 256),
        ("ic08", 256),
        ("ic14", 512),
        ("ic09", 512),
        ("ic10", 1024),
    ]

    var body = Data()
    for (tag, px) in specs {
        let pngData: Data
        if px == 1024 {
            pngData = masterPNG
        } else {
            guard let scaled = resize(masterImage, size: px),
                  let encoded = encodePNG(scaled) else {
                fputs("Error: failed to generate \(px)x\(px) icon slice.\n", stderr)
                exit(1)
            }
            pngData = encoded
        }
        body.append(Data(tag.utf8))
        body.append(be32(UInt32(8 + pngData.count)))
        body.append(pngData)
    }

    var icns = Data("icns".utf8)
    icns.append(be32(UInt32(8 + body.count)))
    icns.append(body)

    try FileManager.default.createDirectory(at: outputICNSURL.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
    try icns.write(to: outputICNSURL)
    print("Wrote \(outputICNSURL.path) (\(icns.count) bytes)")
}
