// Icons.swift: Dilat's menu bar eyes, drawn in code (Rounds 5 and 5b).
//
// Which icon goes with which state is decided by the pure function eyeIcon(for:) in Fun.swift.
// This file only draws. Everything is vector drawing (NSBezierPath) in a 22 x 18 pt design space,
// so it is crisp at @1x, @2x and @3x. Menu bar images are template images: only the alpha channel
// matters, macOS supplies the colour (black, white, or the highlight tint). Cut-outs (the iris ring,
// the veins, the lightning bolt) are erased to real transparency inside a transparency layer.

import AppKit

/// Size of every icon in points. The same for all of them, so the menu bar does not shift on a state change.
let eyeIconPointSize = NSSize(width: 22, height: 18)

private let designWidth: CGFloat = 22
private let designHeight: CGFloat = 18
private let lineWeight: CGFloat = 1.5      // close to an SF Symbol of regular weight at menu bar size

// MARK: - Small drawing helpers

private func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }

private func circlePath(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(ovalIn: NSRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
}

private func ovalPath(_ cx: CGFloat, _ cy: CGFloat, rx: CGFloat, ry: CGFloat) -> NSBezierPath {
    NSBezierPath(ovalIn: NSRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
}

/// Upper or lower lid: a curve from (x0, cy) to (x1, cy) that bulges by `bulge` (positive = up).
private func addLid(_ p: NSBezierPath, from x0: CGFloat, to x1: CGFloat, cy: CGFloat, bulge: CGFloat) {
    let w = x1 - x0
    // For a cubic with both control points at the same height h, the peak is 0.75 * h.
    p.curve(to: pt(x1, cy), controlPoint1: pt(x0 + w * 0.25, cy + bulge / 0.75),
            controlPoint2: pt(x1 - w * 0.25, cy + bulge / 0.75))
}

private func lidPath(from x0: CGFloat, to x1: CGFloat, cy: CGFloat, bulge: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: pt(x0, cy))
    addLid(p, from: x0, to: x1, cy: cy, bulge: bulge)
    return p
}

/// Eye outline with pointed corners at (left, cy) and (right, cy).
private func almondPath(left: CGFloat, right: CGFloat, cy: CGFloat, up: CGFloat, down: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: pt(left, cy))
    addLid(p, from: left, to: right, cy: cy, bulge: up)
    addLid(p, from: right, to: left, cy: cy, bulge: -down)
    p.close()
    return p
}

/// A point on a lid curve and the unit normal there (pointing up for a left-to-right upper lid).
private func lidPoint(from x0: CGFloat, to x1: CGFloat, cy: CGFloat, bulge: CGFloat, t: CGFloat) -> (p: NSPoint, n: NSPoint) {
    let w = x1 - x0, h = bulge / 0.75
    let p0 = pt(x0, cy), p1 = pt(x0 + w * 0.25, cy + h), p2 = pt(x1 - w * 0.25, cy + h), p3 = pt(x1, cy)
    let u = 1 - t
    let x = u * u * u * p0.x + 3 * u * u * t * p1.x + 3 * u * t * t * p2.x + t * t * t * p3.x
    let y = u * u * u * p0.y + 3 * u * u * t * p1.y + 3 * u * t * t * p2.y + t * t * t * p3.y
    let dx = 3 * u * u * (p1.x - p0.x) + 6 * u * t * (p2.x - p1.x) + 3 * t * t * (p3.x - p2.x)
    let dy = 3 * u * u * (p1.y - p0.y) + 6 * u * t * (p2.y - p1.y) + 3 * t * t * (p3.y - p2.y)
    let len = max(0.0001, (dx * dx + dy * dy).squareRoot())
    return (pt(x, y), pt(-dy / len, dx / len))
}

private func strokePath(_ p: NSBezierPath, width: CGFloat = lineWeight) {
    p.lineWidth = width
    p.lineCapStyle = .round
    p.lineJoinStyle = .round
    p.stroke()
}

private func withClip(_ clip: NSBezierPath, _ body: () -> Void) {
    guard let ctx = NSGraphicsContext.current else { return }
    ctx.saveGraphicsState()
    clip.addClip()
    body()
    ctx.restoreGraphicsState()
}

/// Whatever `body` draws is removed from what is already there (real transparency).
private func erase(_ body: () -> Void) {
    guard let cg = NSGraphicsContext.current?.cgContext else { return }
    cg.setBlendMode(.destinationOut)
    body()
    cg.setBlendMode(.normal)
}

/// A small "z": top bar, diagonal, bottom bar. (x, y) is the bottom-left corner, `s` the size.
private func strokeZ(x: CGFloat, y: CGFloat, s: CGFloat, width: CGFloat) {
    let z = NSBezierPath()
    z.move(to: pt(x, y + s))
    z.line(to: pt(x + s, y + s))
    z.line(to: pt(x, y))
    z.line(to: pt(x + s, y))
    strokePath(z, width: width)
}

