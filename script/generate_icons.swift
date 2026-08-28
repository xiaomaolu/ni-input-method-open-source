#!/usr/bin/env xcrun swift

import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(
        Data("usage: generate_icons.swift <resource-directory>\n".utf8)
    )
    exit(2)
}

let outputDirectory = URL(
    fileURLWithPath: CommandLine.arguments[1],
    isDirectory: true
)
let fileManager = FileManager.default
try fileManager.createDirectory(
    at: outputDirectory,
    withIntermediateDirectories: true
)

func drawLogo(in context: CGContext, frame: CGRect) {
    context.saveGState()
    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)

    // Draw the supplied 254×213 SVG geometry exactly. Core Graphics uses a
    // bottom-left origin, so flip the source's SVG coordinate system once.
    let sourceSize = CGSize(width: 254, height: 213)
    let scale = min(
        frame.width / sourceSize.width,
        frame.height / sourceSize.height
    )
    let renderedSize = CGSize(
        width: sourceSize.width * scale,
        height: sourceSize.height * scale
    )
    context.translateBy(
        x: frame.midX - renderedSize.width / 2,
        y: frame.midY + renderedSize.height / 2
    )
    context.scaleBy(x: scale, y: -scale)

    let blue = CGColor(
        red: 55.0 / 255.0,
        green: 155.0 / 255.0,
        blue: 254.0 / 255.0,
        alpha: 1
    )
    context.setStrokeColor(blue)
    context.setFillColor(blue)
    context.setLineCap(.round)
    context.setLineJoin(.round)

    let letter = CGMutablePath()
    letter.move(to: CGPoint(x: 22.9243, y: 197.144))
    letter.addCurve(
        to: CGPoint(x: 106.424, y: 14.6439),
        control1: CGPoint(x: -4.19364, y: 91.4146),
        control2: CGPoint(x: 36.9253, y: 10.6428)
    )
    letter.addCurve(
        to: CGPoint(x: 124.924, y: 197.144),
        control1: CGPoint(x: 175.923, y: 18.645),
        control2: CGPoint(x: 172.925, y: 188.643)
    )
    letter.addCurve(
        to: CGPoint(x: 92.4243, y: 100.644),
        control1: CGPoint(x: 76.9233, y: 205.645),
        control2: CGPoint(x: 71.063, y: 137.643)
    )
    letter.addCurve(
        to: CGPoint(x: 201.424, y: 53.6439),
        control1: CGPoint(x: 113.786, y: 63.645),
        control2: CGPoint(x: 201.424, y: 53.6439)
    )
    context.addPath(letter)
    context.setLineWidth(29)
    context.strokePath()

    context.fillEllipse(
        in: CGRect(
            x: 236.998 - 13.5,
            y: 47.0015 - 13.5,
            width: 27,
            height: 27
        )
    )

    let stem = CGMutablePath()
    stem.move(to: CGPoint(x: 236.498, y: 80.5015))
    stem.addCurve(
        to: CGPoint(x: 236.498, y: 197.501),
        control1: CGPoint(x: 242.45, y: 125.585),
        control2: CGPoint(x: 241.175, y: 151.335)
    )
    context.addPath(stem)
    context.setLineWidth(26)
    context.strokePath()
    context.restoreGState()
}

func writePNG(size: Int, to url: URL) throws {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard
        let context = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    else {
        throw CocoaError(.fileWriteUnknown)
    }
    context.clear(CGRect(x: 0, y: 0, width: size, height: size))
    let padding = CGFloat(size) * 0.13
    drawLogo(
        in: context,
        frame: CGRect(x: 0, y: 0, width: size, height: size)
            .insetBy(dx: padding, dy: padding)
    )
    guard
        let image = context.makeImage(),
        let data = NSBitmapImageRep(cgImage: image).representation(
            using: .png,
            properties: [:]
        )
    else {
        throw CocoaError(.fileWriteUnknown)
    }
    try data.write(to: url, options: .atomic)
}

let iconset = outputDirectory.appendingPathComponent(
    "AIIME.iconset",
    isDirectory: true
)
try? fileManager.removeItem(at: iconset)
try fileManager.createDirectory(at: iconset, withIntermediateDirectories: true)

let iconFiles: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]
for (name, size) in iconFiles {
    try writePNG(size: size, to: iconset.appendingPathComponent(name))
}

