import Foundation
import CoreGraphics
import CoreText

let W = 1920
let H = 1080
let FPS = 60
let TOTAL_FRAMES = 1230 // 20.50 seconds
let N_BARS = 32

// Load precomputed 60fps audio RMS + 32-bar envelopes
let envPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "demo/envelope.bin"
let envData = try Data(contentsOf: URL(fileURLWithPath: envPath))
let envFloats: [Float] = envData.withUnsafeBytes { raw in
    let ptr = raw.bindMemory(to: Float.self)
    return Array(ptr)
}

func clamp(_ x: Double, _ lo: Double = 0.0, _ hi: Double = 1.0) -> Double {
    return min(hi, max(lo, x))
}

func easeOutCubic(_ x: Double) -> Double {
    let u = clamp(x)
    let inv = 1.0 - u
    return 1.0 - inv * inv * inv
}

func easeInOutCubic(_ x: Double) -> Double {
    let u = clamp(x)
    return u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2
}

func fadeWindow(_ t: Double, start: Double, end: Double, fade: Double = 0.30) -> Double {
    let a = easeOutCubic((t - start) / fade)
    let b = easeOutCubic((end - t) / fade)
    return min(a, b)
}

func rgba(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1.0) -> CGColor {
    return CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [CGFloat(r), CGFloat(g), CGFloat(b), CGFloat(a)])!
}

// Palette (minimalist dark sage + crisp white + warm millet gold)
let colBgCenter = rgba(0.235, 0.325, 0.245, 1.0) // #3C533E
let colBgEdge   = rgba(0.172, 0.243, 0.180, 1.0) // #2C3E2E
let colWhite    = rgba(0.969, 0.980, 0.969, 1.0) // #F7FAF7
let colMuted    = rgba(0.815, 0.865, 0.822, 1.0) // #D0DDD2
let colGold     = rgba(0.898, 0.765, 0.384, 1.0) // #E5C362
let colGoldHi   = rgba(0.965, 0.855, 0.525, 1.0) // #F6DA86
let colGoldDark = rgba(0.765, 0.612, 0.245, 1.0) // #C39C3F
let colVisor    = rgba(0.115, 0.165, 0.125, 1.0) // #1D2A20
let colMint     = rgba(0.545, 0.902, 0.714, 1.0) // #8BE6B6
let colPink     = rgba(0.957, 0.643, 0.722, 0.88) // #F4A4B8

// Font cache
var fontCache: [String: CTFont] = [:]
func getFont(_ name: String, _ size: CGFloat) -> CTFont {
    let key = "\(name):\(size)"
    if let f = fontCache[key] { return f }
    let f = CTFontCreateWithName(name as CFString, size, nil)
    fontCache[key] = f
    return f
}

enum TextAlign { case left, center, right }

func drawText(_ ctx: CGContext, _ str: String, x: Double, y: Double,
              fontName: String = "HiraginoSans-W6", size: Double,
              color: CGColor, alpha: Double = 1.0, align: TextAlign = .center) {
    if alpha <= 0.004 { return }
    let font = getFont(fontName, CGFloat(size))
    let attrs: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
        NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): color
    ]
    let astr = NSAttributedString(string: str, attributes: attrs)
    let line = CTLineCreateWithAttributedString(astr)
    var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
    let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)

    var dx = CGFloat(x)
    switch align {
    case .left: break
    case .center: dx -= CGFloat(width) * 0.5
    case .right: dx -= CGFloat(width)
    }

    ctx.saveGState()
    ctx.setAlpha(CGFloat(alpha))
    // Current context is top-down (Y increases downward); flip locally around baseline y
    ctx.translateBy(x: dx, y: CGFloat(y))
    ctx.scaleBy(x: 1.0, y: -1.0)
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: 0, y: -ascent * 0.32)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

