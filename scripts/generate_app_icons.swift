// Original MacMiter artwork. Uses only Apple SDK frameworks.
// Usage: swift scripts/generate_app_icons.swift /tmp/macmiter-art
import AppKit
import CoreGraphics
import CoreText
import Foundation

private func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

private func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
}

private func fill(_ ctx: CGContext, _ shape: CGPath, _ color: CGColor) {
    ctx.addPath(shape); ctx.setFillColor(color); ctx.fillPath()
}

private func outline(_ ctx: CGContext, _ shape: CGPath, _ color: CGColor, _ width: CGFloat) {
    ctx.addPath(shape); ctx.setStrokeColor(color); ctx.setLineWidth(width); ctx.strokePath()
}

private func stroke(_ ctx: CGContext, _ vertices: [CGPoint], _ color: CGColor, _ width: CGFloat) {
    guard let first = vertices.first else { return }
    ctx.beginPath(); ctx.move(to: first); for point in vertices.dropFirst() { ctx.addLine(to: point) }
    ctx.setLineCap(.round); ctx.setLineJoin(.round); ctx.setLineWidth(width); ctx.setStrokeColor(color); ctx.strokePath()
}

private func gradient(_ ctx: CGContext, _ shape: CGPath, _ start: UInt32, _ end: UInt32,
                      from: CGPoint, to: CGPoint) {
    ctx.saveGState(); defer { ctx.restoreGState() }
    ctx.addPath(shape); ctx.clip()
    if let paint = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [rgb(start), rgb(end)] as CFArray, locations: [0, 1]) {
        ctx.drawLinearGradient(paint, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
}

private struct Concept {
    let label: String
    let hint: String
    let ink: UInt32
    let top: UInt32
    let bottom: UInt32
    let glyph: (CGContext) -> Void
}

private let concepts = [
    Concept(label: "Split Pane", hint: "DEFAULT  /  WINDOW SNAPPING", ink: 0x9DDBFF, top: 0x3545A3, bottom: 0x102650) { ctx in
        let frame = rounded(226, 292, 572, 440, 66)
        ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 0, height: -22), blur: 34, color: rgb(0x09152C, 0.72))
        fill(ctx, frame, rgb(0x0A203F)); ctx.restoreGState()
        gradient(ctx, frame, 0x263F73, 0x142B51, from: .init(x: 258, y: 306), to: .init(x: 744, y: 721))
        outline(ctx, frame, rgb(0xE2F1FF), 24)
        stroke(ctx, [.init(x: 242, y: 394), .init(x: 782, y: 394)], rgb(0xE2F1FF, 0.85), 14)
        fill(ctx, rounded(277, 332, 80, 17, 8), rgb(0x98CFFF))
        gradient(ctx, rounded(273, 436, 213, 247, 25), 0xF0FAFF, 0xA2D6FF,
                 from: .init(x: 298, y: 440), to: .init(x: 470, y: 674))
        gradient(ctx, rounded(522, 436, 229, 247, 25), 0x75BDFA, 0x467FE4,
                 from: .init(x: 557, y: 448), to: .init(x: 717, y: 670))
    },
    Concept(label: "Window Stack", hint: "ALTERNATE  /  QUICK SWITCHING", ink: 0x88E6CE, top: 0x256B6C, bottom: 0x103637) { ctx in
        let back = rounded(362, 223, 375, 380, 51)
        let middle = rounded(317, 290, 420, 405, 53)
        let front = rounded(233, 379, 464, 385, 58)
        fill(ctx, back, rgb(0xA7DED2, 0.18)); outline(ctx, back, rgb(0x8EEAD3, 0.82), 14)
        fill(ctx, middle, rgb(0x184E4E)); outline(ctx, middle, rgb(0xA9F0DF, 0.92), 18)
        ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 24, color: rgb(0x082823, 0.68))
        fill(ctx, front, rgb(0xD7F8EB)); ctx.restoreGState()
        gradient(ctx, front, 0xF3FFF5, 0x9AE0D4, from: .init(x: 240, y: 372), to: .init(x: 690, y: 764))
        stroke(ctx, [.init(x: 259, y: 477), .init(x: 673, y: 477)], rgb(0x256E64, 0.55), 13)
        fill(ctx, rounded(282, 418, 65, 16, 8), rgb(0x256E64))
        stroke(ctx, [.init(x: 375, y: 611), .init(x: 551, y: 611)], rgb(0x25645F), 32)
        stroke(ctx, [.init(x: 500, y: 559), .init(x: 558, y: 611), .init(x: 500, y: 663)], rgb(0x25645F), 32)
    },
    Concept(label: "Focus Grid", hint: "ALTERNATE  /  LAYOUT CONTROL", ink: 0xFFD278, top: 0xA24756, bottom: 0x4B2143) { ctx in
        let line = rgb(0xFFE9C2)
        let corners: [[CGPoint]] = [
            [.init(x: 267, y: 401), .init(x: 267, y: 286), .init(x: 382, y: 286)],
            [.init(x: 642, y: 286), .init(x: 757, y: 286), .init(x: 757, y: 401)],
            [.init(x: 757, y: 623), .init(x: 757, y: 738), .init(x: 642, y: 738)],
            [.init(x: 382, y: 738), .init(x: 267, y: 738), .init(x: 267, y: 623)],
        ]
        for corner in corners { stroke(ctx, corner, line, 33) }
        let center = rounded(385, 407, 254, 210, 37)
        ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 26, color: rgb(0x44243B, 0.72))
        fill(ctx, center, rgb(0xFBBB72)); ctx.restoreGState()
        gradient(ctx, center, 0xFFF2C7, 0xFFAB6B, from: .init(x: 385, y: 403), to: .init(x: 640, y: 616))
        stroke(ctx, [.init(x: 408, y: 467), .init(x: 616, y: 467)], rgb(0x743045, 0.68), 12)
        fill(ctx, rounded(419, 430, 47, 12, 6), rgb(0x743045))
    },
]

