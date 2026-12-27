#!/usr/bin/env swift
// Renders the 1024x1024 app icon using CoreGraphics (runs on macOS runners).
// Usage: swift Scripts/make-icon.swift <output.png>
//
// App Store validation rejects an app icon that carries an alpha channel
// (ITMS-90717) even when every pixel is opaque, because the rule is about the
// file's colour type, not its appearance. Rendering into an opaque RGBX bitmap
// (CGImageAlphaInfo.noneSkipLast) keeps the PNG at colour type 2 (truecolour,
// no alpha). The script verifies the PNG header before exiting so a regression
// fails CI instead of failing the upload.
import AppKit
import CoreGraphics
import Foundation

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"
let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()

/// Opaque bitmap: R, G, B plus one unused byte per pixel and no alpha channel.
func makeOpaqueContext() -> CGContext {
    guard let context = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else {
        fatalError("Could not create bitmap context")
    }
    return context
}

let context = makeOpaqueContext()

// Background: deep navy gradient.
let gradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [
        CGColor(red: 0.07, green: 0.11, blue: 0.20, alpha: 1),
        CGColor(red: 0.10, green: 0.16, blue: 0.30, alpha: 1)
    ] as CFArray,
    locations: [0, 1]
)!
context.drawLinearGradient(
    gradient,
    start: CGPoint(x: 0, y: size),
    end: CGPoint(x: size, y: 0),
    options: []
)

// Subtle dot grid.
context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.05))
for x in stride(from: 64, to: size, by: 128) {
    for y in stride(from: 64, to: size, by: 128) {
        context.fillEllipse(in: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
    }
}

// Orchestration graph: three nodes joined by a line.
let nodes: [CGPoint] = [
    CGPoint(x: 280, y: 740),
    CGPoint(x: 512, y: 512),
    CGPoint(x: 744, y: 284)
]
let nodeRadius: CGFloat = 84

context.setStrokeColor(CGColor(red: 0.949, green: 0.420, blue: 0.157, alpha: 1))
context.setLineWidth(36)
context.setLineCap(.round)
context.move(to: nodes[0])
context.addLine(to: nodes[1])
context.addLine(to: nodes[2])
context.strokePath()

context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
context.fillEllipse(in: CGRect(x: nodes[0].x - nodeRadius, y: nodes[0].y - nodeRadius, width: nodeRadius * 2, height: nodeRadius * 2))
context.fillEllipse(in: CGRect(x: nodes[2].x - nodeRadius, y: nodes[2].y - nodeRadius, width: nodeRadius * 2, height: nodeRadius * 2))

let centreRadius: CGFloat = 112
context.setFillColor(CGColor(red: 0.949, green: 0.420, blue: 0.157, alpha: 1))
context.fillEllipse(in: CGRect(x: nodes[1].x - centreRadius, y: nodes[1].y - centreRadius, width: centreRadius * 2, height: centreRadius * 2))

// Check mark inside the centre node.
context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
context.setLineWidth(28)
context.setLineCap(.round)
context.setLineJoin(.round)
context.move(to: CGPoint(x: 456, y: 512))
context.addLine(to: CGPoint(x: 494, y: 476))
context.addLine(to: CGPoint(x: 566, y: 552))
context.strokePath()

guard let image = context.makeImage() else { fatalError("Could not render image") }

// Flatten into a second opaque context so no alpha channel can survive the
// trip through NSBitmapImageRep.
let flattened = makeOpaqueContext()
flattened.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
guard let flatImage = flattened.makeImage() else { fatalError("Could not flatten image") }

let rep = NSBitmapImageRep(cgImage: flatImage)
guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("Could not encode PNG") }
try png.write(to: URL(fileURLWithPath: outputPath))

// Verify the PNG IHDR: byte 25 is the colour type (2 = RGB, 6 = RGBA).
let bytes = [UInt8](png.prefix(26))
let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
guard bytes.count == 26, Array(bytes[0..<8]) == signature, Array(bytes[12..<16]) == Array("IHDR".utf8) else {
    fatalError("Wrote \(outputPath) but it is not a PNG with an IHDR chunk")
}
let colorType = bytes[25]
guard colorType == 2 else {
    fatalError("App icon PNG has colour type \(colorType); expected 2 (RGB, no alpha). Colour type 6 triggers ITMS-90717.")
}
print("Wrote \(outputPath) (\(size)x\(size), PNG colour type 2 = RGB, no alpha channel)")