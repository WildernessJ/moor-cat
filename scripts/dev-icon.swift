// Draws the Debug app icon: the release icon with a "DEV" band across the bottom.
// Run from the repo root: swift scripts/dev-icon.swift
import AppKit

let source = "MoorCat/Assets.xcassets/AppIcon.appiconset"
let target = "MoorCat/Assets.xcassets/AppIcon-Dev.appiconset"
try? FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: true)

for name in ["AppIcon-1024.png", "AppIcon-dark-1024.png"] {
    guard let image = NSImage(contentsOfFile: "\(source)/\(name)") else { fatalError("missing \(name)") }
    let side = 1024
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { fatalError("no bitmap") }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let full = NSRect(x: 0, y: 0, width: side, height: side)
    image.draw(in: full)
    // Kept above the bottom edge: iOS rounds the corners off.
    let band = NSRect(x: 0, y: 150, width: CGFloat(side), height: 200)
    NSColor(calibratedRed: 0.85, green: 0.15, blue: 0.1, alpha: 0.92).setFill()
    band.fill()
    let text = NSAttributedString(string: "DEV", attributes: [
        .font: NSFont.systemFont(ofSize: 150, weight: .heavy),
        .foregroundColor: NSColor.white,
    ])
    let size = text.size()
    text.draw(at: NSPoint(x: (CGFloat(side) - size.width) / 2, y: band.midY - size.height / 2))
    NSGraphicsContext.restoreGraphicsState()
    guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("no png") }
    try! png.write(to: URL(fileURLWithPath: "\(target)/\(name)"))
}
try! FileManager.default.copyItem(atPath: "\(source)/Contents.json", toPath: "\(target)/Contents.json")
