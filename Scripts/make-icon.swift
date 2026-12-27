#!/usr/bin/env swift
// Renders the 1024x1024 app icon using CoreGraphics (runs on macOS runners).
// Usage: swift Scripts/make-icon.swift <output.png>
import AppKit
import CoreGraphics
import Foundation

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"
let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()

guard let context = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fatalError("Could not create bitmap context")
}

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
let rep = NSBitmapImageRep(cgImage: image)
guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("Could not encode PNG") }
try png.write(to: URL(fileURLWithPath: outputPath))
print("Wrote \(outputPath) (\(size)x\(size))")