private func surface(_ w: Int, _ h: Int) throws -> CGContext {
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
    ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
    return ctx
}

private func icon(_ concept: Concept, size: Int) throws -> CGImage {
    let ctx = try surface(size, size)
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    let tile = rounded(87, 79, 850, 850, 198)
    ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 29, color: rgb(0x0E1730, 0.37))
    fill(ctx, tile, rgb(concept.bottom)); ctx.restoreGState()
    gradient(ctx, tile, concept.top, concept.bottom, from: .init(x: 182, y: 118), to: .init(x: 874, y: 920))
    ctx.saveGState()
    ctx.addPath(tile); ctx.clip()
    if let glow = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                             colors: [rgb(concept.ink, 0.27), rgb(concept.ink, 0)] as CFArray, locations: [0, 1]) {
        ctx.drawRadialGradient(glow, startCenter: .init(x: 305, y: 155), startRadius: 12,
                               endCenter: .init(x: 341, y: 253), endRadius: 555, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    ctx.restoreGState()
    outline(ctx, rounded(91, 83, 842, 842, 194), rgb(0xFFFFFF, 0.23), 7)
    concept.glyph(ctx)
    guard let output = ctx.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    return output
}

private func label(_ ctx: CGContext, _ value: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool, color: UInt32) {
    let font = CTFontCreateWithName((bold ? "HelveticaNeue-Bold" : "HelveticaNeue-Medium") as CFString, size, nil)
    let attrs = [kCTFontAttributeName as String: font, kCTForegroundColorAttributeName as String: rgb(color)] as CFDictionary
    guard let text = CFAttributedStringCreate(nil, value as CFString, attrs) else { return }
    ctx.saveGState()
    ctx.translateBy(x: x, y: y); ctx.scaleBy(x: 1, y: -1); ctx.textPosition = .zero
    CTLineDraw(CTLineCreateWithAttributedString(text), ctx)
    ctx.restoreGState()
}

private func save(_ image: CGImage, to path: URL) throws {
    guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try data.write(to: path, options: .atomic)
}

private func render(to folder: URL, selected: Int) throws {
    let iconset = folder.appendingPathComponent("MacMiter.iconset")
    try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
    let preview = try surface(1280, 565)
    fill(preview, rounded(0, 0, 1280, 565, 24), rgb(0x0F172A))
    label(preview, "M A C M I T E R   /   A P P   I C O N", x: 60, y: 49, size: 15, bold: true, color: 0x9DB1D1)
    label(preview, "Three directions for the MacMiter app icon", x: 60, y: 99, size: 35, bold: true, color: 0xF2F7FF)
    for (index, concept) in concepts.enumerated() {
        let x = CGFloat(58 + index * 394)
        let card = rounded(x, 134, 374, 368, 20)
        fill(preview, card, rgb(0x18243A)); outline(preview, card, rgb(0x304361), 1.5)
        ctxImage(try icon(concept, size: 512), in: preview, at: CGRect(x: x + 57, y: 147, width: 260, height: 260))
        label(preview, concept.label, x: x + 24, y: 439, size: 25, bold: true, color: 0xF2F7FF)
        label(preview, concept.hint, x: x + 24, y: 473, size: 13, bold: true, color: concept.ink)
    }
    label(preview, "Original artwork  •  Designed to remain legible at small sizes", x: 60, y: 540, size: 16, bold: false, color: 0x9DB1D1)
    guard let board = preview.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    try save(board, to: folder.appendingPathComponent("icon-options.png"))
    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let suffix = scale == 2 ? "@2x" : ""
            try save(icon(concepts[selected], size: size * scale),
                     to: iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
        }
    }
}