// MARK: - The single big eye (wide open, twitch, teardrop, lightning, bloodshot, kape)

private struct BigEye {
    var left: CGFloat = 1.2
    var right: CGFloat = 20.8
    var cy: CGFloat = 9
    var up: CGFloat = 6.5
    var down: CGFloat = 6.5
    var irisR: CGFloat = 4.7        // outer edge of the clear ring around the pupil
    var pupilR: CGFloat = 3.2       // 0 = no pupil (Kape mode puts a cup there)
    var glint = true
    var centerX: CGFloat { (left + right) / 2 }
}

/// Draws a filled eye: solid white-of-eye, a clear ring for the iris, a solid pupil with a glint.
/// `inside` may add to the pupil (it is clipped to the eye). Returns the pupil centre, nil when shut.
@discardableResult
private func drawBigEye(_ e: BigEye, pose: EyePose, inside: (NSPoint) -> Void = { _ in }) -> NSPoint? {
    if pose.lid >= 2 {      // blink: shut
        strokePath(lidPath(from: e.left + 0.8, to: e.right - 0.8, cy: e.cy, bulge: -2.4))
        return nil
    }
    let half = pose.lid == 1
    let outline = almondPath(left: e.left, right: e.right, cy: e.cy,
                             up: half ? e.up * 0.4 : e.up, down: half ? e.down * 0.85 : e.down)
    outline.fill()
    let c = pt(e.centerX + CGFloat(pose.gazeX) * 0.9, e.cy + CGFloat(pose.gazeY) * 0.55)
    withClip(outline) {
        erase { circlePath(c.x, c.y, e.irisR).fill() }
        if e.pupilR > 0 { circlePath(c.x, c.y, e.pupilR).fill() }
        if e.glint { erase { circlePath(c.x + 1.15, c.y + 1.15, 0.95).fill() } }
        inside(c)
    }
    return c
}

/// Lightning bolt centred on `c`, about 5.4 pt tall.
private func boltPath(at c: NSPoint) -> NSBezierPath {
    let pts: [(CGFloat, CGFloat)] = [(0.8, 2.7), (-1.7, -0.45), (-0.25, -0.45), (-0.8, -2.7), (1.7, 0.5), (0.25, 0.5)]
    let p = NSBezierPath()
    p.move(to: pt(c.x + pts[0].0, c.y + pts[0].1))
    for q in pts.dropFirst() { p.line(to: pt(c.x + q.0, c.y + q.1)) }
    p.close()
    return p
}

/// A tiny cup of coffee centred on `c`: body, handle, saucer and two wisps of steam.
private func drawCup(at c: NSPoint) {
    let body = NSBezierPath()
    body.move(to: pt(c.x - 2.7, c.y + 0.5))
    body.line(to: pt(c.x + 1.5, c.y + 0.5))
    body.line(to: pt(c.x + 1.1, c.y - 1.9))
    body.curve(to: pt(c.x + 0.1, c.y - 2.7), controlPoint1: pt(c.x + 1.0, c.y - 2.4), controlPoint2: pt(c.x + 0.6, c.y - 2.7))
    body.line(to: pt(c.x - 1.3, c.y - 2.7))
    body.curve(to: pt(c.x - 2.3, c.y - 1.9), controlPoint1: pt(c.x - 1.8, c.y - 2.7), controlPoint2: pt(c.x - 2.2, c.y - 2.4))
    body.close()
    body.fill()
    let handle = NSBezierPath()
    handle.appendArc(withCenter: pt(c.x + 1.6, c.y - 0.8), radius: 1.15, startAngle: -75, endAngle: 75)
    strokePath(handle, width: 0.8)
    let saucer = NSBezierPath()
    saucer.move(to: pt(c.x - 3.3, c.y - 3.5))
    saucer.line(to: pt(c.x + 2.1, c.y - 3.5))
    strokePath(saucer, width: 0.8)
    for x in [c.x - 1.6, c.x + 0.3] {
        let steam = NSBezierPath()
        steam.move(to: pt(x, c.y + 1.5))
        steam.curve(to: pt(x, c.y + 3.7), controlPoint1: pt(x - 0.9, c.y + 2.2), controlPoint2: pt(x + 0.9, c.y + 3.0))
        strokePath(steam, width: 0.75)
    }
}

// MARK: - Two eyes (cross-eyed, side glance)

private let eyePair: [(left: CGFloat, right: CGFloat)] = [(1.3, 10.5), (11.5, 20.7)]   // centres at x = 5.9 and 16.1
private let eyePairCY: CGFloat = 9

