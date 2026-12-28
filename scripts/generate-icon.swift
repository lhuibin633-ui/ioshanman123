#!/usr/bin/env swift
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 纯 CoreGraphics + CoreText + ImageIO 生成无透明通道的 1024x1024 轻漫 AppIcon.png（适用于无界面 macOS CI）
let outputPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "QingMan/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"

let outURL = URL(fileURLWithPath: outputPath)
if FileManager.default.fileExists(atPath: outURL.path) {
    print("AppIcon already exists at \(outputPath), skipping generation.")
    exit(0)
}

let width = 1024
let height = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)

guard let ctx = CGContext(
    data: nil,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: width * 4,
    space: colorSpace,
    bitmapInfo: bitmapInfo.rawValue
) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}

// 1. 深邃夜空紫蓝渐变背景（韩漫条漫现代感）
let bgColors = [
    CGColor(colorSpace: colorSpace, components: [0.094, 0.090, 0.165, 1.0])!, // #18172A
    CGColor(colorSpace: colorSpace, components: [0.169, 0.118, 0.278, 1.0])!, // #2B1E47
    CGColor(colorSpace: colorSpace, components: [0.067, 0.075, 0.125, 1.0])!, // #111320
] as CFArray
if let gradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: 0, y: CGFloat(height)),
        end: CGPoint(x: CGFloat(width), y: 0),
        options: []
    )
}

// 2. 霓虹玫瑰紫光晕
let glowColors = [
    CGColor(colorSpace: colorSpace, components: [0.96, 0.31, 0.48, 0.45])!,
    CGColor(colorSpace: colorSpace, components: [0.49, 0.36, 0.98, 0.0])!,
] as CFArray
if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
    ctx.drawRadialGradient(
        radial,
        startCenter: CGPoint(x: 720, y: 740),
        startRadius: 20,
        endCenter: CGPoint(x: 720, y: 740),
        endRadius: 420,
        options: []
    )
}

// 3. 竖向条漫分镜卡片底板
ctx.saveGState()
let shadowColor = CGColor(colorSpace: colorSpace, components: [0.0, 0.0, 0.0, 0.45])!
ctx.setShadow(offset: CGSize(width: 0, height: -20), blur: 52, color: shadowColor)
let stripRect = CGRect(x: 232, y: 156, width: 560, height: 712)
ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.976, 0.976, 0.992, 1.0])!)
ctx.addPath(CGPath(roundedRect: stripRect, cornerWidth: 84, cornerHeight: 84, transform: nil))
ctx.fillPath()
ctx.restoreGState()

// 上分镜（紫粉渐变）
let topPanel = CGRect(x: 274, y: 516, width: 476, height: 308)
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: topPanel, cornerWidth: 44, cornerHeight: 44, transform: nil))
ctx.clip()
let panelColors = [
    CGColor(colorSpace: colorSpace, components: [0.957, 0.247, 0.435, 1.0])!, // #F43F6F
    CGColor(colorSpace: colorSpace, components: [0.486, 0.298, 0.965, 1.0])!, // #7C4CF6
] as CFArray
if let pGrad = CGGradient(colorsSpace: colorSpace, colors: panelColors, locations: [0.0, 1.0]) {
    ctx.drawLinearGradient(
        pGrad,
        start: CGPoint(x: topPanel.minX, y: topPanel.maxY),
        end: CGPoint(x: topPanel.maxX, y: topPanel.minY),
        options: []
    )
}
ctx.restoreGState()

// 下分镜（深色对话框风）
let bottomPanel = CGRect(x: 274, y: 198, width: 476, height: 290)
ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.118, 0.125, 0.188, 1.0])!)
ctx.addPath(CGPath(roundedRect: bottomPanel, cornerWidth: 44, cornerHeight: 44, transform: nil))
ctx.fillPath()

// 4. 在上分镜居中绘制「漫」字
let font = CTFontCreateWithName("PingFangSC-Semibold" as CFString, 198, nil)
let textColor = CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 1.0])!
let attrs: [CFString: Any] = [
    kCTFontAttributeName: font,
    kCTForegroundColorAttributeName: textColor,
]
let attrString = CFAttributedStringCreate(kCFAllocatorDefault, "漫" as CFString, attrs as CFDictionary)!
let line = CTLineCreateWithAttributedString(attrString)
let glyphBounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
let drawX = topPanel.minX + (topPanel.width - glyphBounds.width) / 2 - glyphBounds.origin.x
let drawY = topPanel.minY + (topPanel.height - glyphBounds.height) / 2 - glyphBounds.origin.y
ctx.textMatrix = .identity
ctx.textPosition = CGPoint(x: drawX, y: drawY)
CTLineDraw(line, ctx)

// 下分镜装饰速度线 & 胶囊
ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.957, 0.247, 0.435, 0.90])!)
ctx.addPath(CGPath(roundedRect: CGRect(x: 326, y: 368, width: 176, height: 28), cornerWidth: 14, cornerHeight: 14, transform: nil))
ctx.fillPath()

ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.85, 0.87, 0.96, 0.45])!)
ctx.addPath(CGPath(roundedRect: CGRect(x: 326, y: 312, width: 344, height: 22), cornerWidth: 11, cornerHeight: 11, transform: nil))
ctx.fillPath()

ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.85, 0.87, 0.96, 0.28])!)
ctx.addPath(CGPath(roundedRect: CGRect(x: 326, y: 262, width: 256, height: 22), cornerWidth: 11, cornerHeight: 11, transform: nil))
ctx.fillPath()

guard let cgImage = ctx.makeImage() else {
    fputs("Failed to render CGImage\n", stderr)
    exit(1)
}

try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let destination = CGImageDestinationCreateWithURL(
    outURL as CFURL,
    UTType.png.identifier as CFString,
    1,
    nil
) else {
    fputs("Failed to create PNG image destination\n", stderr)
    exit(1)
}
CGImageDestinationAddImage(destination, cgImage, nil)
guard CGImageDestinationFinalize(destination) else {
    fputs("Failed to write PNG file\n", stderr)
    exit(1)
}
print("Generated AppIcon at \(outputPath)")
