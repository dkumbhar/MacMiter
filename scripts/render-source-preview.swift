// Render a synthetic walkthrough with dummy data. No desktop or screen capture is used.
// Usage: swift scripts/render-source-preview.swift docs/media
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

private let width = 1040
private let height = 618
private let ink: UInt32 = 0xF3F8FF
private let muted: UInt32 = 0xA9BDD7
private let accent: UInt32 = 0xA2D9FF

private func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

private func box(_ c: CGContext, _ r: CGRect, fill: UInt32, radius: CGFloat = 8,
                 border: UInt32? = nil, alpha: CGFloat = 1) {
    let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
    c.addPath(path); c.setFillColor(color(fill, alpha: alpha)); c.fillPath()
    if let border { c.addPath(path); c.setStrokeColor(color(border)); c.setLineWidth(1); c.strokePath() }
}

private func text(_ c: CGContext, _ value: String, _ x: CGFloat, _ y: CGFloat,
                  _ size: CGFloat, _ hex: UInt32 = ink, bold: Bool = false) {
    let font = CTFontCreateWithName((bold ? "HelveticaNeue-Bold" : "HelveticaNeue-Medium") as CFString, size, nil)
    let attributes = [kCTFontAttributeName as String: font, kCTForegroundColorAttributeName as String: color(hex)] as CFDictionary
    guard let attributed = CFAttributedStringCreate(nil, value as CFString, attributes) else { return }
    c.saveGState(); defer { c.restoreGState() }
    c.translateBy(x: x, y: y); c.scaleBy(x: 1, y: -1)
    c.textPosition = .zero
    CTLineDraw(CTLineCreateWithAttributedString(attributed), c)
}

private func desktopWindow(_ c: CGContext, _ frame: CGRect, title: String, details: [String], tint: UInt32) {
    box(c, frame.offsetBy(dx: 0, dy: 5), fill: 0x030815, radius: 13, alpha: 0.44)
    box(c, frame, fill: 0x202D43, radius: 13, border: 0x456181)
    box(c, CGRect(x: frame.minX + 8, y: frame.minY + 8, width: frame.width - 16, height: 29), fill: 0x172237, radius: 6)
    for (index, hex): (Int, UInt32) in [0xFF8C8C, 0xFFC76E, 0x9AE1AA].enumerated() {
        box(c, CGRect(x: frame.minX + 17 + CGFloat(index * 13), y: frame.minY + 18, width: 7.5, height: 7.5), fill: hex, radius: 3.75)
    }
    text(c, title, frame.minX + 67, frame.minY + 28, 14, bold: true)
    box(c, CGRect(x: frame.minX + 19, y: frame.minY + 55, width: frame.width - 38, height: 52), fill: tint, radius: 8, alpha: 0.23)
    text(c, details[0], frame.minX + 31, frame.minY + 86, 17, bold: true)
    for (index, line) in details.dropFirst().enumerated() {
        text(c, line, frame.minX + 26, frame.minY + 139 + CGFloat(index * 30), 14, muted)
        box(c, CGRect(x: frame.minX + 26, y: frame.minY + 149 + CGFloat(index * 30), width: frame.width - 52, height: 1), fill: 0x334861, radius: 0)
    }
}

private func picker(_ c: CGContext, _ r: CGRect, title: String) {
    box(c, r.offsetBy(dx: 0, dy: 8), fill: 0x080F20, radius: 14, alpha: 0.66)
    box(c, r, fill: 0x101C30, radius: 14, border: 0x6B9CC9)
    text(c, title, r.minX + 18, r.minY + 28, 16, bold: true)
}

private func row(_ c: CGContext, x: CGFloat, y: CGFloat, w: CGFloat, name: String, app: String, tint: UInt32, selected: Bool) {
    box(c, CGRect(x: x, y: y, width: w, height: 49), fill: selected ? 0x294E74 : 0x192942,
        radius: 8, border: selected ? 0x7EB9F2 : nil)
    box(c, CGRect(x: x + 9, y: y + 9, width: 30, height: 30), fill: tint, radius: 7)
    box(c, CGRect(x: x + 16, y: y + 16, width: 16, height: 15), fill: 0xE7F8FF, radius: 3, alpha: 0.8)
    text(c, name, x + 49, y + 21, 15, bold: true)
    text(c, app, x + 49, y + 38, 11, muted)
}

private enum Scene { case before, find(String), assist, after }