private func ctxImage(_ image: CGImage, in ctx: CGContext, at rect: CGRect) {
    ctx.saveGState(); defer { ctx.restoreGState() }
    ctx.translateBy(x: rect.minX, y: rect.maxY)
    ctx.scaleBy(x: 1, y: -1)
    ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
}

// Feature icon geometry and palettes are original MacMiter artwork (CC0-1.0 artwork dedication).
private struct FeatureConcept {
    let id: String
    let title: String
    let palette: FeaturePalette
    let draw: (CGContext, FeaturePalette) -> Void
}

private struct FeaturePalette {
    let top: UInt32
    let bottom: UInt32
    let ink: UInt32
    let accent: UInt32

    static let blue = Self(top: 0x345392, bottom: 0x142F59, ink: 0xE4F3FF, accent: 0x86CCFF)
    static let violet = Self(top: 0x554487, bottom: 0x302050, ink: 0xF3EBFF, accent: 0xC0ABFF)
    static let teal = Self(top: 0x276A6E, bottom: 0x14434D, ink: 0xDDFBF4, accent: 0x79E3CE)
    static let ember = Self(top: 0x824B56, bottom: 0x4A293F, ink: 0xFFF0CF, accent: 0xFFC381)
}

private func segment(_ ctx: CGContext, _ points: [(CGFloat, CGFloat)], _ color: UInt32, width: CGFloat = 4.5) {
    stroke(ctx, points.map { CGPoint(x: $0.0, y: $0.1) }, rgb(color), width)
}

private func pane(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                  _ color: UInt32, heading: Bool = true, width: CGFloat = 4) {
    outline(ctx, rounded(x, y, w, h, 6), rgb(color), width)
    if heading { segment(ctx, [(x + 3, y + 10), (x + w - 3, y + 10)], color, width: 2.7) }
}

private func circle(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil)
}