private func drawEyePair(pose: EyePose, up: CGFloat, down: CGFloat, pupils: [NSPoint], pupilR: CGFloat = 1.9) {
    for (i, e) in eyePair.enumerated() {
        if pose.lid >= 2 {      // blink: shut
            strokePath(lidPath(from: e.left + 0.5, to: e.right - 0.5, cy: eyePairCY, bulge: -1.8))
            continue
        }
        let half = pose.lid == 1
        let outline = almondPath(left: e.left, right: e.right, cy: eyePairCY,
                                 up: half ? up * 0.4 : up, down: half ? down * 0.85 : down)
        withClip(outline) { circlePath(pupils[i].x, pupils[i].y, pupilR).fill() }
        strokePath(outline)
    }
}

// MARK: - The sleepy family (off, yawn, closed with Zzz)

/// Half-closed eye: the upper lid has dropped to the middle and hides half the pupil.
private func drawHalfClosedEye(left: CGFloat, right: CGFloat, cy: CGFloat, gazeX: Int) {
    let droop: CGFloat = -0.9                                   // the lid line sags a little
    strokePath(almondPath(left: left, right: right, cy: cy, up: 4.3, down: 5.0))
    strokePath(lidPath(from: left, to: right, cy: cy, bulge: droop))
    // The pupil shows only below the lid line.
    let opening = lidPath(from: left, to: right, cy: cy, bulge: droop)
    addLid(opening, from: right, to: left, cy: cy, bulge: -5.0)
    opening.close()
    withClip(opening) {
        circlePath((left + right) / 2 + CGFloat(gazeX) * 0.8, cy - 0.6, 3.1).fill()
    }
}

/// Shut eye: one curve with three lashes pointing down.
private func drawShutEye(left: CGFloat, right: CGFloat, cy: CGFloat, sag: CGFloat, lashes: Bool) {
    strokePath(lidPath(from: left, to: right, cy: cy, bulge: -sag))
    guard lashes else { return }
    for (t, lean) in [(CGFloat(0.22), CGFloat(-0.8)), (0.5, 0), (0.78, 0.8)] {
        let q = lidPoint(from: left, to: right, cy: cy, bulge: -sag, t: t).p
        let lash = NSBezierPath()
        lash.move(to: q)
        lash.line(to: pt(q.x + lean, q.y - 1.8))
        strokePath(lash, width: 1.2)
    }
}

// MARK: - Drawing one pose