func fillRoundedRect(_ ctx: CGContext, x: Double, y: Double, w: Double, h: Double, r: Double, color: CGColor, alpha: Double = 1.0) {
    if alpha <= 0.004 || w <= 0 || h <= 0 { return }
    ctx.saveGState()
    ctx.setAlpha(CGFloat(alpha))
    let rect = CGRect(x: x, y: y, width: w, height: h)
    let rr = min(r, min(w, h) * 0.5)
    let path = CGPath(roundedRect: rect, cornerWidth: CGFloat(rr), cornerHeight: CGFloat(rr), transform: nil)
    ctx.addPath(path)
    ctx.setFillColor(color)
    ctx.fillPath()
    ctx.restoreGState()
}

func strokeRoundedRect(_ ctx: CGContext, x: Double, y: Double, w: Double, h: Double, r: Double, color: CGColor, lineWidth: Double = 2.0, alpha: Double = 1.0) {
    if alpha <= 0.004 || w <= 0 || h <= 0 { return }
    ctx.saveGState()
    ctx.setAlpha(CGFloat(alpha))
    let rect = CGRect(x: x, y: y, width: w, height: h)
    let rr = min(r, min(w, h) * 0.5)
    let path = CGPath(roundedRect: rect, cornerWidth: CGFloat(rr), cornerHeight: CGFloat(rr), transform: nil)
    ctx.addPath(path)
    ctx.setStrokeColor(color)
    ctx.setLineWidth(CGFloat(lineWidth))
    ctx.strokePath()
    ctx.restoreGState()
}

// Cute golden millet-grain chibi mascot ("awa-chan")
func drawMascot(_ ctx: CGContext, cx: Double, cy: Double, scale: Double,
                t: Double, voiceLevel: Double, alpha: Double = 1.0, waveArm: Bool = false) {
    if alpha <= 0.004 { return }
    let bob = sin(t * 3.6) * 4.5 * scale
    let blinkPhase = t.truncatingRemainder(dividingBy: 3.7)
    let isBlinking = (blinkPhase > 3.52 && blinkPhase < 3.66)

    ctx.saveGState()
    ctx.setAlpha(CGFloat(alpha))
    ctx.translateBy(x: CGFloat(cx), y: CGFloat(cy + bob))
    ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))

    // Soft ground shadow
    ctx.setFillColor(rgba(0, 0, 0, 0.24))
    ctx.fillEllipse(in: CGRect(x: -44, y: 66 - bob / scale * 0.4, width: 88, height: 18))

    // Tiny golden legs & arms
    ctx.setStrokeColor(colGold)
    ctx.setLineCap(.round)
    ctx.setLineWidth(10.0)
    // Legs
    ctx.move(to: CGPoint(x: -22, y: 48)); ctx.addLine(to: CGPoint(x: -27, y: 66)); ctx.strokePath()
    ctx.move(to: CGPoint(x: 22, y: 48)); ctx.addLine(to: CGPoint(x: 27, y: 66)); ctx.strokePath()
    // Left arm
    let lArmY = waveArm ? -4.0 + sin(t * 10.0) * 12.0 : 18.0 + sin(t * 3.6) * 3.0
    ctx.move(to: CGPoint(x: -48, y: 10)); ctx.addLine(to: CGPoint(x: -68, y: lArmY)); ctx.strokePath()
    // Right arm
    let rArmY = waveArm ? -16.0 + sin(t * 11.0 + 0.8) * 14.0 : 18.0 - sin(t * 3.6) * 3.0
    ctx.move(to: CGPoint(x: 48, y: 10)); ctx.addLine(to: CGPoint(x: 68, y: rArmY)); ctx.strokePath()

    // Golden millet grain body (oval with gentle warm gradient)
    let bodyRect = CGRect(x: -56, y: -60, width: 112, height: 120)
    ctx.saveGState()
    ctx.addEllipse(in: bodyRect)
    ctx.clip()
    let cs = CGColorSpaceCreateDeviceRGB()
    let grad = CGGradient(colorsSpace: cs, colors: [colGoldHi, colGold, colGoldDark] as CFArray, locations: [0.0, 0.65, 1.0])!
    ctx.drawRadialGradient(grad,
                           startCenter: CGPoint(x: -18, y: -26), startRadius: 6,
                           endCenter: CGPoint(x: 8, y: 10), endRadius: 82,
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()

    // Little top sprout / millet ear highlight
    ctx.setFillColor(rgba(1, 1, 1, 0.25))
    ctx.fillEllipse(in: CGRect(x: -24, y: -48, width: 22, height: 11))

    // Dark screen visor face
    fillRoundedRect(ctx, x: -42, y: -32, w: 84, h: 58, r: 22, color: colVisor)

    // Eyes (mint green, blinking smoothly)
    if isBlinking {
        ctx.setStrokeColor(colMint)
        ctx.setLineWidth(4.5)
        ctx.move(to: CGPoint(x: -26, y: -4)); ctx.addLine(to: CGPoint(x: -12, y: -4)); ctx.strokePath()
        ctx.move(to: CGPoint(x: 12, y: -4)); ctx.addLine(to: CGPoint(x: 26, y: -4)); ctx.strokePath()
    } else {
        ctx.setFillColor(colMint)
        ctx.fillEllipse(in: CGRect(x: -27, y: -13, width: 16, height: 16))
        ctx.fillEllipse(in: CGRect(x: 11, y: -13, width: 16, height: 16))
        // Eye sparkles
        ctx.setFillColor(colWhite)
        ctx.fillEllipse(in: CGRect(x: -24, y: -11, width: 5.5, height: 5.5))
        ctx.fillEllipse(in: CGRect(x: 14, y: -11, width: 5.5, height: 5.5))
    }

    // Pink cheeks
    ctx.setFillColor(colPink)
    ctx.fillEllipse(in: CGRect(x: -36, y: 6, width: 14, height: 7.5))
    ctx.fillEllipse(in: CGRect(x: 22, y: 6, width: 14, height: 7.5))

    // Mouth synced to voiceLevel
    let openAmt = clamp(voiceLevel * 1.4, 0.0, 1.0)
    if openAmt > 0.16 {
        let mh = 5.0 + openAmt * 11.0
        let mw = 12.0 + openAmt * 5.0
        ctx.setFillColor(colMint)
        ctx.fillEllipse(in: CGRect(x: -mw * 0.5, y: 7.0, width: mw, height: mh))
    } else {
        ctx.setStrokeColor(colMint)
        ctx.setLineWidth(3.4)
        ctx.move(to: CGPoint(x: -7, y: 10))
        ctx.addQuadCurve(to: CGPoint(x: 7, y: 10), control: CGPoint(x: 0, y: 17))
        ctx.strokePath()
    }

    ctx.restoreGState()
}