private let features: [FeatureConcept] = [
    .init(id: "find-window", title: "Find Window", palette: .blue) { c, p in
        pane(c, 23, 27, 43, 36, p.ink)
        fill(c, circle(c, 57, 56, 12), rgb(p.bottom))
        outline(c, circle(c, 57, 56, 11), rgb(p.accent), 4.5)
        segment(c, [(65, 64), (74, 73)], p.accent)
    },
    .init(id: "snap-assist", title: "Snap Assist", palette: .blue) { c, p in
        pane(c, 22, 27, 52, 43, p.ink, heading: false)
        fill(c, rounded(28, 33, 17, 31, 3), rgb(p.accent))
        segment(c, [(59, 41), (59, 56)], p.ink, width: 4)
        segment(c, [(52, 48.5), (66, 48.5)], p.ink, width: 4)
    },
    .init(id: "display-restore", title: "Display-Aware Restore", palette: .teal) { c, p in
        pane(c, 20, 33, 26, 25, p.ink, heading: false)
        pane(c, 55, 26, 21, 34, p.ink, heading: false)
        segment(c, [(25, 64), (41, 64)], p.ink, width: 3.7)
        segment(c, [(58, 66), (72, 66)], p.ink, width: 3.7)
        segment(c, [(30, 72), (62, 72)], p.accent, width: 3.7)
        segment(c, [(57, 67), (62, 72), (57, 77)], p.accent, width: 3.7)
    },
    .init(id: "scoped-switching", title: "Scoped Switching", palette: .teal) { c, p in
        pane(c, 29, 35, 38, 28, p.ink, heading: false, width: 3.5)
        let corners: [[(CGFloat, CGFloat)]] = [[(22, 36), (22, 27), (31, 27)], [(65, 27), (74, 27), (74, 36)],
            [(22, 61), (22, 71), (31, 71)], [(65, 71), (74, 71), (74, 61)]]
        for corner in corners { segment(c, corner, p.accent, width: 3.8) }
    },
    .init(id: "keyboard-zones", title: "Keyboard Zones", palette: .violet) { c, p in
        pane(c, 22, 29, 52, 39, p.ink, heading: false)
        for row in 0..<2 {
            for col in 0..<3 {
                let key = rounded(29 + CGFloat(col) * 13, 37 + CGFloat(row) * 12, 10, 8, 2)
                fill(c, key, rgb(row == 0 && col == 1 ? p.accent : p.ink, row == 0 && col == 1 ? 1 : 0.67))
            }
        }
    },
    .init(id: "clipboard-privacy", title: "Clipboard Privacy", palette: .violet) { c, p in
        outline(c, rounded(26, 29, 37, 42, 6), rgb(p.ink), 4)
        fill(c, rounded(34, 24, 21, 12, 4), rgb(p.accent))
        segment(c, [(33, 44), (48, 44)], p.ink, width: 3.1)
        segment(c, [(33, 52), (42, 52)], p.ink, width: 3.1)
        let shield = CGMutablePath()
        shield.move(to: CGPoint(x: 63, y: 46)); shield.addLine(to: CGPoint(x: 75, y: 51))
        shield.addQuadCurve(to: CGPoint(x: 63, y: 74), control: CGPoint(x: 74, y: 67))
        shield.addQuadCurve(to: CGPoint(x: 51, y: 51), control: CGPoint(x: 52, y: 67)); shield.closeSubpath()
        fill(c, shield, rgb(p.accent)); outline(c, shield, rgb(p.bottom), 2.5)
        segment(c, [(58, 60), (62, 64), (68, 57)], p.bottom, width: 2.9)
    },
    .init(id: "settings-backup", title: "Settings Backup", palette: .blue) { c, p in
        pane(c, 24, 51, 48, 20, p.ink, heading: false)
        segment(c, [(42, 64), (54, 64)], p.ink, width: 3.1)
        segment(c, [(48, 24), (48, 46)], p.accent)
        segment(c, [(40, 39), (48, 47), (56, 39)], p.accent)
    },
    .init(id: "one-shot-tiling", title: "One-Shot Tiling", palette: .blue) { c, p in
        pane(c, 22, 27, 52, 43, p.ink, heading: false)
        fill(c, rounded(28, 33, 17, 31, 3), rgb(p.accent))
        fill(c, rounded(50, 33, 18, 13, 2.5), rgb(p.ink, 0.96))
        fill(c, rounded(50, 51, 18, 13, 2.5), rgb(p.ink, 0.68))
    },
    .init(id: "window-shelf", title: "Window Shelf", palette: .teal) { c, p in
        pane(c, 34, 26, 38, 29, p.accent, heading: false, width: 3.4)
        fill(c, rounded(24, 34, 37, 25, 5), rgb(p.bottom))
        pane(c, 24, 34, 37, 25, p.ink, heading: false, width: 3.6)
        segment(c, [(21, 67), (75, 67)], p.ink, width: 4.5)
        fill(c, circle(c, 39, 74, 2.2), rgb(p.accent)); fill(c, circle(c, 49, 74, 2.2), rgb(p.accent))
        fill(c, circle(c, 59, 74, 2.2), rgb(p.accent))
    },
    .init(id: "window-previews", title: "Window Previews", palette: .blue) { c, p in
        pane(c, 23, 27, 50, 42, p.ink)
        fill(c, circle(c, 59, 46, 4), rgb(p.accent))
        segment(c, [(32, 59), (42, 49), (48, 55), (53, 51), (63, 59)], p.accent, width: 3.3)
    },
    .init(id: "menu-bar", title: "Menu Bar Declutter", palette: .violet) { c, p in
        pane(c, 21, 32, 54, 21, p.ink, heading: false)
        for x in [30.0, 38, 46] { fill(c, circle(c, x, 42.5, 2.3), rgb(p.ink, 0.67)) }
        segment(c, [(55, 36), (55, 49)], p.ink, width: 2.8)
        segment(c, [(62, 39), (67, 42.5), (62, 46)], p.accent, width: 2.8)
        segment(c, [(39, 65), (57, 65)], p.accent, width: 4)
    },
    .init(id: "finder", title: "Finder Enhancements", palette: .teal) { c, p in
        let folder = CGMutablePath()
        folder.move(to: .init(x: 24, y: 64)); folder.addLine(to: .init(x: 24, y: 33)); folder.addLine(to: .init(x: 42, y: 33))
        folder.addLine(to: .init(x: 47, y: 39)); folder.addLine(to: .init(x: 72, y: 39)); folder.addLine(to: .init(x: 72, y: 64)); folder.closeSubpath()
        fill(c, folder, rgb(p.accent, 0.33)); outline(c, folder, rgb(p.ink), 4)
        segment(c, [(46, 52), (60, 52)], p.accent, width: 3.8)
        segment(c, [(56, 48), (61, 52), (56, 56)], p.accent, width: 3.8)
    },
    .init(id: "dock-guard", title: "Dock Lock Experiment", palette: .ember) { c, p in
        outline(c, rounded(21, 58, 54, 15, 7), rgb(p.ink), 3.3)
        for x in [35.0, 46, 57] { fill(c, rounded(x, 63, 6, 5, 1.5), rgb(p.accent)) }
        outline(c, rounded(41, 27, 14, 20, 7), rgb(p.accent), 4)
        fill(c, rounded(34, 37, 28, 17, 4), rgb(p.ink))
        fill(c, circle(c, 48, 45, 2.2), rgb(p.bottom))
    },
    .init(id: "launch-at-login", title: "Launch at Login", palette: .teal) { c, p in
        pane(c, 22, 28, 52, 42, p.ink)
        segment(c, [(48, 61), (48, 44)], p.accent, width: 4.1)
        segment(c, [(41, 51), (48, 44), (55, 51)], p.accent, width: 4.1)
    },
    .init(id: "window-snapping", title: "Window Snapping", palette: .ember) { c, p in
        pane(c, 22, 27, 52, 43, p.ink, heading: false)
        fill(c, rounded(28, 33, 17, 31, 3), rgb(p.accent))
        segment(c, [(64, 48), (52, 48)], p.ink, width: 3.5)
        segment(c, [(56, 44), (52, 48), (56, 52)], p.ink, width: 3.5)
    },
]