/// Draws one pose into `rect` (any size; the 22 x 18 design is scaled to fit) in a single colour.
func drawEyePose(_ rawPose: EyePose, in rect: NSRect, color: NSColor) {
    guard let ctx = NSGraphicsContext.current else { return }
    let pose = rawPose.normalized
    let cg = ctx.cgContext
    ctx.saveGraphicsState()
    cg.beginTransparencyLayer(auxiliaryInfo: nil)   // so that erase() cannot touch what is behind the icon
    defer {
        cg.endTransparencyLayer()
        ctx.restoreGraphicsState()
    }
    let t = NSAffineTransform()
    t.translateX(by: rect.minX, yBy: rect.minY)
    t.scaleX(by: rect.width / designWidth, yBy: rect.height / designHeight)
    t.concat()
    color.set()

    switch pose.icon {
    case .sleepy:
        drawHalfClosedEye(left: 1.5, right: 17.5, cy: 8.0, gazeX: pose.gazeX)
        strokeZ(x: 14.4, y: 12.6, s: 2.3, width: 1.1)       // "z z" drifting up to the right
        strokeZ(x: 17.6, y: 13.9, s: 3.0, width: 1.2)

    case .yawn:
        // 0: lids drooping. 1-3: eye squeezed shut above a mouth that opens wide and closes again.
        switch pose.step {
        case 0:
            drawHalfClosedEye(left: 3.0, right: 19.0, cy: 8.6, gazeX: 0)
        case 2:
            drawShutEye(left: 4.0, right: 18.0, cy: 15.2, sag: 1.9, lashes: false)
            ovalPath(11, 6.2, rx: 3.0, ry: 4.4).fill()
        default:
            drawShutEye(left: 3.5, right: 18.5, cy: 14.2, sag: 2.6, lashes: false)
            ovalPath(11, 6.0, rx: pose.step == 1 ? 1.7 : 2.2, ry: pose.step == 1 ? 1.5 : 2.2).fill()
        }

    case .closedZzz:
        drawShutEye(left: 1.5, right: 16.5, cy: 7.4, sag: 3.0, lashes: true)
        strokeZ(x: 11.4, y: 9.6, s: 2.0, width: 1.0)
        if pose.step >= 1 { strokeZ(x: 14.3, y: 11.4, s: 2.5, width: 1.1) }
        if pose.step >= 2 { strokeZ(x: 17.4, y: 13.4, s: 3.0, width: 1.2) }

    case .crossEyed:
        // Two eyes, both pupils pushed towards the nose. While dizzy the pupils circle in opposite directions.
        var pupils: [NSPoint]
        if pose.step == 0 {
            let gx = CGFloat(pose.gazeX) * 0.35, gy = CGFloat(pose.gazeY) * 0.3
            pupils = [pt(7.8 + gx, 8.6 + gy), pt(14.2 + gx, 8.6 + gy)]
        } else {
            let a = CGFloat(pose.step) * 2 * .pi / CGFloat(dizzySteps)
            pupils = [pt(5.9 + 1.9 * cos(a), 8.6 + 1.6 * sin(a)), pt(16.1 - 1.9 * cos(a), 8.6 + 1.6 * sin(a))]
        }
        drawEyePair(pose: pose, up: 4.4, down: 4.4, pupils: pupils)

    case .sideGlance:
        // Both eyes look the same way, lids a little lowered: keeping an eye on that other app.
        drawEyePair(pose: pose, up: 3.0, down: 4.4, pupils: [pt(8.2, 8.4), pt(18.4, 8.4)])

    case .wideOpen:
        drawBigEye(BigEye(), pose: pose)

    case .lightning:
        // A bigger pupil with a bolt cut out of it.
        drawBigEye(BigEye(irisR: 4.9, pupilR: 3.7, glint: false), pose: pose) { c in
            erase { boltPath(at: c).fill() }
        }

    case .bloodshot:
        // A strained eye: small dull pupil, and veins as thin clear lines from both corners towards the iris.
        let eye = BigEye(pupilR: 2.4, glint: false)
        if drawBigEye(eye, pose: pose) != nil {
            let veins: [[(CGFloat, CGFloat)]] = [
                [(2.4, 9.6), (3.6, 10.4), (4.6, 10.0), (5.9, 10.8)],
                [(2.9, 8.2), (4.2, 7.5), (5.0, 8.0), (6.0, 7.2)],
                [(19.6, 9.6), (18.4, 10.4), (17.4, 10.0), (16.1, 10.8)],
                [(19.1, 8.2), (17.8, 7.5), (17.0, 8.0), (16.0, 7.2)],
            ]
            let outline = almondPath(left: eye.left, right: eye.right, cy: eye.cy,
                                     up: pose.lid == 1 ? eye.up * 0.4 : eye.up,
                                     down: pose.lid == 1 ? eye.down * 0.85 : eye.down)
            withClip(outline) {
                erase {
                    for vein in veins {
                        let p = NSBezierPath()
                        p.move(to: pt(vein[0].0, vein[0].1))
                        for q in vein.dropFirst() { p.line(to: pt(q.0, q.1)) }
                        strokePath(p, width: 0.75)
                    }
                }
            }
        }

    case .kape:
        // The pupil is a cup of coffee.
        drawBigEye(BigEye(irisR: 5.2, pupilR: 0, glint: false), pose: pose) { c in drawCup(at: c) }

    case .twitch:
        // The eye sits a little lower; two short tremor lines shake above the outer end of the lid.
        let eye = BigEye(cy: 7.6, up: 5.2, down: 5.6)
        drawBigEye(eye, pose: pose)
        if pose.lid == 0 {
            for (offset, t0, t1) in [(CGFloat(1.9), CGFloat(0.60), CGFloat(0.86)), (3.5, 0.65, 0.81)] {
                let line = NSBezierPath()
                for i in 0...8 {
                    let t = t0 + (t1 - t0) * CGFloat(i) / 8
                    let q = lidPoint(from: eye.left, to: eye.right, cy: eye.cy, bulge: eye.up, t: t)
                    let p = pt(q.p.x + q.n.x * offset, q.p.y + q.n.y * offset)
                    if i == 0 { line.move(to: p) } else { line.line(to: p) }
                }
                strokePath(line, width: 1.1)
            }
        }

    case .teardrop:
        // The eye sits a little higher; one tear hangs below the outer end of the lower lid.
        drawBigEye(BigEye(cy: 11.0, up: 5.4, down: 5.0, irisR: 4.2, pupilR: 2.8), pose: pose)
        let x: CGFloat = 16.6, top: CGFloat = 6.5, cy: CGFloat = 3.3, r: CGFloat = 1.75
        let drop = NSBezierPath()
        drop.move(to: pt(x, top))
        drop.curve(to: pt(x - r, cy), controlPoint1: pt(x - 0.3, top - 1.2), controlPoint2: pt(x - r, cy + 1.3))
        drop.appendArc(withCenter: pt(x, cy), radius: r, startAngle: 180, endAngle: 360)
        drop.curve(to: pt(x, top), controlPoint1: pt(x + r, cy + 1.3), controlPoint2: pt(x + 0.3, top - 1.2))
        drop.close()
        drop.fill()
    }
}