// Center-mirrored vertical bar waveform (signature kome-tts style!)
func drawWaveformBars(_ ctx: CGContext, cx: Double, cy: Double, width: Double, maxHalfH: Double,
                      bars: [Float], active: Bool, alpha: Double) {
    if alpha <= 0.004 { return }
    let n = bars.count
    let gap = 7.0
    let bw = (width - gap * Double(n - 1)) / Double(n)
    let x0 = cx - width * 0.5
    for i in 0..<n {
        let rawV = Double(bars[i])
        let v = active ? max(0.06, min(1.0, rawV)) : 0.055
        let bh = v * maxHalfH * 2.0
        let x = x0 + Double(i) * (bw + gap)
        let y = cy - bh * 0.5
        let col = active ? colGold : rgba(0.88, 0.92, 0.89, 0.35)
        fillRoundedRect(ctx, x: x, y: y, w: bw, h: bh, r: bw * 0.5, color: col, alpha: alpha)
    }
}

// Persistent top-right HUD
func drawHUD(_ ctx: CGContext, t: Double, rms: Double) {
    let showG2p = (t >= 11.65 && t < 16.40)
    let label = showG2p
        ? "話しているのは awa-voice-2kb.k2fn (2.0 KB) + awa-g2p-5kb.ag2u (5.5 KB)"
        : "話しているのは awa-voice-2kb.k2fn (2.0 KB)"
    let hudAlpha = easeOutCubic(t / 0.45)

    // Subtle speaking indicator dot
    let dotGlow = 0.45 + 0.55 * clamp(rms * 1.5)
    let pillW = showG2p ? 720.0 : 485.0
    let pillX = Double(W) - 56.0 - pillW
    let pillY = 38.0
    fillRoundedRect(ctx, x: pillX, y: pillY, w: pillW, h: 46, r: 23, color: rgba(0.09, 0.14, 0.10, 0.46), alpha: hudAlpha)
    strokeRoundedRect(ctx, x: pillX, y: pillY, w: pillW, h: 46, r: 23, color: rgba(1, 1, 1, 0.12), lineWidth: 1.5, alpha: hudAlpha)

    ctx.saveGState()
    ctx.setAlpha(CGFloat(hudAlpha * dotGlow))
    ctx.setFillColor(colGoldHi)
    ctx.fillEllipse(in: CGRect(x: pillX + 20, y: pillY + 17, width: 12, height: 12))
    ctx.restoreGState()

    drawText(ctx, label, x: pillX + 44, y: pillY + 24, fontName: "HiraginoSans-W3", size: 19, color: colMuted, alpha: hudAlpha, align: .left)
}

