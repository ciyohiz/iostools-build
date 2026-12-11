import UIKit

/// 编辑画布与设备帧的几何。
/// 网页编辑空间是 552×768 竖屏，输出时顺时针转 90° 成 768×552，再按
/// packIdx 的“行自下而上、列右到左、字节内 MSB”契约打包。
enum MoInkFrameGeometry {
    static let editorWidth = 552
    static let editorHeight = 768
    static let deviceWidth = 768
    static let deviceHeight = 552
    static let payloadLength = (deviceWidth / 4) * deviceHeight  // 105,984
    static let frameLength = 16 + payloadLength                  // 106,000
}

enum MoInkQuantStyle: String, CaseIterable, Identifiable {
    case warm
    case gray
    case mono

    var id: String { rawValue }

    var title: String {
        switch self {
        case .warm: return "自然暖调"
        case .gray: return "纯灰度"
        case .mono: return "原色直出"
        }
    }
}

enum MoInkDither: String, CaseIterable, Identifiable {
    case fs
    case atkinson
    case bayer
    case none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fs: return "Floyd"
        case .atkinson: return "Atkinson"
        case .bayer: return "Bayer"
        case .none: return "不抖动"
        }
    }
}

enum MoInkFilter: String, CaseIterable, Identifiable {
    case none
    case warm
    case cool
    case vintage
    case vivid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "原图"
        case .warm: return "暖阳"
        case .cool: return "冷调"
        case .vintage: return "复古"
        case .vivid: return "鲜艳"
        }
    }
}

enum MoInkCrop: String, CaseIterable, Identifiable {
    case screen
    case square
    case portrait
    case landscape
    case story
    case free

    var id: String { rawValue }

    var title: String {
        switch self {
        case .screen: return "满屏 552×768"
        case .square: return "1:1 方形"
        case .portrait: return "3:4 竖幅"
        case .landscape: return "4:3 横幅"
        case .story: return "9:16 长竖"
        case .free: return "自由比例"
        }
    }

    /// 宽 / 高。.screen 与 .free 在 contentRect 里单独处理。
    var ratio: CGFloat? {
        switch self {
        case .screen: return nil
        case .square: return 1
        case .portrait: return 3.0 / 4.0
        case .landscape: return 4.0 / 3.0
        case .story: return 9.0 / 16.0
        case .free: return nil
        }
    }
}

struct MoInkEditState {
    var image: UIImage
    var rotationQuarterTurns: Int = 0
    var flipHorizontal: Bool = false
    var zoom: CGFloat = 1
    var offset: CGSize = .zero
    var fill: Bool = true
    var crop: MoInkCrop = .screen
    var cropRatio: Double = 0.75
    var style: MoInkQuantStyle = .warm
    var dither: MoInkDither = .fs
    var strength: Double = 0.85
    var brightness: Double = 0
    var contrast: Double = 0
    var saturation: Double = 0
    var filter: MoInkFilter = .none
}

struct MoInkEditResult {
    var preview: UIImage
    var frame: Data
    var indices: [UInt8]
}