private func featureImage(_ feature: FeatureConcept, size: Int) throws -> CGImage {
    let ctx = try surface(size, size)
    ctx.scaleBy(x: CGFloat(size) / 96, y: CGFloat(size) / 96)
    let tile = rounded(5, 5, 86, 86, 22)
    gradient(ctx, tile, feature.palette.top, feature.palette.bottom, from: CGPoint(x: 16, y: 11), to: CGPoint(x: 84, y: 91))
    outline(ctx, rounded(5.6, 5.6, 84.8, 84.8, 21.4), rgb(0xFFFFFF, 0.23), 1.2)
    feature.draw(ctx, feature.palette)
    guard let output = ctx.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    return output
}

private func renderFeatures(to folder: URL) throws {
    let output = folder.appendingPathComponent("FeatureIcons", isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let preview = try surface(1280, 742)
    fill(preview, rounded(0, 0, 1280, 742, 24), rgb(0x0F172A))
    label(preview, "M A C M I T E R   /   A R T W O R K", x: 60, y: 47, size: 15, bold: true, color: 0x9DB1D1)
    label(preview, "Feature icons", x: 60, y: 95, size: 38, bold: true, color: 0xF2F7FF)
    label(preview, "Original geometric artwork for the app’s tools and settings", x: 61, y: 127, size: 17, bold: false, color: 0xAFC1DC)
    for (index, feature) in features.enumerated() {
        let image = try featureImage(feature, size: 128)
        try save(image, to: output.appendingPathComponent(feature.id + ".png"))
        let x = CGFloat(60 + (index % 5) * 234)
        let y = CGFloat(161 + (index / 5) * 175)
        let card = rounded(x, y, 224, 157, 15)
        fill(preview, card, rgb(0x18243A)); outline(preview, card, rgb(0x304361), 1.2)
        ctxImage(image, in: preview, at: CGRect(x: x + 68, y: y + 17, width: 88, height: 88))
        label(preview, feature.title, x: x + 14, y: y + 132, size: 16, bold: true, color: 0xF2F7FF)
    }
    label(preview, "15 feature icons  •  Matching palettes  •  CC0-1.0 artwork", x: 60, y: 715, size: 15, bold: false, color: 0x9DB1D1)
    guard let image = preview.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    try save(image, to: folder.appendingPathComponent("feature-icons.png"))
}

let location = CommandLine.arguments.dropFirst().first ?? "/tmp/macmiter-art"
let selected = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2]) ?? -1 : 0
guard concepts.indices.contains(selected) else { throw CocoaError(.validationMissingMandatoryProperty) }
let outputFolder = URL(filePath: location, directoryHint: .isDirectory)
try render(to: outputFolder, selected: selected)
try save(icon(concepts[selected], size: 512), to: outputFolder.appendingPathComponent("app-icon.png"))
try renderFeatures(to: outputFolder)
