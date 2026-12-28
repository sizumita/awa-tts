import Foundation
import CoreGraphics
import CoreText

let W = 1920
let H = 1080
let FPS = 60
let TOTAL_FRAMES = 1788 // 29.80 seconds
let N_BARS = 32

let envPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "demo/cmp_envelope.bin"
let envData = try Data(contentsOf: URL(fileURLWithPath: envPath))
let envFloats: [Float] = envData.withUnsafeBytes { raw in
    Array(raw.bindMemory(to: Float.self))
}

func clamp(_ x: Double, _ lo: Double = 0.0, _ hi: Double = 1.0) -> Double { min(hi, max(lo, x)) }
func easeOutCubic(_ x: Double) -> Double { let u = clamp(x); let inv = 1.0 - u; return 1.0 - inv * inv * inv }
func easeInOutCubic(_ x: Double) -> Double { let u = clamp(x); return u < 0.5 ? 4*u*u*u : 1 - pow(-2*u + 2, 3)/2 }
func fadeWindow(_ t: Double, start: Double, end: Double, fade: Double = 0.30) -> Double {
    min(easeOutCubic((t - start) / fade), easeOutCubic((end - t) / fade))
}
func rgba(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1.0) -> CGColor {
    CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [CGFloat(r), CGFloat(g), CGFloat(b), CGFloat(a)])!
}

let colBgCenter = rgba(0.235, 0.325, 0.245, 1.0)
let colBgEdge   = rgba(0.172, 0.243, 0.180, 1.0)
let colWhite    = rgba(0.969, 0.980, 0.969, 1.0)
let colMuted    = rgba(0.815, 0.865, 0.822, 1.0)
let colGold     = rgba(0.898, 0.765, 0.384, 1.0)
let colGoldHi   = rgba(0.965, 0.855, 0.525, 1.0)
let colGoldDark = rgba(0.765, 0.612, 0.245, 1.0)
let colVisor    = rgba(0.115, 0.165, 0.125, 1.0)
let colMint     = rgba(0.545, 0.902, 0.714, 1.0)
let colPink     = rgba(0.957, 0.643, 0.722, 0.88)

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
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: str, attributes: attrs))
    var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
    let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
    var dx = CGFloat(x)
    if align == .center { dx -= CGFloat(width) * 0.5 }
    else if align == .right { dx -= CGFloat(width) }

    ctx.saveGState()
    ctx.setAlpha(CGFloat(alpha))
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
    let rr = min(r, min(w, h) * 0.5)
    ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: CGFloat(rr), cornerHeight: CGFloat(rr), transform: nil))
    ctx.setFillColor(color)
    ctx.fillPath()
    ctx.restoreGState()
}

func strokeRoundedRect(_ ctx: CGContext, x: Double, y: Double, w: Double, h: Double, r: Double, color: CGColor, lineWidth: Double = 2.0, alpha: Double = 1.0) {
    if alpha <= 0.004 || w <= 0 || h <= 0 { return }
    ctx.saveGState()
    ctx.setAlpha(CGFloat(alpha))
    let rr = min(r, min(w, h) * 0.5)
    ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: CGFloat(rr), cornerHeight: CGFloat(rr), transform: nil))
    ctx.setStrokeColor(color)
    ctx.setLineWidth(CGFloat(lineWidth))
    ctx.strokePath()
    ctx.restoreGState()
}