enum MoInkImageTools {
    /// 把相册图片统一成正向、白底、最长边不超过 maxDimension。
    static func normalized(_ image: UIImage, maxDimension: CGFloat = 2400) -> UIImage {
        let sourceSize = image.size
        guard sourceSize.width > 0, sourceSize.height > 0 else { return image }

        let longSide = max(sourceSize.width, sourceSize.height)
        let ratio = longSide > maxDimension ? maxDimension / longSide : 1
        let target = CGSize(width: max(1, floor(sourceSize.width * ratio)),
                            height: max(1, floor(sourceSize.height * ratio)))

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        if #available(iOS 12.0, *) {
            format.preferredRange = .standard
        }
        return UIGraphicsImageRenderer(size: target, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    static func image(rgba: [UInt8], width: Int, height: Int) -> UIImage? {
        guard width > 0, height > 0, rgba.count >= width * height * 4 else { return nil }
        let data = Data(rgba)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let cg = CGImage(width: width,
                               height: height,
                               bitsPerComponent: 8,
                               bitsPerPixel: 32,
                               bytesPerRow: width * 4,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: bitmapInfo,
                               provider: provider,
                               decode: nil,
                               shouldInterpolate: true,
                               intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

enum MoInkImageEngine {
    private static let paletteScreen: [(UInt8, UInt8, UInt8)] = [
        (0, 0, 0),
        (255, 255, 255),
        (255, 230, 0),
        (230, 0, 0)
    ]

    // std 档：decode γ=1.75，黄/红目标为 (255,230,0)/(230,0,0)。
    // 这两个值由网页 quantize 的 STD_PAL 推出，见 page/src/11-algo.js。
    private static let std230: Double = 255.0 * pow(230.0 / 255.0, 1.75)
    private static let paletteStd: [(Double, Double, Double)] = [
        (0, 0, 0),
        (255, 255, 255),
        (255, std230, 0),
        (std230, 0, 0)
    ]

    private static let bayer8: [Int] = [
        0, 32, 8, 40, 2, 34, 10, 42, 48, 16, 56, 24, 50, 18, 58, 26,
        12, 44, 4, 36, 14, 46, 6, 38, 60, 28, 52, 20, 62, 30, 54, 22,
        3, 35, 11, 43, 1, 33, 9, 41, 51, 19, 59, 27, 49, 17, 57, 25,
        15, 47, 7, 39, 13, 45, 5, 37, 63, 31, 55, 23, 61, 29, 53, 21
    ]

    private static let fsKernel: [(Int, Int, Double)] = [
        (1, 0, 7.0 / 16.0), (-1, 1, 3.0 / 16.0),
        (0, 1, 5.0 / 16.0), (1, 1, 1.0 / 16.0)
    ]

    private static let atkinsonKernel: [(Int, Int, Double)] = [
        (1, 0, 1.0 / 8.0), (2, 0, 1.0 / 8.0),
        (-1, 1, 1.0 / 8.0), (0, 1, 1.0 / 8.0),
        (1, 1, 1.0 / 8.0), (0, 2, 1.0 / 8.0)
    ]

    /// 画布内的有效画面区域。设备输出始终是 552×768，这里只决定
    /// 照片在画布中占的矩形，矩形外留白。
    static func contentRect(crop: MoInkCrop,
                            freeRatio: Double,
                            canvasWidth: CGFloat,
                            canvasHeight: CGFloat) -> CGRect {
        guard canvasWidth > 0, canvasHeight > 0 else { return .zero }
        let ratio: CGFloat
        if crop == .screen {
            ratio = canvasWidth / canvasHeight
        } else if crop == .free {
            ratio = CGFloat(min(max(freeRatio, 0.5), 1.5))
        } else {
            ratio = crop.ratio ?? (canvasWidth / canvasHeight)
        }
        var rw = canvasWidth
        var rh = rw / max(ratio, 0.001)
        if rh > canvasHeight {
            rh = canvasHeight
            rw = rh * ratio
        }
        return CGRect(x: (canvasWidth - rw) / 2,
                      y: (canvasHeight - rh) / 2,
                      width: rw,
                      height: rh)
    }

    /// 只负责画编辑画布，返回 RGBA 与可直接显示的 UIImage。
    /// 顶层坐标使用 UIKit 的 y 向下；CoreGraphics 先翻转一次 CTM。
    static func renderCanvas(_ state: MoInkEditState) -> (rgba: [UInt8], image: UIImage)? {
        let w = MoInkFrameGeometry.editorWidth
        let h = MoInkFrameGeometry.editorHeight
        let bytesPerRow = w * 4
        let count = bytesPerRow * h
        let raw = UnsafeMutablePointer<UInt8>.allocate(capacity: count)
        raw.initialize(repeating: 255, count: count)
        defer { raw.deallocate() }

        guard let cgImage = state.image.cgImage else { return nil }
        let imageW = CGFloat(cgImage.width)
        let imageH = CGFloat(cgImage.height)
        guard imageW > 0, imageH > 0 else { return nil }

        guard let ctx = CGContext(data: UnsafeMutableRawPointer(raw),
                                  width: w,
                                  height: h,
                                  bitsPerComponent: 8,
                                  bytesPerRow: bytesPerRow,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }

        // 白底。先按 UIKit 坐标翻转，后面的 translate/rotate 才是“屏幕坐标”的方向。
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high

        let rect = contentRect(crop: state.crop,
                               freeRatio: state.cropRatio,
                               canvasWidth: CGFloat(w),
                               canvasHeight: CGFloat(h))
        guard rect.width > 0, rect.height > 0 else { return nil }

        let quarter = ((state.rotationQuarterTurns % 4) + 4) % 4
        let rotatedW = quarter % 2 == 0 ? imageW : imageH
        let rotatedH = quarter % 2 == 0 ? imageH : imageW
        let baseScale = state.fill
            ? max(rect.width / rotatedW, rect.height / rotatedH)
            : min(rect.width / rotatedW, rect.height / rotatedH)
        let scale = baseScale * max(1, state.zoom)
        let drawW = imageW * scale
        let drawH = imageH * scale

        var offX = state.fill ? state.offset.width : 0
        var offY = state.fill ? state.offset.height : 0
        if state.fill {
            let maxX = max(0, (rotatedW * scale - rect.width) / 2)
            let maxY = max(0, (rotatedH * scale - rect.height) / 2)
            offX = min(max(offX, -maxX), maxX)
            offY = min(max(offY, -maxY), maxY)
        } else {
            offX = 0
            offY = 0
        }

        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.translateBy(x: rect.midX + offX, y: rect.midY + offY)
        ctx.rotate(by: CGFloat(quarter) * .pi / 2)
        if state.flipHorizontal {
            ctx.scaleBy(x: -1, y: 1)
        }
        ctx.draw(cgImage, in: CGRect(x: -drawW / 2, y: -drawH / 2,
                                     width: drawW, height: drawH))
        ctx.restoreGState()

        let buffer = UnsafeBufferPointer(start: raw, count: count)
        var rgba = Array(buffer)
        // CGBitmapContext 的内存首行对应画布底部；直接包成 CGImage 会上下颠倒。
        // 预览和量化都用这份 RGBA，所以先统一翻成 top-down。
        flipRows(&rgba, width: w, height: h)
        guard let image = MoInkImageTools.image(rgba: rgba, width: w, height: h) else {
            return nil
        }
        return (rgba, image)
    }

    private static func flipRows(_ pixels: inout [UInt8], width: Int, height: Int) {
        let rowBytes = width * 4
        guard rowBytes > 0, height > 1 else { return }
        pixels.withUnsafeMutableBufferPointer { buf in
            for y in 0..<(height / 2) {
                let top = y * rowBytes
                let bottom = (height - 1 - y) * rowBytes
                for i in 0..<rowBytes {
                    buf.swapAt(top + i, bottom + i)
                }
            }
        }
    }

    static func process(_ state: MoInkEditState) -> MoInkEditResult? {
        guard let canvas = renderCanvas(state) else { return nil }
        let rect = contentRect(crop: state.crop,
                               freeRatio: state.cropRatio,
                               canvasWidth: CGFloat(MoInkFrameGeometry.editorWidth),
                               canvasHeight: CGFloat(MoInkFrameGeometry.editorHeight))
        let idx = quantize(canvas.rgba,
                           width: MoInkFrameGeometry.editorWidth,
                           height: MoInkFrameGeometry.editorHeight,
                           contentRect: rect,
                           style: state.style,
                           dither: state.dither,
                           strength: state.strength,
                           brightness: state.brightness,
                           contrast: state.contrast,
                           saturation: state.saturation,
                           filter: state.filter)
        guard idx.count == MoInkFrameGeometry.editorWidth * MoInkFrameGeometry.editorHeight else {
            return nil
        }
        var rgba = [UInt8](repeating: 255, count: idx.count * 4)
        for i in 0..<idx.count {
            let p = paletteScreen[Int(idx[i] & 3)]
            rgba[i * 4] = p.0
            rgba[i * 4 + 1] = p.1
            rgba[i * 4 + 2] = p.2
            rgba[i * 4 + 3] = 255
        }
        guard let preview = MoInkImageTools.image(rgba: rgba,
                                             width: MoInkFrameGeometry.editorWidth,
                                             height: MoInkFrameGeometry.editorHeight) else {
            return nil
        }
        let frame = packFrame(idx)
        return MoInkEditResult(preview: preview, frame: frame, indices: idx)
    }

    // MARK: - 量化

    private static func quantize(_ rgba: [UInt8],
                                 width: Int,
                                 height: Int,
                                 contentRect: CGRect,
                                 style: MoInkQuantStyle,
                                 dither: MoInkDither,
                                 strength: Double,
                                 brightness: Double,
                                 contrast: Double,
                                 saturation: Double,
                                 filter: MoInkFilter) -> [UInt8] {
        let fullW = width
        let fullH = height
        guard fullW > 0, fullH > 0, rgba.count >= fullW * fullH * 4 else { return [] }

        // 只量化画幅矩形内的像素；矩形外保持纯白（调色板 1），
        // 这样留白不会被自动色阶、滤镜或亮度/对比度染色。
        let x0 = min(max(0, Int(contentRect.minX.rounded(.down))), fullW - 1)
        let y0 = min(max(0, Int(contentRect.minY.rounded(.down))), fullH - 1)
        let x1 = min(fullW, max(x0 + 1, Int(contentRect.maxX.rounded(.up))))
        let y1 = min(fullH, max(y0 + 1, Int(contentRect.maxY.rounded(.up))))
        let cw = x1 - x0
        let ch = y1 - y0
        let n = cw * ch
        guard n > 0 else { return [] }

        var rr = [Double](repeating: 0, count: n)
        var gg = [Double](repeating: 0, count: n)
        var bb = [Double](repeating: 0, count: n)
        for y in 0..<ch {
            for x in 0..<cw {
                let src = ((y0 + y) * fullW + (x0 + x)) * 4
                let dst = y * cw + x
                rr[dst] = Double(rgba[src])
                gg[dst] = Double(rgba[src + 1])
                bb[dst] = Double(rgba[src + 2])
            }
        }

        // 与网页 warmMap 默认档一致：gamma=1、无亮度/对比度，autoLevels=1、sharpen=.30。
        autoLevels(&rr, &gg, &bb, width: cw, height: ch, clip: 0.005)
        sharpen(&rr, &gg, &bb, width: cw, height: ch, amount: 0.30)

        applyFilter(filter, &rr, &gg, &bb)
        applyTone(brightness: brightness,
                  contrast: contrast,
                  saturation: saturation,
                  &rr, &gg, &bb)

        switch style {
        case .gray:
            for i in 0..<n {
                let l = clamp(luma(rr[i], gg[i], bb[i]), 0, 255)
                rr[i] = l; gg[i] = l; bb[i] = l
            }
        case .mono:
            break
        case .warm:
            for i in 0..<n {
                let hsl = rgb2hsl(rr[i] / 255, gg[i] / 255, bb[i] / 255)
                let hd = hsl.0 * 360
                let s = hsl.1
                let l = hsl.2
                let wa = warmAffinity(hd)
                let warm = clamp(0.60 * wa, 0, 1)
                var s2 = pow(s, 1 - 0.75 * warm)
                s2 = s2 * (1 - clamp(0.25 * (1 - wa), 0, 1))
                s2 = clamp(s2, 0, 1)
                var drift = -0.25 * (1 - wa) * (hd - 60)
                drift = clamp(drift, -60, 0)
                let d2 = mod(30 - hd + 540, 360) - 180
                let pull = clamp(0.12 * d2, -18, 18)
                let h2 = mod(hd + drift + wa * pull, 360)
                let fin = hsl2rgb(h2 / 360, s2, l)
                rr[i] = clamp(fin.0 * 255, 0, 255)
                gg[i] = clamp(fin.1 * 255, 0, 255)
                bb[i] = clamp(fin.2 * 255, 0, 255)
            }
        }

        // std 档的分通道 decode γ=1.75 在量化前做。
        for i in 0..<n {
            rr[i] = decodeStd(rr[i])
            gg[i] = decodeStd(gg[i])
            bb[i] = decodeStd(bb[i])
        }

        var sub = [UInt8](repeating: 1, count: n)
        switch dither {
        case .none:
            for i in 0..<n {
                sub[i] = UInt8(nearest(rr[i], gg[i], bb[i]))
            }
        case .bayer:
            let amp = strength * 128
            for y in 0..<ch {
                for x in 0..<cw {
                    let i = y * cw + x
                    let off = (Double(bayer8[(y & 7) * 8 + (x & 7)]) / 64.0 - 0.5) * amp
                    sub[i] = UInt8(nearest(clamp(rr[i] + off, 0, 255),
                                           clamp(gg[i] + off, 0, 255),
                                           clamp(bb[i] + off, 0, 255)))
                }
            }
        case .fs, .atkinson:
            let kernel = dither == .fs ? fsKernel : atkinsonKernel
            for y in 0..<ch {
                let leftToRight = (y % 2 == 0)
                for ii in 0..<cw {
                    let x = leftToRight ? ii : (cw - 1 - ii)
                    let i = y * cw + x
                    let k = nearest(rr[i], gg[i], bb[i])
                    sub[i] = UInt8(k)
                    if strength <= 0 { continue }
                    let p = paletteStd[k]
                    let er = (rr[i] - p.0) * strength
                    let eg = (gg[i] - p.1) * strength
                    let eb = (bb[i] - p.2) * strength
                    for item in kernel {
                        let nx = x + (leftToRight ? item.0 : -item.0)
                        let ny = y + item.1
                        guard nx >= 0, nx < cw, ny >= 0, ny < ch else { continue }
                        let no = ny * cw + nx
                        rr[no] += er * item.2
                        gg[no] += eg * item.2
                        bb[no] += eb * item.2
                    }
                }
            }
        }

        var out = [UInt8](repeating: 1, count: fullW * fullH)
        for y in 0..<ch {
            let dst = (y0 + y) * fullW + x0
            let src = y * cw
            for x in 0..<cw {
                out[dst + x] = sub[src + x]
            }
        }
        return out
    }

    private static func applyFilter(_ filter: MoInkFilter,
                                    _ rr: inout [Double],
                                    _ gg: inout [Double],
                                    _ bb: inout [Double]) {
        guard filter != .none else { return }
        let n = rr.count
        for i in 0..<n {
            let r = rr[i], g = gg[i], b = bb[i]
            switch filter {
            case .none:
                break
            case .warm:
                rr[i] = clamp(r * 1.05 + 8, 0, 255)
                gg[i] = clamp(g * 1.01 + 2, 0, 255)
                bb[i] = clamp(b * 0.92 - 4, 0, 255)
            case .cool:
                rr[i] = clamp(r * 0.93 - 2, 0, 255)
                gg[i] = clamp(g * 1.00 + 1, 0, 255)
                bb[i] = clamp(b * 1.08 + 8, 0, 255)
            case .vintage:
                let nr = 0.393 * r + 0.769 * g + 0.189 * b
                let ng = 0.349 * r + 0.686 * g + 0.168 * b
                let nb = 0.272 * r + 0.534 * g + 0.131 * b
                rr[i] = clamp(r * 0.35 + nr * 0.65 + 6, 0, 255)
                gg[i] = clamp(g * 0.35 + ng * 0.65 + 4, 0, 255)
                bb[i] = clamp(b * 0.35 + nb * 0.65 + 2, 0, 255)
            case .vivid:
                let l = luma(r, g, b)
                rr[i] = clamp(l + (r - l) * 1.18 + 2, 0, 255)
                gg[i] = clamp(l + (g - l) * 1.18 + 2, 0, 255)
                bb[i] = clamp(l + (b - l) * 1.18 + 2, 0, 255)
            }
        }
    }

    /// 亮度/对比度/饱和度在自动色阶之后做，避免被 autoLevels 抵消。
    private static func applyTone(brightness: Double,
                                  contrast: Double,
                                  saturation: Double,
                                  _ rr: inout [Double],
                                  _ gg: inout [Double],
                                  _ bb: inout [Double]) {
        let b = clamp(brightness, -1, 1) * 70.0
        let c = clamp(1.0 + clamp(contrast, -1, 1) * 0.8, 0.2, 1.8)
        let s = clamp(1.0 + clamp(saturation, -1, 1), 0, 2)
        guard abs(b) > 0.01 || abs(c - 1) > 0.01 || abs(s - 1) > 0.01 else { return }
        for i in 0..<rr.count {
            var r = (rr[i] + b - 128) * c + 128
            var g = (gg[i] + b - 128) * c + 128
            var bl = (bb[i] + b - 128) * c + 128
            let l = luma(r, g, bl)
            r = l + (r - l) * s
            g = l + (g - l) * s
            bl = l + (bl - l) * s
            rr[i] = clamp(r, 0, 255)
            gg[i] = clamp(g, 0, 255)
            bb[i] = clamp(bl, 0, 255)
        }
    }

    private static func decodeStd(_ v: Double) -> Double {
        let x = clamp(v, 0, 255) / 255.0
        return 255.0 * pow(x, 1.75)
    }

    private static func nearest(_ r: Double, _ g: Double, _ b: Double) -> Int {
        var best = 0
        var bestDistance = Double.infinity
        for i in 0..<4 {
            let p = paletteStd[i]
            let dr = r - p.0
            let dg = g - p.1
            let db = b - p.2
            let d = dr * dr + dg * dg + db * db
            if d < bestDistance {
                bestDistance = d
                best = i
            }
        }
        return best
    }

    // MARK: - 预处理

    private static func autoLevels(_ rr: inout [Double], _ gg: inout [Double], _ bb: inout [Double],
                                   width: Int, height: Int, clip: Double) {
        let n = width * height
        guard n > 0 else { return }
        var hist = [Double](repeating: 0, count: 256)
        for i in 0..<n {
            let v = Int(floor(clamp(luma(rr[i], gg[i], bb[i]), 0, 255) + 0.5))
            hist[min(255, max(0, v))] += 1
        }
        let target = clip * Double(n)
        var c = 0.0
        var lo = 0
        for i in 0..<256 {
            c += hist[i]
            if c >= target { lo = i; break }
        }
        c = 0
        var hi = 255
        for i in 0..<256 {
            c += hist[i]
            if c >= (1 - clip) * Double(n) { hi = i; break }
        }
        guard hi - lo >= 8 else { return }
        let scale = Double(246 - 18) / Double(hi - lo)
        for i in 0..<n {
            rr[i] = (rr[i] - Double(lo)) * scale + 18
            gg[i] = (gg[i] - Double(lo)) * scale + 18
            bb[i] = (bb[i] - Double(lo)) * scale + 18
        }
    }

    private static func sharpen(_ rr: inout [Double], _ gg: inout [Double], _ bb: inout [Double],
                                width: Int, height: Int, amount: Double) {
        guard amount > 0 else { return }
        let n = width * height
        var tr = [Double](repeating: 0, count: n)
        var tg = [Double](repeating: 0, count: n)
        var tb = [Double](repeating: 0, count: n)
        var br = [Double](repeating: 0, count: n)
        var bg = [Double](repeating: 0, count: n)
        var bb2 = [Double](repeating: 0, count: n)

        for y in 0..<height {
            for x in 0..<width {
                let i = y * width + x
                let xm = x > 0 ? x - 1 : 0
                let xp = x + 1 < width ? x + 1 : width - 1
                let o = y * width + xm
                let p = y * width + xp
                tr[i] = rr[o] + 2 * rr[i] + rr[p]
                tg[i] = gg[o] + 2 * gg[i] + gg[p]
                tb[i] = bb[o] + 2 * bb[i] + bb[p]
            }
        }
        for y in 0..<height {
            let ym = y > 0 ? y - 1 : 0
            let yp = y + 1 < height ? y + 1 : height - 1
            for x in 0..<width {
                let i = y * width + x
                let a = ym * width + x
                let b = yp * width + x
                br[i] = (tr[a] + 2 * tr[i] + tr[b]) * 0.0625
                bg[i] = (tg[a] + 2 * tg[i] + tg[b]) * 0.0625
                bb2[i] = (tb[a] + 2 * tb[i] + tb[b]) * 0.0625
            }
        }
        for i in 0..<n {
            rr[i] = clamp(rr[i] + amount * (rr[i] - br[i]), 0, 255)
            gg[i] = clamp(gg[i] + amount * (gg[i] - bg[i]), 0, 255)
            bb[i] = clamp(bb[i] + amount * (bb[i] - bb2[i]), 0, 255)
        }
    }

    // MARK: - HSL（与网页 11-algo.js 同式）

    private static func luma(_ r: Double, _ g: Double, _ b: Double) -> Double {
        r * 0.2126 + g * 0.7152 + b * 0.0722
    }

    private static func rgb2hsl(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let mx = max(r, max(g, b))
        let mn = min(r, min(g, b))
        let l = (mx + mn) * 0.5
        let d = mx - mn
        var s = 0.0
        var h = 0.0
        let den = l > 0.5 ? (2 - mx - mn) : (mx + mn)
        if d > 1e-12 {
            s = d / max(den, 1e-12)
            let rc = (mx - r) / d
            let gc = (mx - g) / d
            let bc = (mx - b) / d
            var hh = 0.0
            if mx == r { hh = bc - gc }
            else if mx == g { hh = 2 + rc - bc }
            else { hh = 4 + gc - rc }
            h = mod(hh / 6, 1)
        }
        return (h, clamp(s, 0, 1), l)
    }

    private static func hue2rgb(_ p: Double, _ q: Double, _ t: Double) -> Double {
        var tt = mod(t, 1)
        if tt < 1.0 / 6.0 { return p + (q - p) * 6 * tt }
        if tt < 0.5 { return q }
        if tt < 2.0 / 3.0 { tt = 2.0 / 3.0 - tt; return p + (q - p) * 6 * tt }
        return p
    }

    private static func hsl2rgb(_ h: Double, _ s: Double, _ l: Double) -> (Double, Double, Double) {
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        return (hue2rgb(p, q, h + 1.0 / 3.0),
                hue2rgb(p, q, h),
                hue2rgb(p, q, h - 1.0 / 3.0))
    }

    private static func warmAffinity(_ hd: Double) -> Double {
        let tHi = clamp((hd - 300) / 50, 0, 1)
        let tLo = clamp((hd - 60) / 50, 0, 1)
        if hd > 300 {
            return tHi * tHi * (3 - 2 * tHi)
        }
        if hd < 110 {
            return 1 - tLo * tLo * (3 - 2 * tLo)
        }
        return 0
    }

    private static func mod(_ a: Double, _ n: Double) -> Double {
        let r = a.truncatingRemainder(dividingBy: n)
        return r < 0 ? r + n : r
    }

    private static func clamp(_ v: Double, _ a: Double, _ b: Double) -> Double {
        min(max(v, a), b)
    }

    // MARK: - 帧打包

    static func packFrame(_ idx: [UInt8]) -> Data {
        let ew = MoInkFrameGeometry.editorWidth
        let eh = MoInkFrameGeometry.editorHeight
        let w = MoInkFrameGeometry.deviceWidth
        let h = MoInkFrameGeometry.deviceHeight
        guard idx.count == ew * eh else { return Data() }

        // 网页 rotateCW：编辑空间 552×768 → 设备空间 768×552。
        var rotated = [UInt8](repeating: 0, count: w * h)
        for y in 0..<eh {
            for x in 0..<ew {
                rotated[x * w + (w - 1 - y)] = idx[y * ew + x]
            }
        }

        // 网页 packIdx：行自下而上、列右到左、字节内 MSB 优先。
        let rowBytes = w / 4
        var payload = [UInt8](repeating: 0, count: rowBytes * h)
        for r in 0..<h {
            let sourceRow = h - 1 - r
            let sourceOffset = sourceRow * w
            let destOffset = r * rowBytes
            for xb in 0..<rowBytes {
                let xa = w - 4 - (xb * 4)
                payload[destOffset + xb] = UInt8(
                    (Int(rotated[sourceOffset + xa + 3]) << 6) |
                    (Int(rotated[sourceOffset + xa + 2]) << 4) |
                    (Int(rotated[sourceOffset + xa + 1]) << 2) |
                    Int(rotated[sourceOffset + xa])
                )
            }
        }

        var crc: UInt16 = 0xFFFF
        for b in payload {
            crc ^= UInt16(b) << 8
            for _ in 0..<8 {
                if (crc & 0x8000) != 0 {
                    crc = (crc << 1) ^ 0x1021
                } else {
                    crc = crc << 1
                }
            }
        }

        var frame = Data(capacity: 16 + payload.count)
        frame.append(0xA5)
        frame.append(0x5A)
        frame.append(0x01)          // frame fmt v1：768×552
        frame.append(0x01)          // A1 面板（信息性）
        frame.append(UInt8((w >> 8) & 0xFF))
        frame.append(UInt8(w & 0xFF))
        frame.append(UInt8((h >> 8) & 0xFF))
        frame.append(UInt8(h & 0xFF))
        let len = UInt32(payload.count)
        frame.append(UInt8((len >> 24) & 0xFF))
        frame.append(UInt8((len >> 16) & 0xFF))
        frame.append(UInt8((len >> 8) & 0xFF))
        frame.append(UInt8(len & 0xFF))
        frame.append(UInt8((crc >> 8) & 0xFF))
        frame.append(UInt8(crc & 0xFF))
        frame.append(0x00)
        frame.append(0x00)
        frame.append(contentsOf: payload)
        return frame
    }
}