// MARK: - Menu bar images

private var eyeImageCache: [EyePose: NSImage] = [:]

/// The menu bar image for a pose: a resolution-independent template image (main thread only).
func eyeImage(_ rawPose: EyePose) -> NSImage {
    let pose = rawPose.normalized
    if let cached = eyeImageCache[pose] { return cached }
    let image = NSImage(size: eyeIconPointSize, flipped: false) { rect in
        drawEyePose(pose, in: rect, color: .black)
        return true
    }
    image.isTemplate = true
    image.accessibilityDescription = pose.icon.accessibilityLabel
    eyeImageCache[pose] = image
    return image
}

// MARK: - Offscreen rendering (for --render-icons and the tests)

private func makeBitmap(points: NSSize, scale: CGFloat) -> NSBitmapImageRep? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int((points.width * scale).rounded()), pixelsHigh: Int((points.height * scale).rounded()),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    rep.size = points       // pixels / points = scale, so drawing in points lands on @2x pixels
    return rep
}

private func draw(into rep: NSBitmapImageRep, _ body: () -> Void) -> Bool {
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return false }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    body()
    ctx.flushGraphics()
    NSGraphicsContext.restoreGraphicsState()
    return true
}

/// One pose as a bitmap. `background` nil = transparent (what the menu bar gets).
func renderEyePose(_ pose: EyePose, scale: CGFloat, color: NSColor, background: NSColor?) -> NSBitmapImageRep? {
    guard let rep = makeBitmap(points: eyeIconPointSize, scale: scale) else { return nil }
    let rect = NSRect(origin: .zero, size: eyeIconPointSize)
    let ok = draw(into: rep) {
        if let bg = background { bg.setFill(); rect.fill() }
        drawEyePose(pose, in: rect, color: color)
    }
    return ok ? rep : nil
}

struct IconTheme {
    let name: String
    let title: String
    let background: NSColor
    let ink: NSColor
}

let iconThemes: [IconTheme] = [
    IconTheme(name: "light", title: "Light menu bar",
              background: NSColor(deviceWhite: 0.93, alpha: 1), ink: NSColor(deviceWhite: 0, alpha: 1)),
    IconTheme(name: "dark", title: "Dark menu bar",
              background: NSColor(deviceWhite: 0.13, alpha: 1), ink: NSColor(deviceWhite: 1, alpha: 1)),
]

private func iconCaption(_ icon: EyeIcon) -> String {
    switch icon {
    case .sleepy: return "Sleepy\noff (default)"
    case .crossEyed: return "Cross-eyed\nKeep Mac awake"
    case .wideOpen: return "Wide open\nKeep screen on, timers"
    case .twitch: return "Twitch\ntimer, 5 min or less left"
    case .teardrop: return "Teardrop\ntimer, last minute"
    case .sideGlance: return "Side glance\nwaiting for an app"
    case .lightning: return "Lightning\nscreen on + power only"
    case .bloodshot: return "Bloodshot\nscreen on, over 8 h today"
    case .kape: return "Kape\nKape mode (30 min)"
    case .closedZzz: return "Closed, Zzz\njust stopped (4 s)"
    case .yawn: return "Yawn\nanimation on Stop"
    }
}

/// An SF Symbol in one colour, for the "comparison" strip on the contact sheet.
private func tintedSymbol(_ name: String, color: NSColor) -> NSImage? {
    guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
    return NSImage(size: symbol.size, flipped: false) { rect in
        symbol.draw(in: rect)
        color.set()
        rect.fill(using: .sourceAtop)
        return true
    }
}

private func textAttributes(_ theme: IconTheme, size: CGFloat, bold: Bool = false, alpha: CGFloat = 1) -> [NSAttributedString.Key: Any] {
    [.font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size),
     .foregroundColor: theme.ink.withAlphaComponent(alpha)]
}

/// A sheet with one band per theme (light on top, dark below). `body` draws one band.
private func renderBands(width: CGFloat, bandHeight: CGFloat, scale: CGFloat,
                         _ body: (IconTheme, NSRect) -> Void) -> NSBitmapImageRep? {
    let sheet = NSSize(width: width, height: bandHeight * CGFloat(iconThemes.count))
    guard let rep = makeBitmap(points: sheet, scale: scale) else { return nil }
    let ok = draw(into: rep) {
        for (row, theme) in iconThemes.enumerated() {
            let band = NSRect(x: 0, y: sheet.height - bandHeight * CGFloat(row + 1), width: width, height: bandHeight)
            theme.background.setFill()
            band.fill()
            body(theme, band)
        }
    }
    return ok ? rep : nil
}