func drawMascot(_ ctx: CGContext, cx: Double, cy: Double, scale: Double,
                t: Double, voiceLevel: Double, alpha: Double = 1.0, waveArm: Bool = false, phaseOff: Double = 0.0) {
    if alpha <= 0.004 { return }
    let bob = sin((t + phaseOff) * 3.6) * 4.5 * scale
    let blinkPhase = (t + phaseOff).truncatingRemainder(dividingBy: 3.7)
    let isBlinking = (blinkPhase > 3.52 && blinkPhase < 3.66)

    ctx.saveGState()
    ctx.setAlpha(CGFloat(alpha))
    ctx.translateBy(x: CGFloat(cx), y: CGFloat(cy + bob))
    ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))

    ctx.setFillColor(rgba(0, 0, 0, 0.24))
    ctx.fillEllipse(in: CGRect(x: -44, y: 66 - bob / scale * 0.4, width: 88, height: 18))

    ctx.setStrokeColor(colGold)
    ctx.setLineCap(.round)
    ctx.setLineWidth(10.0)
    ctx.move(to: CGPoint(x: -22, y: 48)); ctx.addLine(to: CGPoint(x: -27, y: 66)); ctx.strokePath()
    ctx.move(to: CGPoint(x: 22, y: 48)); ctx.addLine(to: CGPoint(x: 27, y: 66)); ctx.strokePath()
    let lArmY = waveArm ? -4.0 + sin(t * 10.0) * 12.0 : 18.0 + sin((t + phaseOff) * 3.6) * 3.0
    ctx.move(to: CGPoint(x: -48, y: 10)); ctx.addLine(to: CGPoint(x: -68, y: lArmY)); ctx.strokePath()
    let rArmY = waveArm ? -16.0 + sin(t * 11.0 + 0.8) * 14.0 : 18.0 - sin((t + phaseOff) * 3.6) * 3.0
    ctx.move(to: CGPoint(x: 48, y: 10)); ctx.addLine(to: CGPoint(x: 68, y: rArmY)); ctx.strokePath()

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

    ctx.setFillColor(rgba(1, 1, 1, 0.25))
    ctx.fillEllipse(in: CGRect(x: -24, y: -48, width: 22, height: 11))

    fillRoundedRect(ctx, x: -42, y: -32, w: 84, h: 58, r: 22, color: colVisor)

    if isBlinking {
        ctx.setStrokeColor(colMint); ctx.setLineWidth(4.5)
        ctx.move(to: CGPoint(x: -26, y: -4)); ctx.addLine(to: CGPoint(x: -12, y: -4)); ctx.strokePath()
        ctx.move(to: CGPoint(x: 12, y: -4)); ctx.addLine(to: CGPoint(x: 26, y: -4)); ctx.strokePath()
    } else {
        ctx.setFillColor(colMint)
        ctx.fillEllipse(in: CGRect(x: -27, y: -13, width: 16, height: 16))
        ctx.fillEllipse(in: CGRect(x: 11, y: -13, width: 16, height: 16))
        ctx.setFillColor(colWhite)
        ctx.fillEllipse(in: CGRect(x: -24, y: -11, width: 5.5, height: 5.5))
        ctx.fillEllipse(in: CGRect(x: 14, y: -11, width: 5.5, height: 5.5))
    }

    ctx.setFillColor(colPink)
    ctx.fillEllipse(in: CGRect(x: -36, y: 6, width: 14, height: 7.5))
    ctx.fillEllipse(in: CGRect(x: 22, y: 6, width: 14, height: 7.5))

    let openAmt = clamp(voiceLevel * 1.4, 0.0, 1.0)
    if openAmt > 0.16 {
        let mh = 5.0 + openAmt * 11.0
        let mw = 12.0 + openAmt * 5.0
        ctx.setFillColor(colMint)
        ctx.fillEllipse(in: CGRect(x: -mw * 0.5, y: 7.0, width: mw, height: mh))
    } else {
        ctx.setStrokeColor(colMint); ctx.setLineWidth(3.4)
        ctx.move(to: CGPoint(x: -7, y: 10))
        ctx.addQuadCurve(to: CGPoint(x: 7, y: 10), control: CGPoint(x: 0, y: 17))
        ctx.strokePath()
    }
    ctx.restoreGState()
}

func drawWaveformBars(_ ctx: CGContext, cx: Double, cy: Double, width: Double, maxHalfH: Double,
                      bars: [Float], active: Bool, alpha: Double) {
    if alpha <= 0.004 { return }
    let n = bars.count
    let gap = 7.0
    let bw = (width - gap * Double(n - 1)) / Double(n)
    let x0 = cx - width * 0.5
    for i in 0..<n {
        let v = active ? max(0.06, min(1.0, Double(bars[i]))) : 0.055
        let bh = v * maxHalfH * 2.0
        let x = x0 + Double(i) * (bw + gap)
        let y = cy - bh * 0.5
        let col = active ? colGold : rgba(0.88, 0.92, 0.89, 0.35)
        fillRoundedRect(ctx, x: x, y: y, w: bw, h: bh, r: bw * 0.5, color: col, alpha: alpha)
    }
}

