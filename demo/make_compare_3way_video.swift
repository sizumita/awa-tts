import Foundation
import CoreGraphics
import CoreText

let W = 1920
let H = 1080
let FPS = 60
let TOTAL_FRAMES = 2273 // 37.883 seconds
let N_BARS = 32

let envPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/cmp3/cmp3_env.bin"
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
let colPink     = rgba(0.957, 0.643, 0.722, 0.92)
let colCoral    = rgba(1.000, 0.650, 0.560, 1.0)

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
                      bars: [Float], active: Bool, activeColor: CGColor = colGold, alpha: Double) {
    if alpha <= 0.004 { return }
    let n = bars.count
    let gap = 5.5
    let bw = (width - gap * Double(n - 1)) / Double(n)
    let x0 = cx - width * 0.5
    for i in 0..<n {
        let v = active ? max(0.06, min(1.0, Double(bars[i]))) : 0.055
        let bh = v * maxHalfH * 2.0
        let x = x0 + Double(i) * (bw + gap)
        let y = cy - bh * 0.5
        let col = active ? activeColor : rgba(0.88, 0.92, 0.89, 0.32)
        fillRoundedRect(ctx, x: x, y: y, w: bw, h: bh, r: bw * 0.5, color: col, alpha: alpha)
    }
}

// Active speaker index: 0 = 2KB, 1 = 754B, 2 = 500B
func activeModelAt(_ t: Double) -> Int {
    if (t >= 12.137 && t < 16.388) || (t >= 25.108 && t < 28.899) { return 1 }
    if (t >= 16.388 && t < 21.084) || (t >= 28.899) { return 2 }
    return 0
}

func drawHUD(_ ctx: CGContext, t: Double, rms: Double) {
    let m = activeModelAt(t)
    let label: String
    let dotCol: CGColor
    let borderCol: CGColor
    let textCol: CGColor
    let pillW: Double
    if m == 2 {
        label = "話しているのは awa-voice-500b.a5hf (500 B)"
        dotCol = colCoral
        borderCol = rgba(1.0, 0.65, 0.56, 0.55)
        textCol = colCoral
        pillW = 505.0
    } else if m == 1 {
        label = "話しているのは awa-voice-754b.a5v2 (754 B)"
        dotCol = colMint
        borderCol = rgba(0.545, 0.902, 0.714, 0.48)
        textCol = colMint
        pillW = 505.0
    } else {
        label = "話しているのは awa-voice-2kb.k2fn (2,016 B)"
        dotCol = colGoldHi
        borderCol = rgba(0.898, 0.765, 0.384, 0.42)
        textCol = colGoldHi
        pillW = 510.0
    }
    let hudAlpha = easeOutCubic(t / 0.40)
    let dotGlow = 0.45 + 0.55 * clamp(rms * 1.5)
    let pillX = Double(W) - 56.0 - pillW
    let pillY = 38.0
    fillRoundedRect(ctx, x: pillX, y: pillY, w: pillW, h: 46, r: 23, color: rgba(0.09, 0.14, 0.10, 0.52), alpha: hudAlpha)
    strokeRoundedRect(ctx, x: pillX, y: pillY, w: pillW, h: 46, r: 23, color: borderCol, lineWidth: 1.6, alpha: hudAlpha)
    ctx.saveGState()
    ctx.setAlpha(CGFloat(hudAlpha * dotGlow))
    ctx.setFillColor(dotCol)
    ctx.fillEllipse(in: CGRect(x: pillX + 20, y: pillY + 17, width: 12, height: 12))
    ctx.restoreGState()
    drawText(ctx, label, x: pillX + 44, y: pillY + 24, fontName: "HiraginoSans-W3", size: 19,
             color: textCol, alpha: hudAlpha, align: .left)
}

func drawTopLeftBadge(_ ctx: CGContext, _ text: String, alpha: Double) {
    if alpha <= 0.004 { return }
    let w = 470.0
    fillRoundedRect(ctx, x: 56, y: 38, w: w, h: 46, r: 23, color: rgba(0.898, 0.765, 0.384, 0.16), alpha: alpha)
    strokeRoundedRect(ctx, x: 56, y: 38, w: w, h: 46, r: 23, color: rgba(0.898, 0.765, 0.384, 0.48), lineWidth: 1.5, alpha: alpha)
    drawText(ctx, text, x: 56 + w * 0.5, y: 62, fontName: "HiraginoSans-W6", size: 20, color: colGoldHi, alpha: alpha)
}