/// Every state icon side by side, enlarged and at actual size, on a light and a dark menu bar.
func renderContactSheet(scale: CGFloat = 2) -> NSBitmapImageRep? {
    let icons = EyeIcon.allCases.filter { $0 != .yawn }
    let columns = 5, big: CGFloat = 5
    let margin: CGFloat = 16, cellW: CGFloat = 136
    let bigSize = NSSize(width: eyeIconPointSize.width * big, height: eyeIconPointSize.height * big)
    let cellH = bigSize.height + 40
    let rows = (icons.count + columns - 1) / columns
    let bandH = 30 + cellH * CGFloat(rows) + 44
    return renderBands(width: margin * 2 + cellW * CGFloat(columns), bandHeight: bandH, scale: scale) { theme, band in
        let caption = textAttributes(theme, size: 10, alpha: 0.75)
        NSAttributedString(string: "\(theme.title)  ·  enlarged \(Int(big))x, then actual size",
                           attributes: textAttributes(theme, size: 12, bold: true))
            .draw(at: pt(margin, band.maxY - 22))
        for (i, icon) in icons.enumerated() {
            let cellX = margin + cellW * CGFloat(i % columns)
            let cellTop = band.maxY - 30 - cellH * CGFloat(i / columns)
            let iconRect = NSRect(x: cellX + (cellW - bigSize.width) / 2, y: cellTop - bigSize.height,
                                  width: bigSize.width, height: bigSize.height)
            drawEyePose(EyePose(icon), in: iconRect, color: theme.ink)
            NSAttributedString(string: iconCaption(icon), attributes: caption)
                .draw(in: NSRect(x: cellX + 4, y: iconRect.minY - 32, width: cellW - 8, height: 28))
        }
        // Actual-size strip: every icon, a timer sample, and the SF Symbols used in Round 4.
        let stripY = band.minY + 12
        var x = margin
        func label(_ s: String) {
            let a = NSAttributedString(string: s, attributes: caption)
            a.draw(at: pt(x, stripY + 3))
            x += a.size().width + 8
        }
        label("Actual size:")
        for icon in icons {
            drawEyePose(EyePose(icon), in: NSRect(origin: pt(x, stripY), size: eyeIconPointSize), color: theme.ink)
            x += eyeIconPointSize.width + 9
        }
        x += 6
        drawEyePose(EyePose(.wideOpen), in: NSRect(origin: pt(x, stripY), size: eyeIconPointSize), color: theme.ink)
        x += eyeIconPointSize.width
        let timer = NSAttributedString(string: " 42m", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
            .foregroundColor: theme.ink])
        timer.draw(at: pt(x, stripY + 1))
        x += timer.size().width + 16
        label("SF Symbols eye, eye.fill:")
        for name in ["eye", "eye.fill"] {
            guard let symbol = tintedSymbol(name, color: theme.ink) else { continue }
            symbol.draw(in: NSRect(x: x, y: stripY + (eyeIconPointSize.height - symbol.size.height) / 2,
                                   width: symbol.size.width, height: symbol.size.height))
            x += symbol.size.width + 8
        }
    }
}

/// The frames of every animation, in order, enlarged 3x.
func renderAnimationSheet(scale: CGFloat = 2) -> NSBitmapImageRep? {
    func poses(_ animation: EyeAnimation) -> [EyePose] { animationFrames(animation, reduceMotion: false).map { $0.pose } }
    let wobble = Array(poses(.dizzyWobble).prefix(dizzySteps))
    let rows: [(String, [EyePose])] = [
        ("Blink (random, every 30-60 s)",
         [EyePose(.wideOpen)] + poses(.blink(.wideOpen)) + [EyePose(.wideOpen)] + [EyePose(.crossEyed)] + poses(.blink(.crossEyed))),
        ("Dizzy wobble (once, when Keep Mac awake turns on)", [EyePose(.crossEyed)] + wobble),
        ("Stop: yawn, then Zzz floating up (about 4 s), then sleepy", poses(.stop) + [EyePose(.sleepy)]),
        ("Pupil follows the pointer (within 150 pt of the icon)",
         [EyePose(.wideOpen, gazeX: -2), EyePose(.wideOpen, gazeX: -1, gazeY: -1), EyePose(.wideOpen, gazeY: -2),
          EyePose(.wideOpen, gazeX: 2, gazeY: -2), EyePose(.crossEyed, gazeX: -2, gazeY: -2), EyePose(.crossEyed, gazeX: 2),
          EyePose(.sleepy, gazeX: -2), EyePose(.sleepy, gazeX: 2), EyePose(.kape, gazeX: 2, gazeY: -1)]),
    ]
    let big: CGFloat = 3, margin: CGFloat = 16
    let frame = NSSize(width: eyeIconPointSize.width * big, height: eyeIconPointSize.height * big)
    let rowH = frame.height + 30
    let widest = rows.map { $0.1.count }.max() ?? 1
    let bandH = 30 + rowH * CGFloat(rows.count) + 6
    return renderBands(width: margin * 2 + (frame.width + 8) * CGFloat(widest), bandHeight: bandH, scale: scale) { theme, band in
        NSAttributedString(string: "\(theme.title)  ·  animation frames, enlarged \(Int(big))x",
                           attributes: textAttributes(theme, size: 12, bold: true))
            .draw(at: pt(margin, band.maxY - 22))
        for (r, row) in rows.enumerated() {
            let top = band.maxY - 30 - rowH * CGFloat(r)
            NSAttributedString(string: row.0, attributes: textAttributes(theme, size: 10, alpha: 0.75))
                .draw(at: pt(margin, top - 14))
            for (i, pose) in row.1.enumerated() {
                drawEyePose(pose, in: NSRect(x: margin + (frame.width + 8) * CGFloat(i), y: top - 18 - frame.height,
                                             width: frame.width, height: frame.height), color: theme.ink)
            }
        }
    }
}