func drawHUD(_ ctx: CGContext, t: Double, rms: Double) {
    let is754 = (t >= 11.40 && t < 16.65) || (t >= 20.65)
    let label = is754
        ? "話しているのは awa-voice-754b.a5v2 (754 B)"
        : "話しているのは awa-voice-2kb.k2fn (2,016 B)"
    let hudAlpha = easeOutCubic(t / 0.40)
    let dotGlow = 0.45 + 0.55 * clamp(rms * 1.5)
    let pillW = is754 ? 505.0 : 510.0
    let pillX = Double(W) - 56.0 - pillW
    let pillY = 38.0
    fillRoundedRect(ctx, x: pillX, y: pillY, w: pillW, h: 46, r: 23, color: rgba(0.09, 0.14, 0.10, 0.48), alpha: hudAlpha)
    strokeRoundedRect(ctx, x: pillX, y: pillY, w: pillW, h: 46, r: 23,
                      color: is754 ? rgba(0.898, 0.765, 0.384, 0.45) : rgba(1, 1, 1, 0.14), lineWidth: 1.5, alpha: hudAlpha)
    ctx.saveGState()
    ctx.setAlpha(CGFloat(hudAlpha * dotGlow))
    ctx.setFillColor(is754 ? colMint : colGoldHi)
    ctx.fillEllipse(in: CGRect(x: pillX + 20, y: pillY + 17, width: 12, height: 12))
    ctx.restoreGState()
    drawText(ctx, label, x: pillX + 44, y: pillY + 24, fontName: "HiraginoSans-W3", size: 19,
             color: is754 ? colGoldHi : colMuted, alpha: hudAlpha, align: .left)
}

func drawTopLeftBadge(_ ctx: CGContext, _ text: String, alpha: Double) {
    if alpha <= 0.004 { return }
    let w = 420.0
    fillRoundedRect(ctx, x: 56, y: 38, w: w, h: 46, r: 23, color: rgba(0.898, 0.765, 0.384, 0.16), alpha: alpha)
    strokeRoundedRect(ctx, x: 56, y: 38, w: w, h: 46, r: 23, color: rgba(0.898, 0.765, 0.384, 0.48), lineWidth: 1.5, alpha: alpha)
    drawText(ctx, text, x: 56 + w * 0.5, y: 62, fontName: "HiraginoSans-W6", size: 20, color: colGoldHi, alpha: alpha)
}

func drawSubtitle(_ ctx: CGContext, _ text: String, alpha: Double) {
    if alpha <= 0.004 { return }
    drawText(ctx, text, x: Double(W) * 0.5, y: Double(H) - 102.0, fontName: "HiraginoSans-W6", size: 36, color: colWhite, alpha: alpha)
}