private func render(_ scene: Scene) throws -> CGImage {
    guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
    c.translateBy(x: 0, y: CGFloat(height)); c.scaleBy(x: 1, y: -1)
    box(c, CGRect(x: 0, y: 0, width: width, height: height), fill: 0x0F192B, radius: 16)
    text(c, "M A C M I T E R   /   S O U R C E   P R E V I E W", 37, 28, 11, accent, bold: true)
    text(c, "Find the window you meant.", 36, 62, 30, bold: true)
    text(c, "Illustrated workflow • not a desktop recording", 37, 86, 12, muted)
    box(c, CGRect(x: 35, y: 106, width: 970, height: 464), fill: 0x273E63, radius: 12, border: 0x516F99)
    box(c, CGRect(x: 43, y: 113, width: 954, height: 28), fill: 0x1D304E, radius: 6)
    text(c, "Test workspace", 57, 132, 12, muted)
    text(c, "MacMiter  ▾", 911, 132, 12, ink, bold: true)
    let notes = ["Project plan", "☑ Draft the outline", "☐ Review the prototype", "☐ Share with the team"]
    let research = ["Layout research", "Window layouts", "Keyboard shortcuts", "Display notes"]
    let first = CGRect(x: 54, y: 151, width: 460, height: 408)
    let second = CGRect(x: 526, y: 151, width: 460, height: 408)

    let stage: Int
    let footer: String
    switch scene {
    case .before, .find:
        desktopWindow(c, CGRect(x: 252, y: 167, width: 718, height: 347), title: "Research", details: research, tint: 0x5CBAB8)
        desktopWindow(c, CGRect(x: 78, y: 221, width: 570, height: 320), title: "Project Notes", details: notes, tint: 0x71A7F2)
        if case .find(let term) = scene {
            picker(c, CGRect(x: 279, y: 209, width: 490, height: 298), title: "Find Window")
            box(c, CGRect(x: 298, y: 253, width: 452, height: 36), fill: 0x21354D, radius: 7, border: 0x8AC8FF)
            text(c, term.isEmpty ? "Search by app or window title" : term, 311, 276, 15, term.isEmpty ? muted : ink)
            text(c, "Search scope    All Windows", 300, 315, 12, muted)
            row(c, x: 298, y: 331, w: 452, name: "Project Notes", app: "Notes", tint: 0x5B8CC6, selected: true)
            if !term.hasSuffix("ject") {
                row(c, x: 298, y: 387, w: 452, name: "Research", app: "Test browser", tint: 0x509E9B, selected: false)
            }
            text(c, "↑ / ↓  Navigate      Return  Focus window      Esc  Cancel", 300, 476, 12, muted)
            stage = 0; footer = "Type the window title and press Return."
        } else {
            box(c, CGRect(x: 774, y: 141, width: 215, height: 88), fill: 0x111E33, radius: 8, border: 0x5D84AC)
            box(c, CGRect(x: 780, y: 149, width: 203, height: 30), fill: 0x2C557C, radius: 5)
            text(c, "Find Window…", 792, 169, 14, bold: true)
            text(c, "Quick Snap  ›", 792, 204, 14, muted)
            stage = 0; footer = "Start in the MacMiter menu bar."
        }
    case .assist:
        desktopWindow(c, first, title: "Project Notes", details: notes, tint: 0x71A7F2)
        box(c, second, fill: 0x213D62, radius: 12, border: 0x7CB6E5)
        picker(c, CGRect(x: 551, y: 216, width: 410, height: 281), title: "Snap Assist · Fill the right half")
        text(c, "Choose another window on this display.", 570, 271, 13, muted)
        row(c, x: 570, y: 292, w: 372, name: "Research", app: "Test browser", tint: 0x509E9B, selected: true)
        row(c, x: 570, y: 348, w: 372, name: "Meeting agenda", app: "Notes", tint: 0x5B8CC6, selected: false)
        text(c, "Return  Place      Esc  Keep first window only", 571, 467, 12, muted)
        stage = 1; footer = "Quick Snap → Left Half + Assist…"
    case .after:
        desktopWindow(c, first, title: "Project Notes", details: notes, tint: 0x71A7F2)
        desktopWindow(c, second, title: "Research", details: research, tint: 0x5CBAB8)
        stage = 2; footer = "Plan and reference, side by side."
    }
    for (index, label) in ["01 Find", "02 Snap Assist", "03 Work"].enumerated() {
        text(c, label, 37 + CGFloat(index * 101), 598, 13, index == stage ? accent : muted, bold: index == stage)
    }
    text(c, footer, 365, 598, 14, ink, bold: true)
    guard let image = c.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    return image
}

let folder = URL(filePath: CommandLine.arguments.dropFirst().first ?? "docs/media", directoryHint: .isDirectory)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
private let frames: [(Scene, Double)] = [
    (.before, 3.8), (.find(""), 0.9), (.find("pro"), 0.55), (.find("project"), 4.1),
    (.assist, 6.0), (.after, 6.2),
]
guard let gif = CGImageDestinationCreateWithURL(folder.appendingPathComponent("find-and-snap.gif") as CFURL,
                                                 UTType.gif.identifier as CFString, frames.count, nil) else {
    throw CocoaError(.fileWriteUnknown)
}
CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
for (scene, time) in frames {
    CGImageDestinationAddImage(gif, try render(scene),
                               [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: time]] as CFDictionary)
}
guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