func drawSubtitle(_ ctx: CGContext, _ text: String, alpha: Double) {
    if alpha <= 0.004 { return }
    let y = Double(H) - 108.0
    drawText(ctx, text, x: Double(W) * 0.5, y: y, fontName: "HiraginoSans-W6", size: 36, color: colWhite, alpha: alpha, align: .center)
}

// Allocate single reusable RGBA pixel buffer + pre-rendered background buffer (20x faster!)
let bytesPerRow = W * 4
let bufSize = bytesPerRow * H
let rawBuf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 64)
let bgBuf  = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 64)
defer { rawBuf.deallocate(); bgBuf.deallocate() }

let cs = CGColorSpaceCreateDeviceRGB()
let bgGrad = CGGradient(colorsSpace: cs, colors: [colBgCenter, colBgEdge] as CFArray, locations: [0.0, 1.0])!
do {
    let bgCtx = CGContext(data: bgBuf, width: W, height: H, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                          space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    bgCtx.drawRadialGradient(bgGrad,
                             startCenter: CGPoint(x: Double(W) * 0.5, y: Double(H) * 0.58), startRadius: 40,
                             endCenter: CGPoint(x: Double(W) * 0.5, y: Double(H) * 0.5), endRadius: 1220,
                             options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

let ctx = CGContext(data: rawBuf, width: W, height: H, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

let stdoutHandle = FileHandle.standardOutput

for f in 0..<TOTAL_FRAMES {
    let t = Double(f) / Double(FPS)
    let baseIdx = f * (N_BARS + 1)
    let rms = Double(envFloats[baseIdx])
    let bars = Array(envFloats[(baseIdx + 1)..<(baseIdx + 1 + N_BARS)])

    // 1. Copy pre-rendered radial sage background (instant memcpy!)
    memcpy(rawBuf, bgBuf, bufSize)

    ctx.saveGState()
    ctx.translateBy(x: 0, y: CGFloat(H))
    ctx.scaleBy(x: 1, y: -1)

    // ================= SCENE 1 (0.00 - 4.30s): Hero 2.0 KB + Proportional Bar Chart =================
    let s1 = fadeWindow(t, start: 0.0, end: 4.30, fade: 0.35)
    if s1 > 0.004 {
        let uHero = easeOutCubic(t / 0.70)
        // Animated hero KB readout
        let displayKB = 2.0 + (1.0 - uHero) * 3098.0
        let heroStr = uHero > 0.96 ? "2.0 KB" : String(format: "%.0f KB", displayKB)

        drawText(ctx, heroStr, x: Double(W) * 0.5, y: 270 - (1.0 - uHero) * 18,
                 fontName: "HiraginoSans-W7", size: 152, color: colGold, alpha: s1)
        drawText(ctx, "2,016 bytes  —  24 kHz 日本語ニューラル音声合成", x: Double(W) * 0.5, y: 372,
                 fontName: "HiraginoSans-W3", size: 30, color: colMuted, alpha: s1 * easeOutCubic((t - 0.25) / 0.45))

        // Badge: 99.94% smaller
        let bAlpha = s1 * easeOutCubic((t - 0.45) / 0.45)
        fillRoundedRect(ctx, x: Double(W) * 0.5 - 190, y: 418, w: 380, h: 48, r: 24,
                        color: rgba(0.898, 0.765, 0.384, 0.18), alpha: bAlpha)
        strokeRoundedRect(ctx, x: Double(W) * 0.5 - 190, y: 418, w: 380, h: 48, r: 24,
                          color: rgba(0.898, 0.765, 0.384, 0.55), lineWidth: 1.8, alpha: bAlpha)
        drawText(ctx, "chibi-tts より 99.94% 小さく", x: Double(W) * 0.5, y: 443,
                 fontName: "HiraginoSans-W6", size: 23, color: colGoldHi, alpha: bAlpha)

        // Horizontal proportional comparison bars
        let barLeft = 420.0
        let barMaxW = 940.0
        let rows: [(String, String, Double, Bool, Double)] = [
            ("chibi-tts", "3.1 MB", 1.000, false, 0.55),
            ("kome-min",  "15.8 KB", 0.095, false, 0.80),
            ("awa-tts",   "2.0 KB", 0.016, true,  1.05),
        ]
        for (idx, row) in rows.enumerated() {
            let ry = 550.0 + Double(idx) * 98.0
            let ru = easeOutCubic((t - row.4) / 0.55)
            let ra = s1 * ru
            let nameCol = row.3 ? colGoldHi : colMuted
            let sizeCol = row.3 ? colGold : colMuted
            drawText(ctx, row.0, x: barLeft - 28, y: ry + 20,
                     fontName: row.3 ? "HiraginoSans-W6" : "HiraginoSans-W3",
                     size: row.3 ? 32 : 28, color: nameCol, alpha: ra, align: .right)

            // Track
            fillRoundedRect(ctx, x: barLeft, y: ry, w: barMaxW, h: 36, r: 18,
                            color: rgba(1, 1, 1, 0.07), alpha: ra)
            // Fill
            let fw = max(16.0, barMaxW * row.2 * ru)
            fillRoundedRect(ctx, x: barLeft, y: ry, w: fw, h: 36, r: 18,
                            color: row.3 ? colGold : rgba(0.86, 0.90, 0.87, 0.42), alpha: ra)
            drawText(ctx, row.1, x: barLeft + barMaxW + 28, y: ry + 20,
                     fontName: row.3 ? "HiraginoSans-W7" : "HiraginoSans-W3",
                     size: row.3 ? 32 : 27, color: sizeCol, alpha: ra, align: .left)
            if row.3 {
                drawMascot(ctx, cx: barLeft + fw + 34, cy: ry + 16, scale: 0.25, t: t, voiceLevel: rms, alpha: ra)
            }
        }

        // Subtitle for line1
        let sub1 = fadeWindow(t, start: 0.48, end: 3.75, fade: 0.22) * s1
        drawSubtitle(ctx, "「たった 2 キロバイトの音声合成。」", alpha: sub1)
    }

    // ================= SCENE 2 (4.30 - 7.40s): Mascot + Title Reveal =================
    let s2 = fadeWindow(t, start: 4.30, end: 7.40, fade: 0.35)
    if s2 > 0.004 {
        let u2 = easeOutCubic((t - 4.30) / 0.60)
        let mScale = 1.48 * (0.85 + 0.15 * u2)
        drawMascot(ctx, cx: Double(W) * 0.5, cy: 365, scale: mScale, t: t, voiceLevel: rms, alpha: s2)

        drawText(ctx, "awa-tts", x: Double(W) * 0.5, y: 585 + (1.0 - u2) * 18,
                 fontName: "HiraginoSans-W7", size: 112, color: colWhite, alpha: s2)

        let uTag = easeOutCubic((t - 4.65) / 0.55)
        drawText(ctx, "2.0 KB 音声合成  +  5.5 KB 漢字G2P", x: Double(W) * 0.5, y: 690,
                 fontName: "HiraginoSans-W3", size: 36, color: colGoldHi, alpha: s2 * uTag)

        drawText(ctx, "極小モデルだけで、漢字の日本語をそのまま 24 kHz 発話", x: Double(W) * 0.5, y: 750,
                 fontName: "HiraginoSans-W3", size: 25, color: colMuted, alpha: s2 * uTag * 0.85)

        let sub2 = fadeWindow(t, start: 4.82, end: 6.85, fade: 0.20) * s2
        drawSubtitle(ctx, "「awa-tts です。」", alpha: sub2)
    }

    // ================= SCENE 3 (7.40 - 16.40s): Side-by-Side Live Voice Demo =================
    let s3 = fadeWindow(t, start: 7.40, end: 16.40, fade: 0.35)
    if s3 > 0.004 {
        // Active side transition at t = 11.65s
        let rightFactor = easeInOutCubic((t - 11.45) / 0.45)
        let leftFocus = 1.0 - rightFactor
        let leftAlpha = s3 * (0.30 + 0.70 * leftFocus)
        let rightAlpha = s3 * (0.30 + 0.70 * rightFactor)

        let leftX = Double(W) * 0.27
        let rightX = Double(W) * 0.73

        // Subtle center vertical hairline divider
        fillRoundedRect(ctx, x: Double(W) * 0.5 - 1, y: 185, w: 2, h: 615, r: 1,
                        color: rgba(1, 1, 1, 0.11), alpha: s3)

        // --- LEFT COLUMN: awa-tts (2.0 KB Voice) ---
        drawMascot(ctx, cx: leftX, cy: 270, scale: 0.85, t: t,
                   voiceLevel: leftFocus > 0.5 ? rms : 0.0, alpha: leftAlpha)
        drawText(ctx, "awa-tts", x: leftX, y: 392,
                 fontName: "HiraginoSans-W7", size: 48,
                 color: leftFocus > 0.5 ? colWhite : colMuted, alpha: leftAlpha)
        drawText(ctx, "2.0 KB 音声モデル", x: leftX, y: 446,
                 fontName: "HiraginoSans-W6", size: 26,
                 color: leftFocus > 0.5 ? colGold : colMuted, alpha: leftAlpha)

        // Left center-mirrored reactive bar waveform
        drawWaveformBars(ctx, cx: leftX, cy: 618, width: 640, maxHalfH: 108,
                         bars: bars, active: leftFocus > 0.5, alpha: leftAlpha)

        // --- RIGHT COLUMN: awa-tts + awa-g2p (7.5 KB Full Kanji -> Speech) ---
        drawMascot(ctx, cx: rightX, cy: 270, scale: 0.85, t: t,
                   voiceLevel: rightFactor > 0.5 ? rms : 0.0, alpha: rightAlpha)
        // Small "+G2P" gold tag beside mascot
        fillRoundedRect(ctx, x: rightX + 58, y: 214, w: 96, h: 36, r: 18,
                        color: rgba(0.898, 0.765, 0.384, 0.22), alpha: rightAlpha)
        strokeRoundedRect(ctx, x: rightX + 58, y: 214, w: 96, h: 36, r: 18,
                          color: colGold, lineWidth: 1.8, alpha: rightAlpha)
        drawText(ctx, "+G2P", x: rightX + 106, y: 233,
                 fontName: "HiraginoSans-W7", size: 19, color: colGoldHi, alpha: rightAlpha)

        drawText(ctx, "awa-tts + awa-g2p", x: rightX, y: 392,
                 fontName: "HiraginoSans-W7", size: 48,
                 color: rightFactor > 0.5 ? colWhite : colMuted, alpha: rightAlpha)
        drawText(ctx, "2.0 KB 音声 + 5.5 KB 漢字G2P (計 7.5 KB)", x: rightX, y: 446,
                 fontName: "HiraginoSans-W6", size: 24,
                 color: rightFactor > 0.5 ? colGold : colMuted, alpha: rightAlpha)

        // Right center-mirrored reactive bar waveform
        drawWaveformBars(ctx, cx: rightX, cy: 618, width: 640, maxHalfH: 108,
                         bars: bars, active: rightFactor > 0.5, alpha: rightAlpha)

        // Live G2P reading preview pill during Right side
        let g2pPillAlpha = fadeWindow(t, start: 11.95, end: 16.05, fade: 0.25) * s3
        if g2pPillAlpha > 0.004 {
            let pw = 960.0
            let px = Double(W) * 0.5 - pw * 0.5
            let py = 842.0
            fillRoundedRect(ctx, x: px, y: py, w: pw, h: 50, r: 25,
                            color: rgba(0.10, 0.16, 0.11, 0.58), alpha: g2pPillAlpha)
            strokeRoundedRect(ctx, x: px, y: py, w: pw, h: 50, r: 25,
                              color: rgba(0.898, 0.765, 0.384, 0.42), lineWidth: 1.5, alpha: g2pPillAlpha)
            drawText(ctx, "5.5 KB G2P →  カンジモ/ソノママヨメマ'ス_アシタノテンキワ/ハレデス",
                     x: Double(W) * 0.5, y: py + 26, fontName: "HiraginoSans-W3", size: 22,
                     color: colGoldHi, alpha: g2pPillAlpha)
        }

        // Subtitles for Line 3 & Line 4
        let sub3 = fadeWindow(t, start: 7.85, end: 11.35, fade: 0.22) * s3
        drawSubtitle(ctx, "「おはようございます。今日もいい天気ですね。」", alpha: sub3)

        let sub4 = fadeWindow(t, start: 11.95, end: 16.05, fade: 0.22) * s3
        drawSubtitle(ctx, "「漢字もそのまま読めます。明日の天気は晴れです。」", alpha: sub4)
    }

    // ================= SCENE 4 (16.40 - 20.50s): Outro + WASM Demo + Platform Footer =================
    let s4 = fadeWindow(t, start: 16.40, end: 20.50, fade: 0.40)
    if s4 > 0.004 {
        let u4 = easeOutCubic((t - 16.40) / 0.55)
        drawMascot(ctx, cx: Double(W) * 0.5, cy: 325, scale: 1.32, t: t, voiceLevel: rms, alpha: s4, waveArm: true)

        drawText(ctx, "awa-tts", x: Double(W) * 0.5, y: 525 + (1.0 - u4) * 16,
                 fontName: "HiraginoSans-W7", size: 102, color: colWhite, alpha: s4)

        // Gold highlight stats pill
        let pw = 920.0
        let px = Double(W) * 0.5 - pw * 0.5
        let py = 602.0
        fillRoundedRect(ctx, x: px, y: py, w: pw, h: 66, r: 33,
                        color: rgba(0.898, 0.765, 0.384, 0.16), alpha: s4)
        strokeRoundedRect(ctx, x: px, y: py, w: pw, h: 66, r: 33,
                          color: rgba(0.898, 0.765, 0.384, 0.55), lineWidth: 2.0, alpha: s4)
        drawText(ctx, "2.0 KB 音声  ·  5.5 KB 漢字G2P  ·  44 KB ブラウザWASMデモ",
                 x: Double(W) * 0.5, y: py + 34, fontName: "HiraginoSans-W6", size: 28,
                 color: colGoldHi, alpha: s4)

        // Footer specs
        drawText(ctx, "完全オフライン  ·  C++20 / WebAssembly  ·  macOS / Linux / Windows  ·  Apache-2.0",
                 x: Double(W) * 0.5, y: 740, fontName: "HiraginoSans-W3", size: 24,
                 color: colMuted, alpha: s4 * 0.85)

        // Small live waveform below CTA while speaking
        drawWaveformBars(ctx, cx: Double(W) * 0.5, cy: 842, width: 420, maxHalfH: 36,
                         bars: bars, active: true, alpha: s4 * 0.85)

        let sub5 = fadeWindow(t, start: 16.88, end: 19.65, fade: 0.22) * s4
        drawSubtitle(ctx, "「ブラウザでも、すぐ試せます。」", alpha: sub5)
    }

    // Persistent top-right HUD (on top of all scenes)
    drawHUD(ctx, t: t, rms: rms)

    ctx.restoreGState()

    // Write raw RGBA frame directly to stdout
    let frameData = Data(bytesNoCopy: rawBuf, count: bufSize, deallocator: .none)
    stdoutHandle.write(frameData)
}