/// `--render-icons <dir>`: writes <icon>-<light|dark>@2x.png for every icon, plus contact-sheet.png
/// (all states) and animation-frames.png (blink, wobble, yawn, Zzz, pointer following).
func renderIcons(to directory: String) -> Int32 {
    let dir = URL(fileURLWithPath: directory, isDirectory: true)
    do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    } catch {
        print("render-icons: cannot create \(dir.path): \(error.localizedDescription)")
        return 1
    }
    var failed = 0
    func write(_ rep: NSBitmapImageRep?, _ name: String) {
        let url = dir.appendingPathComponent(name)
        guard let rep, let data = rep.representation(using: .png, properties: [:]) else {
            print("FAIL: could not render \(name)")
            failed += 1
            return
        }
        do {
            try data.write(to: url)
            print("wrote \(name) (\(rep.pixelsWide) x \(rep.pixelsHigh) px)")
        } catch {
            print("FAIL: could not write \(url.path): \(error.localizedDescription)")
            failed += 1
        }
    }
    for icon in EyeIcon.allCases {
        for theme in iconThemes {
            write(renderEyePose(EyePose(icon), scale: 2, color: theme.ink, background: theme.background),
                  "\(icon.rawValue)-\(theme.name)@2x.png")
        }
    }
    write(renderContactSheet(), "contact-sheet.png")
    write(renderAnimationSheet(), "animation-frames.png")
    print("render-icons: \(failed == 0 ? "done" : "\(failed) failed"), in \(dir.path)")
    return failed == 0 ? 0 : 1
}

// MARK: - Icon tests (headless: draws into bitmaps, no window)

private struct InkStats {
    var width = 0, height = 0
    var inked = 0                 // pixels with any alpha
    var nonBlack = 0              // inked pixels that are not pure black
    var edge = 0                  // inked pixels on the outermost row / column
    var alpha: [UInt8] = []
    var coverage: Double { width * height == 0 ? 0 : Double(inked) / Double(width * height) }
}

private func inkStats(_ rep: NSBitmapImageRep) -> InkStats? {
    guard let data = rep.bitmapData, rep.samplesPerPixel == 4 else { return nil }
    var s = InkStats()
    s.width = rep.pixelsWide
    s.height = rep.pixelsHigh
    s.alpha.reserveCapacity(s.width * s.height)
    for y in 0..<s.height {
        for x in 0..<s.width {
            let p = data + y * rep.bytesPerRow + x * 4
            let a = p[3]
            s.alpha.append(a)
            guard a > 0 else { continue }
            s.inked += 1
            if p[0] != 0 || p[1] != 0 || p[2] != 0 { s.nonBlack += 1 }
            if x == 0 || y == 0 || x == s.width - 1 || y == s.height - 1 { s.edge += 1 }
        }
    }
    return s
}

/// Every pose the app can show: each icon at rest, every animation frame, every pupil position.
func allEyePoses() -> [EyePose] {
    var poses = Set<EyePose>()
    for icon in EyeIcon.allCases {
        for step in 0..<icon.stepCount {
            for lid in 0...2 {
                for gx in -2...2 {
                    for gy in -2...2 {
                        poses.insert(EyePose(icon, lid: lid, gazeX: gx, gazeY: gy, step: step).normalized)
                    }
                }
            }
        }
    }
    return poses.sorted { "\($0)" < "\($1)" }
}