func drawCompareSplit(_ ctx: CGContext, t: Double, rms: Double, bars: [Float],
                      sceneAlpha: Double, switchTime: Double, badgeText: String, subtitle: String, showG2pNote: Bool) {
    if sceneAlpha <= 0.004 { return }
    let rightFactor = easeInOutCubic((t - (switchTime - 0.18)) / 0.36)
    let leftFocus = 1.0 - rightFactor
    let leftAlpha = sceneAlpha * (0.28 + 0.72 * leftFocus)
    let rightAlpha = sceneAlpha * (0.28 + 0.72 * rightFactor)

    let leftX = Double(W) * 0.27
    let rightX = Double(W) * 0.73

    drawTopLeftBadge(ctx, badgeText, alpha: sceneAlpha)

    // Vertical divider + VS pill
    fillRoundedRect(ctx, x: Double(W) * 0.5 - 1, y: 170, w: 2, h: 620, r: 1, color: rgba(1, 1, 1, 0.11), alpha: sceneAlpha)
    fillRoundedRect(ctx, x: Double(W) * 0.5 - 32, y: 455, w: 64, h: 42, r: 21, color: rgba(0.14, 0.21, 0.15, 0.92), alpha: sceneAlpha)
    strokeRoundedRect(ctx, x: Double(W) * 0.5 - 32, y: 455, w: 64, h: 42, r: 21, color: rgba(1, 1, 1, 0.16), lineWidth: 1.5, alpha: sceneAlpha)
    drawText(ctx, "VS", x: Double(W) * 0.5, y: 477, fontName: "HiraginoSans-W7", size: 20, color: colMuted, alpha: sceneAlpha)

    // Left: 2,016 B (2.0 KB)
    drawMascot(ctx, cx: leftX, cy: 265, scale: 0.92, t: t, voiceLevel: leftFocus > 0.5 ? rms : 0.0, alpha: leftAlpha)
    drawText(ctx, "2.0 KB", x: leftX, y: 396, fontName: "HiraginoSans-W7", size: 62,
             color: leftFocus > 0.5 ? colGoldHi : colMuted, alpha: leftAlpha)
    drawText(ctx, "awa-voice-2kb.k2fn  (2,016 B)", x: leftX, y: 458, fontName: "HiraginoSans-W3", size: 23,
             color: leftFocus > 0.5 ? colWhite : colMuted, alpha: leftAlpha)
    drawWaveformBars(ctx, cx: leftX, cy: 615, width: 640, maxHalfH: 108, bars: bars, active: leftFocus > 0.5, alpha: leftAlpha)

    // Right: 754 B (0.74 KB) — cute proportionally smaller mascot + -63% tag!
    drawMascot(ctx, cx: rightX, cy: 278, scale: 0.64, t: t, voiceLevel: rightFactor > 0.5 ? rms : 0.0, alpha: rightAlpha, phaseOff: 1.1)
    fillRoundedRect(ctx, x: rightX + 46, y: 218, w: 96, h: 36, r: 18, color: rgba(0.545, 0.902, 0.714, 0.20), alpha: rightAlpha)
    strokeRoundedRect(ctx, x: rightX + 46, y: 218, w: 96, h: 36, r: 18, color: colMint, lineWidth: 1.8, alpha: rightAlpha)
    drawText(ctx, "-63%", x: rightX + 94, y: 237, fontName: "HiraginoSans-W7", size: 20, color: colMint, alpha: rightAlpha)

    drawText(ctx, "754 B", x: rightX, y: 396, fontName: "HiraginoSans-W7", size: 62,
             color: rightFactor > 0.5 ? colGoldHi : colMuted, alpha: rightAlpha)
    drawText(ctx, "awa-voice-754b.a5v2  (0.74 KB)", x: rightX, y: 458, fontName: "HiraginoSans-W3", size: 23,
             color: rightFactor > 0.5 ? colWhite : colMuted, alpha: rightAlpha)
    drawWaveformBars(ctx, cx: rightX, cy: 615, width: 640, maxHalfH: 108, bars: bars, active: rightFactor > 0.5, alpha: rightAlpha)

    if showG2pNote {
        let pw = 760.0
        fillRoundedRect(ctx, x: Double(W)*0.5 - pw*0.5, y: 840, w: pw, h: 46, r: 23,
                        color: rgba(0.10, 0.16, 0.11, 0.56), alpha: sceneAlpha)
        strokeRoundedRect(ctx, x: Double(W)*0.5 - pw*0.5, y: 840, w: pw, h: 46, r: 23,
                          color: rgba(0.898, 0.765, 0.384, 0.38), lineWidth: 1.5, alpha: sceneAlpha)
        drawText(ctx, "どちらも 5.5 KB 漢字G2P 経由で漢字テキストからそのまま発話",
                 x: Double(W)*0.5, y: 864, fontName: "HiraginoSans-W3", size: 21, color: colGoldHi, alpha: sceneAlpha)
    }

    drawSubtitle(ctx, subtitle, alpha: sceneAlpha)
}