func drawSubtitle(_ ctx: CGContext, _ text: String, alpha: Double) {
    if alpha <= 0.004 { return }
    drawText(ctx, text, x: Double(W) * 0.5, y: Double(H) - 96.0, fontName: "HiraginoSans-W6", size: 35, color: colWhite, alpha: alpha)
}

func drawCompare3Way(_ ctx: CGContext, t: Double, rms: Double, bars: [Float],
                     sceneAlpha: Double, sw1: Double, sw2: Double,
                     badgeText: String, subtitle: String, showG2pNote: Bool) {
    if sceneAlpha <= 0.004 { return }
    let f01 = easeInOutCubic((t - (sw1 - 0.16)) / 0.32)
    let f12 = easeInOutCubic((t - (sw2 - 0.16)) / 0.32)
    let focus0 = 1.0 - f01
    let focus1 = f01 * (1.0 - f12)
    let focus2 = f12
    let focuses = [focus0, focus1, focus2]

    let xs = [340.0, 960.0, 1580.0]
    let scales = [0.88, 0.66, 0.50]
    let cys = [264.0, 274.0, 282.0]
    let titles = ["2.0 KB", "754 B", "500 B"]
    let subNames = [
        "awa-voice-2kb.k2fn (2,016 B)",
        "awa-voice-754b.a5v2 (0.74 KB)",
        "awa-voice-500b.a5hf (0.49 KB)"
    ]
    let accents = [colGoldHi, colMint, colCoral]
    let waveCols = [colGold, colMint, colCoral]
    let tags: [(String, CGColor)?] = [nil, ("-63%", colMint), ("-75%", colCoral)]

    drawTopLeftBadge(ctx, badgeText, alpha: sceneAlpha)

    // Subtle column dividers
    for divX in [650.0, 1270.0] {
        fillRoundedRect(ctx, x: divX - 1, y: 165, w: 2, h: 615, r: 1, color: rgba(1, 1, 1, 0.10), alpha: sceneAlpha)
    }

    for i in 0..<3 {
        let fc = focuses[i]
        let al = sceneAlpha * (0.28 + 0.72 * fc)
        let isAct = fc > 0.5
        let cx = xs[i]

        // Active card glow outline
        if fc > 0.02 {
            fillRoundedRect(ctx, x: cx - 280, y: 155, w: 560, h: 635, r: 24,
                            color: rgba(0.08, 0.13, 0.09, 0.34), alpha: sceneAlpha * fc)
            strokeRoundedRect(ctx, x: cx - 280, y: 155, w: 560, h: 635, r: 24,
                              color: accents[i], lineWidth: 2.0, alpha: sceneAlpha * fc * 0.55)
        }

        drawMascot(ctx, cx: cx, cy: cys[i], scale: scales[i], t: t,
                   voiceLevel: isAct ? rms : 0.0, alpha: al, phaseOff: Double(i) * 1.1)

        if let tag = tags[i] {
            let bx = cx + 44
            let by = 216.0
            fillRoundedRect(ctx, x: bx, y: by, w: 94, h: 34, r: 17, color: rgba(0.09, 0.14, 0.10, 0.65), alpha: al)
            strokeRoundedRect(ctx, x: bx, y: by, w: 94, h: 34, r: 17, color: tag.1, lineWidth: 1.8, alpha: al)
            drawText(ctx, tag.0, x: bx + 47, y: by + 18, fontName: "HiraginoSans-W7", size: 19, color: tag.1, alpha: al)
        }

        drawText(ctx, titles[i], x: cx, y: 398, fontName: "HiraginoSans-W7", size: 58,
                 color: isAct ? accents[i] : colMuted, alpha: al)
        drawText(ctx, subNames[i], x: cx, y: 458, fontName: "HiraginoSans-W3", size: 20,
                 color: isAct ? colWhite : colMuted, alpha: al)
        drawWaveformBars(ctx, cx: cx, cy: 625, width: 490, maxHalfH: 102, bars: bars,
                         active: isAct, activeColor: waveCols[i], alpha: al)
    }

    if showG2pNote {
        let pw = 820.0
        fillRoundedRect(ctx, x: Double(W)*0.5 - pw*0.5, y: 838, w: pw, h: 46, r: 23,
                        color: rgba(0.10, 0.16, 0.11, 0.58), alpha: sceneAlpha)
        strokeRoundedRect(ctx, x: Double(W)*0.5 - pw*0.5, y: 838, w: pw, h: 46, r: 23,
                          color: rgba(0.898, 0.765, 0.384, 0.38), lineWidth: 1.5, alpha: sceneAlpha)
        drawText(ctx, "3 モデルすべて 5.5 KB 漢字G2P 経由で漢字テキストからそのまま発話",
                 x: Double(W)*0.5, y: 862, fontName: "HiraginoSans-W3", size: 21, color: colGoldHi, alpha: sceneAlpha)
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

    // ================= SCENE 1 (0.00 - 7.572s): 2,016 B -> 754 B -> 500 B Hero & 5-Bar Chart =================
    let s1 = fadeWindow(t, start: 0.0, end: 7.572, fade: 0.35)
    if s1 > 0.004 {
        let uCount = easeOutCubic((t - 0.15) / 1.35)
        let curBytes = Int(round(2016.0 - (2016.0 - 500.0) * uCount))
        let heroStr = uCount > 0.96 ? "500 B" : "\(curBytes) B"

        drawText(ctx, heroStr, x: Double(W)*0.5, y: 218, fontName: "HiraginoSans-W7", size: 146, color: colCoral, alpha: s1)
        drawText(ctx, "0.49 KB  —  awa-tts 極限実験 500 B 日本語音声合成モデル (A5HF)",
                 x: Double(W)*0.5, y: 318, fontName: "HiraginoSans-W3", size: 28, color: colMuted, alpha: s1 * easeOutCubic((t - 0.25) / 0.45))

        let bAlpha = s1 * easeOutCubic((t - 0.55) / 0.45)
        fillRoundedRect(ctx, x: Double(W)*0.5 - 345, y: 360, w: 690, h: 46, r: 23,
                        color: rgba(1.0, 0.65, 0.56, 0.16), alpha: bAlpha)
        strokeRoundedRect(ctx, x: Double(W)*0.5 - 345, y: 360, w: 690, h: 46, r: 23,
                          color: rgba(1.0, 0.65, 0.56, 0.58), lineWidth: 1.8, alpha: bAlpha)
        drawText(ctx, "chibi-tts より 99.984% 削減 (約 1/6,200)  ·  2 KB 版から -75%",
                 x: Double(W)*0.5, y: 384, fontName: "HiraginoSans-W6", size: 21, color: colCoral, alpha: bAlpha)

        let barLeft = 450.0
        let barMaxW = 900.0
        let rows: [(String, String, Double, Int, Double)] = [
            ("chibi-tts",    "3.1 MB",  1.000, 0, 0.45),
            ("kome-min",     "15.8 KB", 0.105, 0, 0.70),
            ("awa-tts 2KB",  "2,016 B", 0.025, 1, 0.95),
            ("awa-tts 754B", "754 B",   0.013, 2, 1.20),
            ("awa-tts 500B", "500 B",   0.009, 3, 1.45),
        ]
        for (idx, row) in rows.enumerated() {
            let ry = 450.0 + Double(idx) * 76.0
            let ru = easeOutCubic((t - row.4) / 0.55)
            let ra = s1 * ru
            let isHi = row.3 >= 1
            let is754 = row.3 == 2
            let is500 = row.3 == 3
            let txtCol = is500 ? colCoral : (is754 ? colMint : (isHi ? colGoldHi : colMuted))
            let barCol = is500 ? colCoral : (is754 ? colMint : (isHi ? colGold : rgba(0.86, 0.90, 0.87, 0.40)))
            drawText(ctx, row.0, x: barLeft - 28, y: ry + 16,
                     fontName: isHi ? "HiraginoSans-W6" : "HiraginoSans-W3",
                     size: is500 ? 30 : (isHi ? 28 : 25),
                     color: txtCol, alpha: ra, align: .right)
            fillRoundedRect(ctx, x: barLeft, y: ry, w: barMaxW, h: 30, r: 15, color: rgba(1, 1, 1, 0.07), alpha: ra)
            let fw = max(10.0, barMaxW * row.2 * ru)
            fillRoundedRect(ctx, x: barLeft, y: ry, w: fw, h: 30, r: 15, color: barCol, alpha: ra)
            drawText(ctx, row.1, x: barLeft + barMaxW + 26, y: ry + 16,
                     fontName: isHi ? "HiraginoSans-W7" : "HiraginoSans-W3",
                     size: is500 ? 30 : (isHi ? 28 : 25),
                     color: txtCol, alpha: ra, align: .left)
            if is500 {
                drawMascot(ctx, cx: barLeft + fw + 28, cy: ry + 13, scale: 0.20, t: t, voiceLevel: rms, alpha: ra)
            }
        }

        let sub1 = fadeWindow(t, start: 0.35, end: 7.30, fade: 0.22) * s1
        drawSubtitle(ctx, "「2 KB、754 B に続いて、わずか 500 B の音声モデルを作りました。」", alpha: sub1)
    }

    // ================= SCENE 2 (7.572 - 21.084s): Comparison #1 (3-Way Greeting) =================
    let s2 = fadeWindow(t, start: 7.572, end: 21.084, fade: 0.32)
    drawCompare3Way(ctx, t: t, rms: rms, bars: bars, sceneAlpha: s2,
                    sw1: 12.137, sw2: 16.388,
                    badgeText: "聴き比べ ①  ·  3 モデル同一セリフ比較",
                    subtitle: "「はじめまして。私はとても小さな音声合成です。」",
                    showG2pNote: false)

    // ================= SCENE 3 (21.084 - 33.118s): Comparison #2 (3-Way Conversation + G2P) =================
    let s3 = fadeWindow(t, start: 21.084, end: 33.118, fade: 0.32)
    drawCompare3Way(ctx, t: t, rms: rms, bars: bars, sceneAlpha: s3,
                    sw1: 25.108, sw2: 28.899,
                    badgeText: "聴き比べ ②  ·  会話・質問イントネーション",
                    subtitle: "「今日はいい天気ですね。お散歩に出かけませんか？」",
                    showG2pNote: true)

    // ================= SCENE 4 (33.118 - 37.883s): Outro with Trio Mascots =================
    let s4 = fadeWindow(t, start: 33.118, end: 37.883, fade: 0.38)
    if s4 > 0.004 {
        let u4 = easeOutCubic((t - 33.118) / 0.55)
        // Trio mascots: 2.0 KB (left), 754 B (center), tiny waving 500 B (right!)
        drawMascot(ctx, cx: Double(W)*0.5 - 190, cy: 314, scale: 1.06, t: t, voiceLevel: 0.0, alpha: s4 * 0.88)
        drawMascot(ctx, cx: Double(W)*0.5 + 10,  cy: 330, scale: 0.78, t: t, voiceLevel: 0.0, alpha: s4 * 0.92, phaseOff: 0.9)
        drawMascot(ctx, cx: Double(W)*0.5 + 175, cy: 342, scale: 0.58, t: t, voiceLevel: rms, alpha: s4, waveArm: true, phaseOff: 1.8)
        drawText(ctx, "2.0 KB", x: Double(W)*0.5 - 190, y: 422, fontName: "HiraginoSans-W6", size: 22, color: colGoldHi, alpha: s4)
        drawText(ctx, "754 B",  x: Double(W)*0.5 + 10,  y: 422, fontName: "HiraginoSans-W6", size: 22, color: colMint, alpha: s4)
        drawText(ctx, "500 B",  x: Double(W)*0.5 + 175, y: 422, fontName: "HiraginoSans-W7", size: 22, color: colCoral, alpha: s4)

        drawText(ctx, "awa-tts", x: Double(W)*0.5, y: 528 + (1.0 - u4)*16,
                 fontName: "HiraginoSans-W7", size: 98, color: colWhite, alpha: s4)

        let pw = 1040.0
        fillRoundedRect(ctx, x: Double(W)*0.5 - pw*0.5, y: 602, w: pw, h: 66, r: 33,
                        color: rgba(0.898, 0.765, 0.384, 0.16), alpha: s4)
        strokeRoundedRect(ctx, x: Double(W)*0.5 - pw*0.5, y: 602, w: pw, h: 66, r: 33,
                          color: rgba(0.898, 0.765, 0.384, 0.55), lineWidth: 2.0, alpha: s4)
        drawText(ctx, "sizumita.github.io/awa-tts  —  2 KB / 754 B / 500 B をブラウザで聴き比べ",
                 x: Double(W)*0.5, y: 636, fontName: "HiraginoSans-W6", size: 26, color: colGoldHi, alpha: s4)

        drawText(ctx, "github.com/sizumita/awa-tts  ·  完全オフライン C++20 / WebAssembly  ·  Apache-2.0",
                 x: Double(W)*0.5, y: 736, fontName: "HiraginoSans-W3", size: 23, color: colMuted, alpha: s4 * 0.88)

        drawWaveformBars(ctx, cx: Double(W)*0.5, cy: 836, width: 420, maxHalfH: 34, bars: bars, active: true, activeColor: colCoral, alpha: s4 * 0.85)

        let sub6 = fadeWindow(t, start: 33.35, end: 37.55, fade: 0.22) * s4
        drawSubtitle(ctx, "「500 バイトの私も、ブラウザで試せます。」", alpha: sub6)
    }

    drawHUD(ctx, t: t, rms: rms)
    ctx.restoreGState()

    let frameData = Data(bytesNoCopy: rawBuf, count: bufSize, deallocator: .none)
    stdoutHandle.write(frameData)
}