func runIconSelfTests() -> Int32 {
    var passes = 0, failures = 0
    func check(_ ok: Bool, _ name: String, _ detail: String = "") {
        if ok { passes += 1; print("PASS: \(name)") } else { failures += 1; print("FAIL: \(name) \(detail)") }
    }
    func stats(_ pose: EyePose) -> InkStats? {
        renderEyePose(pose, scale: 2, color: .black, background: nil).flatMap(inkStats)
    }

    // Each icon at rest.
    var resting: [EyeIcon: InkStats] = [:]
    for icon in EyeIcon.allCases {
        let image = eyeImage(EyePose(icon))
        check(image.isTemplate, "\(icon.rawValue): template image (follows light / dark / highlight)")
        check(image.size == eyeIconPointSize, "\(icon.rawValue): 22 x 18 pt", "\(image.size)")
        check(image.accessibilityDescription == icon.accessibilityLabel, "\(icon.rawValue): has its accessibility label")
        guard let s = stats(EyePose(icon)) else {
            check(false, "\(icon.rawValue): renders at @2x")
            continue
        }
        resting[icon] = s
        check(s.width == 44 && s.height == 36, "\(icon.rawValue): @2x bitmap is 44 x 36 px", "\(s.width) x \(s.height)")
    }

    // Every pose (animation frames, blink frames, pupil positions): drawn, alpha only, not clipped.
    let poses = allEyePoses()
    var blank = 0, coloured = 0, clipped: [String] = [], heavy = 0
    for pose in poses {
        guard let s = stats(pose) else { blank += 1; continue }
        if s.coverage < 0.03 { blank += 1 }
        if s.coverage > 0.60 { heavy += 1 }
        if s.nonBlack > 0 { coloured += 1 }
        if s.edge > 0 { clipped.append("\(pose.icon.rawValue) lid \(pose.lid) gaze \(pose.gazeX),\(pose.gazeY) step \(pose.step)") }
    }
    check(poses.count > 150, "every pose is enumerated", "\(poses.count)")
    check(blank == 0, "all \(poses.count) poses draw something", "\(blank) blank")
    check(heavy == 0, "no pose floods the canvas", "\(heavy)")
    check(coloured == 0, "all poses are alpha-only artwork (every inked pixel is black)", "\(coloured)")
    check(clipped.isEmpty, "no pose is clipped at the edge of the canvas", clipped.prefix(5).joined(separator: "; "))

    // The icons must be told apart at a glance.
    func difference(_ a: InkStats?, _ b: InkStats?) -> Int {
        guard let x = a?.alpha, let y = b?.alpha, x.count == y.count else { return 0 }
        return zip(x, y).filter { abs(Int($0.0) - Int($0.1)) > 96 }.count
    }
    let all = EyeIcon.allCases
    var closest = (Int.max, "")
    for i in 0..<all.count {
        for j in (i + 1)..<all.count {
            let d = difference(resting[all[i]], resting[all[j]])
            if d < closest.0 { closest = (d, "\(all[i].rawValue) / \(all[j].rawValue)") }
        }
    }
    check(closest.0 >= 60, "every pair of icons differs clearly (closest pair: \(closest.1), \(closest.0) px)")
    if let sleepy = resting[.sleepy], let wide = resting[.wideOpen] {
        check(sleepy.inked < wide.inked, "the off icon is lighter than the screen-on icon", "\(sleepy.inked) vs \(wide.inked)")
    }

    // Animation frames really change the picture.
    for icon in EyeIcon.allCases where icon.blinks {
        let open = stats(EyePose(icon)), half = stats(EyePose(icon, lid: 1)), shut = stats(EyePose(icon, lid: 2))
        check(difference(open, half) > 40 && difference(half, shut) > 40, "\(icon.rawValue): blink frames differ from the open eye")
    }
    for icon in EyeIcon.allCases where icon.followsPointer {
        check(difference(stats(EyePose(icon, gazeX: -2)), stats(EyePose(icon, gazeX: 2))) > 30,
              "\(icon.rawValue): the pupil moves with the pointer")
    }
    check(difference(stats(EyePose(.sideGlance, gazeX: -2)), stats(EyePose(.sideGlance, gazeX: 2))) == 0,
          "side-glance: ignores the pointer (it is watching the other app)")
    check(difference(stats(EyePose(.crossEyed, step: 0)), stats(EyePose(.crossEyed, step: dizzySteps / 2))) > 40,
          "cross-eyed: dizzy wobble frames differ")
    check(difference(stats(EyePose(.yawn, step: 1)), stats(EyePose(.yawn, step: 2))) > 40, "yawn: the mouth opens")
    check(difference(stats(EyePose(.closedZzz, step: 0)), stats(EyePose(.closedZzz, step: 2))) > 30, "closed-zzz: the z's appear one by one")

    check(renderContactSheet() != nil, "contact sheet renders")
    check(renderAnimationSheet() != nil, "animation sheet renders")
    print("icon self-test: \(passes) passed, \(failures) failed")
    return failures == 0 ? 0 : 1
}