let iconProcess = Process()
iconProcess.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconProcess.arguments = [
    "-c", "icns",
    iconset.path,
    "-o", outputDirectory.appendingPathComponent("AIIMEAppIcon.icns").path,
]
try iconProcess.run()
iconProcess.waitUntilExit()
guard iconProcess.terminationStatus == 0 else {
    throw CocoaError(.fileWriteUnknown)
}

// macOS 26's input-source picker asks CoreUI for the bundle's named app icon.
// A legacy .icns alone can leave the picker row without an image, so compile a
// real AppIcon asset catalog and ship both Assets.car and the .icns fallback.
let assetCatalog = outputDirectory.appendingPathComponent(
    "AIIMEAssets.xcassets",
    isDirectory: true
)
let appIconSet = assetCatalog.appendingPathComponent(
    "AIIMEAppIcon.appiconset",
    isDirectory: true
)
try? fileManager.removeItem(at: assetCatalog)
try fileManager.createDirectory(
    at: appIconSet,
    withIntermediateDirectories: true
)

let assetImages: [[String: String]] = [
    ["filename": "icon_16x16.png", "idiom": "mac", "scale": "1x", "size": "16x16"],
    ["filename": "icon_16x16@2x.png", "idiom": "mac", "scale": "2x", "size": "16x16"],
    ["filename": "icon_32x32.png", "idiom": "mac", "scale": "1x", "size": "32x32"],
    ["filename": "icon_32x32@2x.png", "idiom": "mac", "scale": "2x", "size": "32x32"],
    ["filename": "icon_128x128.png", "idiom": "mac", "scale": "1x", "size": "128x128"],
    ["filename": "icon_128x128@2x.png", "idiom": "mac", "scale": "2x", "size": "128x128"],
    ["filename": "icon_256x256.png", "idiom": "mac", "scale": "1x", "size": "256x256"],
    ["filename": "icon_256x256@2x.png", "idiom": "mac", "scale": "2x", "size": "256x256"],
    ["filename": "icon_512x512.png", "idiom": "mac", "scale": "1x", "size": "512x512"],
    ["filename": "icon_512x512@2x.png", "idiom": "mac", "scale": "2x", "size": "512x512"],
]
let assetContents: [String: Any] = [
    "images": assetImages,
    "info": ["author": "xcode", "version": 1],
]
let assetContentsData = try JSONSerialization.data(
    withJSONObject: assetContents,
    options: [.prettyPrinted, .sortedKeys]
)
try assetContentsData.write(
    to: appIconSet.appendingPathComponent("Contents.json"),
    options: .atomic
)
for (name, _) in iconFiles {
    try fileManager.copyItem(
        at: iconset.appendingPathComponent(name),
        to: appIconSet.appendingPathComponent(name)
    )
}

let partialInfo = outputDirectory.appendingPathComponent(
    "assetcatalog_generated_info.plist"
)
let assetProcess = Process()
assetProcess.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
assetProcess.arguments = [
    "actool",
    "--compile", outputDirectory.path,
    "--platform", "macosx",
    "--minimum-deployment-target", "14.0",
    "--app-icon", "AIIMEAppIcon",
    "--output-partial-info-plist", partialInfo.path,
    assetCatalog.path,
]
try assetProcess.run()
assetProcess.waitUntilExit()
guard
    assetProcess.terminationStatus == 0,
    fileManager.fileExists(
        atPath: outputDirectory.appendingPathComponent("Assets.car").path
    )
else {
    throw CocoaError(.fileWriteUnknown)
}
try? fileManager.removeItem(at: partialInfo)
try fileManager.removeItem(at: assetCatalog)
try fileManager.removeItem(at: iconset)

let menuIconURL = outputDirectory.appendingPathComponent("AIIMEInputLogo.pdf")
guard let consumer = CGDataConsumer(url: menuIconURL as CFURL) else {
    throw CocoaError(.fileWriteUnknown)
}
var mediaBox = CGRect(x: 0, y: 0, width: 16, height: 16)
guard let pdfContext = CGContext(
    consumer: consumer,
    mediaBox: &mediaBox,
    nil
) else {
    throw CocoaError(.fileWriteUnknown)
}
pdfContext.beginPDFPage(nil)
drawLogo(
    in: pdfContext,
    frame: CGRect(x: 1, y: 1, width: 14, height: 14)
)
pdfContext.endPDFPage()
pdfContext.closePDF()

print("generated=AIIMEAppIcon.icns")
print("generated=Assets.car")
print("generated=AIIMEInputLogo.pdf")