// Pre-render background once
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
                             startCenter: CGPoint(x: Double(W)*0.5, y: Double(H)*0.58), startRadius: 40,
                             endCenter: CGPoint(x: Double(W)*0.5, y: Double(H)*0.5), endRadius: 1220,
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

    memcpy(rawBuf, bgBuf, bufSize)
    ctx.saveGState()
    ctx.translateBy(x: 0, y: CGFloat(H))
    ctx.scaleBy(x: 1, y: -1)

    // ================= SCENE 1 (0.00 - 6.20s): 2,016 B -> 754 B Hero & 4-Bar Chart =================
    let s1 = fadeWindow(t, start: 0.0, end: 6.20, fade: 0.35)
    if s1 > 0.004 {
        let uCount = easeOutCubic((t - 0.15) / 1.05)
        let curBytes = Int(round(2016.0 - (2016.0 - 754.0) * uCount))
        let heroStr = uCount > 0.96 ? "754 B" : "\(curBytes) B"

        drawText(ctx, heroStr, x: Double(W)*0.5, y: 242, fontName: "HiraginoSans-W7", size: 152, color: colGold, alpha: s1)
        drawText(ctx, "0.74 KB  —  awa-tts 極小 24 kHz 日本語音声合成モデル",
                 x: Double(W)*0.5, y: 344, fontName: "HiraginoSans-W3", size: 29, color: colMuted, alpha: s1 * easeOutCubic((t - 0.25) / 0.45))

        let bAlpha = s1 * easeOutCubic((t - 0.55) / 0.45)
        fillRoundedRect(ctx, x: Double(W)*0.5 - 305, y: 388, w: 610, h: 48, r: 24,
                        color: rgba(0.898, 0.765, 0.384, 0.18), alpha: bAlpha)
        strokeRoundedRect(ctx, x: Double(W)*0.5 - 305, y: 388, w: 610, h: 48, r: 24,
                          color: rgba(0.898, 0.765, 0.384, 0.55), lineWidth: 1.8, alpha: bAlpha)
        drawText(ctx, "chibi-tts より 99.98% 削減  ·  2 KB 版からさらに -63%",
                 x: Double(W)*0.5, y: 413, fontName: "HiraginoSans-W6", size: 22, color: colGoldHi, alpha: bAlpha)

        let barLeft = 450.0
        let barMaxW = 900.0
        let rows: [(String, String, Double, Int, Double)] = [
            ("chibi-tts",    "3.1 MB",  1.000, 0, 0.50),
            ("kome-min",     "15.8 KB", 0.105, 0, 0.75),
            ("awa-tts 2KB",  "2,016 B", 0.024, 1, 1.00),
            ("awa-tts 754B", "754 B",   0.011, 2, 1.30),
        ]
        for (idx, row) in rows.enumerated() {
            let ry = 496.0 + Double(idx) * 86.0
            let ru = easeOutCubic((t - row.4) / 0.55)
            let ra = s1 * ru
            let isHi = row.3 >= 1
            let is754 = row.3 == 2
            drawText(ctx, row.0, x: barLeft - 28, y: ry + 18,
                     fontName: isHi ? "HiraginoSans-W6" : "HiraginoSans-W3",
                     size: is754 ? 31 : (isHi ? 29 : 26),
                     color: is754 ? colMint : (isHi ? colGoldHi : colMuted), alpha: ra, align: .right)
            fillRoundedRect(ctx, x: barLeft, y: ry, w: barMaxW, h: 32, r: 16, color: rgba(1, 1, 1, 0.07), alpha: ra)
            let fw = max(12.0, barMaxW * row.2 * ru)
            let barCol = is754 ? colMint : (isHi ? colGold : rgba(0.86, 0.90, 0.87, 0.40))
            fillRoundedRect(ctx, x: barLeft, y: ry, w: fw, h: 32, r: 16, color: barCol, alpha: ra)
            drawText(ctx, row.1, x: barLeft + barMaxW + 26, y: ry + 18,
                     fontName: isHi ? "HiraginoSans-W7" : "HiraginoSans-W3",
                     size: is754 ? 31 : (isHi ? 29 : 26),
                     color: is754 ? colMint : (isHi ? colGold : colMuted), alpha: ra, align: .left)
            if is754 {
                drawMascot(ctx, cx: barLeft + fw + 30, cy: ry + 14, scale: 0.22, t: t, voiceLevel: rms, alpha: ra)
            }
        }

        let sub1 = fadeWindow(t, start: 0.30, end: 6.00, fade: 0.22) * s1
        drawSubtitle(ctx, "「2 キロバイトの音声モデルを、さらに 754 バイトまで小さくしました。」", alpha: sub1)
    }

    // ================= SCENE 2 (6.20 - 16.65s): Comparison #1 (Greeting) =================
    let s2 = fadeWindow(t, start: 6.20, end: 16.65, fade: 0.32)
    drawCompareSplit(ctx, t: t, rms: rms, bars: bars, sceneAlpha: s2, switchTime: 11.40,
                     badgeText: "聴き比べ ①  ·  同一セリフ比較",
                     subtitle: "「はじめまして。私はとても小さな音声合成です。」",
                     showG2pNote: false)

    // ================= SCENE 3 (16.65 - 24.75s): Comparison #2 (Conversation + 5.5KB G2P) =================
    let s3 = fadeWindow(t, start: 16.65, end: 24.75, fade: 0.32)
    drawCompareSplit(ctx, t: t, rms: rms, bars: bars, sceneAlpha: s3, switchTime: 20.65,
                     badgeText: "聴き比べ ②  ·  会話・質問イントネーション",
                     subtitle: "「今日はいい天気ですね。お散歩に出かけませんか？」",
                     showG2pNote: true)

    // ================= SCENE 4 (24.75 - 29.80s): Outro with Twin Mascots =================
    let s4 = fadeWindow(t, start: 24.75, end: 29.80, fade: 0.38)
    if s4 > 0.004 {
        let u4 = easeOutCubic((t - 24.75) / 0.55)
        // Twin mascots: 2.0 KB (left) & mini 754 B (right, speaking & waving!)
        drawMascot(ctx, cx: Double(W)*0.5 - 105, cy: 318, scale: 1.12, t: t, voiceLevel: 0.0, alpha: s4 * 0.90)
        drawMascot(ctx, cx: Double(W)*0.5 + 95,  cy: 334, scale: 0.78, t: t, voiceLevel: rms, alpha: s4, waveArm: true, phaseOff: 1.0)
        drawText(ctx, "2.0 KB", x: Double(W)*0.5 - 105, y: 424, fontName: "HiraginoSans-W6", size: 22, color: colMuted, alpha: s4)
        drawText(ctx, "754 B",  x: Double(W)*0.5 + 95,  y: 424, fontName: "HiraginoSans-W7", size: 22, color: colMint, alpha: s4)

        drawText(ctx, "awa-tts", x: Double(W)*0.5, y: 530 + (1.0 - u4)*16,
                 fontName: "HiraginoSans-W7", size: 100, color: colWhite, alpha: s4)

        let pw = 960.0
        fillRoundedRect(ctx, x: Double(W)*0.5 - pw*0.5, y: 604, w: pw, h: 66, r: 33,
                        color: rgba(0.898, 0.765, 0.384, 0.16), alpha: s4)
        strokeRoundedRect(ctx, x: Double(W)*0.5 - pw*0.5, y: 604, w: pw, h: 66, r: 33,
                          color: rgba(0.898, 0.765, 0.384, 0.55), lineWidth: 2.0, alpha: s4)
        drawText(ctx, "sizumita.github.io/awa-tts  —  2 KB & 754 B をブラウザで聴き比べ",
                 x: Double(W)*0.5, y: 638, fontName: "HiraginoSans-W6", size: 27, color: colGoldHi, alpha: s4)

        drawText(ctx, "github.com/sizumita/awa-tts  ·  完全オフライン C++20 / WebAssembly  ·  Apache-2.0",
                 x: Double(W)*0.5, y: 738, fontName: "HiraginoSans-W3", size: 23, color: colMuted, alpha: s4 * 0.88)

        drawWaveformBars(ctx, cx: Double(W)*0.5, cy: 838, width: 420, maxHalfH: 34, bars: bars, active: true, alpha: s4 * 0.85)

        let sub6 = fadeWindow(t, start: 25.00, end: 29.55, fade: 0.22) * s4
        drawSubtitle(ctx, "「754 バイトの私も、ブラウザで試せます。」", alpha: sub6)
    }

    drawHUD(ctx, t: t, rms: rms)
    ctx.restoreGState()

    let frameData = Data(bytesNoCopy: rawBuf, count: bufSize, deallocator: .none)
    stdoutHandle.write(frameData)
}
