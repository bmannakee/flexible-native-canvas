#!/usr/bin/env swift
import Foundation
import AppKit
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 4 else {
    fputs("Usage: make-icns.swift <input-image> <out-png-1024> <out-icns>\n", stderr)
    exit(1)
}

let inputURL = URL(fileURLWithPath: args[1])
let outPNGURL = URL(fileURLWithPath: args[2])
let outICNSURL = URL(fileURLWithPath: args[3])

guard let nsImg = NSImage(contentsOf: inputURL),
      let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("Failed to load input image at \(inputURL.path)\n", stderr)
    exit(1)
}

let srcW = cgImg.width
let srcH = cgImg.height

// Sample source pixels to detect the exact bevel border bounds of the squircle
var rgba = [UInt8](repeating: 0, count: srcW * srcH * 4)
let cs = CGColorSpaceCreateDeviceRGB()
guard let probeCtx = CGContext(
    data: &rgba, width: srcW, height: srcH,
    bitsPerComponent: 8, bytesPerRow: srcW * 4, space: cs,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { exit(1) }
probeCtx.draw(cgImg, in: CGRect(x: 0, y: 0, width: srcW, height: srcH))

func luma(_ x: Int, _ y: Int) -> Double {
    let idx = (y * srcW + x) * 4
    return 0.299 * Double(rgba[idx]) + 0.587 * Double(rgba[idx + 1]) + 0.114 * Double(rgba[idx + 2])
}

let midX = srcW / 2
let midY = srcH / 2
let bgLuma = luma(8, 8)
let thresh = bgLuma + 14.0

var leftEdge = 100
for x in 10..<(srcW / 3) {
    if luma(x, midY) > thresh { leftEdge = x; break }
}
var rightEdge = srcW - 100
for x in stride(from: srcW - 10, through: (srcW * 2) / 3, by: -1) {
    if luma(x, midY) > thresh { rightEdge = x; break }
}
var topEdge = 100
for y in 10..<(srcH / 3) {
    if luma(midX, y) > thresh { topEdge = y; break }
}
var bottomEdge = srcH - 100
for y in stride(from: srcH - 10, through: (srcH * 2) / 3, by: -1) {
    if luma(midX, y) > thresh { bottomEdge = y; break }
}

// Slight 2px inset into the bevel so zero dark exterior background leaks around the mask edge
let cropRect = CGRect(
    x: leftEdge + 2,
    y: topEdge + 2,
    width: max(200, (rightEdge - leftEdge) - 4),
    height: max(200, (bottomEdge - topEdge) - 4)
)
print("Detected squircle crop rect: \(cropRect)")

guard let cropped = cgImg.cropping(to: cropRect) else {
    fputs("Failed to crop source image\n", stderr)
    exit(1)
}

// Render onto Apple HIG 1024x1024 transparent canvas (824x824 continuous squircle centered + subtle Dock shadow)
let canvasSize = 1024
let iconInset: CGFloat = 100.0
let iconRect = CGRect(x: iconInset, y: iconInset, width: CGFloat(canvasSize) - iconInset * 2, height: CGFloat(canvasSize) - iconInset * 2)

// Continuous superellipse-like rounded rect path (Apple macOS squircle geometry)
let squirclePath = NSBezierPath(roundedRect: iconRect, xRadius: 185, yRadius: 185)

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: canvasSize,
    pixelsHigh: canvasSize,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

NSGraphicsContext.saveGraphicsState()
let gctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = gctx
let ctx = gctx.cgContext
ctx.interpolationQuality = .high

// 1. Subtle soft Dock shadow behind the squircle
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45))
NSColor(srgbRed: 0.04, green: 0.07, blue: 0.13, alpha: 1.0).setFill()
squirclePath.fill()
ctx.restoreGState()

// 2. Clip strictly to Apple macOS squircle and draw cropped artwork
ctx.saveGState()
squirclePath.addClip()
ctx.draw(cropped, in: iconRect)

// 3. Crisp 2px translucent glass inner rim highlight
let rimPath = NSBezierPath(roundedRect: iconRect.insetBy(dx: 1.5, dy: 1.5), xRadius: 183.5, yRadius: 183.5)
rimPath.lineWidth = 3.0
NSColor(srgbRed: 0.52, green: 0.78, blue: 0.98, alpha: 0.28).setStroke()
rimPath.stroke()
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()

// Save transparent 1024x1024 master PNG
try FileManager.default.createDirectory(at: outPNGURL.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode master PNG\n", stderr)
    exit(1)
}
try pngData.write(to: outPNGURL)
print("Wrote transparent master icon: \(outPNGURL.path)")

// Pack standard Apple macOS .icns container directly with all 11 PNG icon representations
let icnsEntries: [(tag: String, px: Int)] = [
    ("icp4", 16),
    ("ic11", 32),   // 16x16@2x
    ("icp5", 32),
    ("ic12", 64),   // 32x32@2x
    ("icp6", 64),
    ("ic07", 128),
    ("ic13", 256),  // 128x128@2x
    ("ic08", 256),
    ("ic14", 512),  // 256x256@2x
    ("ic09", 512),
    ("ic10", 1024)  // 512x512@2x
]

guard let masterCG = rep.cgImage else { exit(1) }

func appendBigEndianUInt32(_ value: UInt32, to data: inout Data) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

var body = Data()
var cachedPNGBySize: [Int: Data] = [1024: pngData]

for (tag, px) in icnsEntries {
    let chunkPNG: Data
    if let existing = cachedPNGBySize[px] {
        chunkPNG = existing
    } else {
        let subRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: px,
            pixelsHigh: px,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        let sctx = NSGraphicsContext(bitmapImageRep: subRep)!
        NSGraphicsContext.current = sctx
        sctx.cgContext.interpolationQuality = .high
        sctx.cgContext.draw(masterCG, in: CGRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        guard let d = subRep.representation(using: .png, properties: [:]) else {
            fputs("Failed to encode \(px)x\(px) PNG\n", stderr)
            exit(1)
        }
        cachedPNGBySize[px] = d
        chunkPNG = d
    }

    body.append(contentsOf: tag.utf8)
    appendBigEndianUInt32(UInt32(8 + chunkPNG.count), to: &body)
    body.append(chunkPNG)
}

var icnsData = Data()
icnsData.append(contentsOf: "icns".utf8)
appendBigEndianUInt32(UInt32(8 + body.count), to: &icnsData)
icnsData.append(body)

try FileManager.default.createDirectory(at: outICNSURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try icnsData.write(to: outICNSURL)
print("Wrote macOS AppIcon.icns (\(icnsData.count) bytes): \(outICNSURL.path)")
