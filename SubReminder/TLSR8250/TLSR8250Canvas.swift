import UIKit
import CoreText
import CoreImage
import Vision

enum TLTextAlign {
    case left, center, right
}

extension UIColor {
    static let tlRed = UIColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0)
}

/// 122×250 / 250×122 三色墨水屏逻辑画布（白 / 黑 / 红），坐标系与 Canvas 2D 一致（左上角原点，y 向下）。
/// 字体使用系统宋体（常规，非粗体）并关闭抗锯齿，输出 1-bit 级锐利文字；量化与抖动算法与 webapp lib/canvas.ts 完全一致。
final class TLSCanvas {

    let width: Int
    let height: Int

    private let buffer: UnsafeMutablePointer<UInt8>
    private let ctx: CGContext
    private var fontCache: [CGFloat: UIFont] = [:]

    static let crispSizes: [CGFloat] = [72, 60, 48, 36, 24, 20, 12, 10]
    private static let palette: [(Float, Float, Float)] = [(255, 255, 255), (0, 0, 0), (220, 38, 38)]

    // 绘图状态（对应 CanvasRenderingContext2D 的属性）
    var font: CGFloat = 12
    var fillColor: UIColor = .black
    var strokeColor: UIColor = .black
    var textAlign: TLTextAlign = .left
    var lineWidth: CGFloat = 1

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        let count = width * height * 4
        buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: count)
        buffer.initialize(repeating: 255, count: count)
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        if let context = CGContext(data: buffer, width: width, height: height, bitsPerComponent: 8,
                                   bytesPerRow: width * 4, space: space, bitmapInfo: info) {
            ctx = context
        } else {
            // 理论上不会失败；失败时退回到 1x1 上下文，避免崩溃
            let fallbackSpace = CGColorSpaceCreateDeviceRGB()
            ctx = CGContext(data: buffer, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: fallbackSpace, bitmapInfo: info)!
        }
        // 转换为左上角原点、y 向下的坐标系
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setShouldAntialias(false)
        ctx.setShouldSmoothFonts(false)
        ctx.setAllowsFontSmoothing(false)
        ctx.setShouldSubpixelPositionFonts(false)
        ctx.setShouldSubpixelQuantizeFonts(false)
        ctx.setShouldSubpixelPositionFonts(false)
        ctx.interpolationQuality = .high

        fillColor = .white
        fillRect(0, 0, CGFloat(width), CGFloat(height))
        fillColor = .black
    }

    deinit {
        buffer.deallocate()
    }

    // MARK: - 字体

    func pixel(_ size: CGFloat) -> CGFloat {
        let s = size.rounded()
        var best: CGFloat = TLSCanvas.crispSizes[0]
        var bestDiff = CGFloat.greatestFiniteMagnitude
        for cand in TLSCanvas.crispSizes {
            let d = abs(cand - s)
            if d < bestDiff {
                bestDiff = d
                best = cand
            }
        }
        return best
    }

    private func uiFont(_ size: CGFloat) -> UIFont {
        if let f = fontCache[size] { return f }
        let f = UIFont(name: "STSongti-SC-Regular", size: size)
            ?? UIFont(name: "Songti SC", size: size)
            ?? UIFont.systemFont(ofSize: size, weight: .regular)
        fontCache[size] = f
        return f
    }

    // MARK: - 基本图元

    func fillRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        guard w > 0, h > 0 else { return }
        ctx.setFillColor(fillColor.cgColor)
        ctx.fill(CGRect(x: x, y: y, width: w, height: h))
    }

    func strokeRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        ctx.setStrokeColor(strokeColor.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.stroke(CGRect(x: x, y: y, width: w, height: h))
    }

    func fillText(_ text: String, _ x: CGFloat, _ y: CGFloat) {
        guard !text.isEmpty else { return }
        let f = uiFont(font)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): f,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): fillColor.cgColor
        ]
        let attr = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attr)
        let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        var dx = x
        switch textAlign {
        case .left: break
        case .center: dx = x - w / 2
        case .right: dx = x - w
        }
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: dx, y: y)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    func measureText(_ text: String) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): uiFont(font)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    // MARK: - 文本布局（移植自 canvas.ts）

    @discardableResult
    func fitFontSize(_ text: String, _ maxW: CGFloat, _ startSize: CGFloat, _ minSize: CGFloat = 10) -> CGFloat {
        let candidates = TLSCanvas.crispSizes.filter { $0 <= startSize && $0 >= minSize }
        let ladder: [CGFloat] = candidates.isEmpty ? [minSize <= 10 ? 10 : 12] : candidates
        var chosen = ladder[ladder.count - 1]
        for s in ladder {
            font = s
            if measureText(text) <= maxW {
                chosen = s
                break
            }
        }
        font = chosen
        return chosen
    }

    @discardableResult
    func drawWrappedText(_ text: String, _ x: CGFloat, _ y: CGFloat, _ maxW: CGFloat,
                         _ lineH: CGFloat, _ maxLines: Int, _ align: TLTextAlign = .center) -> Int {
        textAlign = align
        let rawText = text
        if !rawText.contains("\n") && maxLines >= 2 && measureText(rawText) > maxW {
            let separators = CharacterSet(charactersIn: "·/")
            let parts = rawText.components(separatedBy: separators)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if parts.count >= 2 && parts.count <= maxLines && parts.allSatisfy({ measureText($0) <= maxW }) {
                let rx = x.rounded()
                for (idx, l) in parts.enumerated() {
                    fillText(l, rx, (y + CGFloat(idx) * lineH).rounded())
                }
                return parts.count
            }
        }
        var line = ""
        var lines: [String] = []
        for ch in rawText {
            if ch == "\n" {
                lines.append(line)
                line = ""
                continue
            }
            let test = line + String(ch)
            if measureText(test) > maxW && !line.isEmpty {
                lines.append(line)
                line = String(ch)
            } else {
                line = test
            }
        }
        if !line.isEmpty { lines.append(line) }
        lines = Array(lines.prefix(maxLines))
        let rx = x.rounded()
        for (idx, l) in lines.enumerated() {
            fillText(l, rx, (y + CGFloat(idx) * lineH).rounded())
        }
        return lines.count
    }

    @discardableResult
    func drawVerticalText(_ text: String, _ startRightX: CGFloat, _ startY: CGFloat,
                          _ colStep: CGFloat, _ charStep: CGFloat, _ maxRows: Int, _ maxCols: Int) -> Int {
        let rawCols = text.components(separatedBy: "\n")
        var cols: [[Character]] = []
        for rc in rawCols {
            let chars = Array(rc.trimmingCharacters(in: .whitespacesAndNewlines))
            if chars.isEmpty { continue }
            var i = 0
            while i < chars.count {
                let end = min(i + maxRows, chars.count)
                cols.append(Array(chars[i..<end]))
                i += maxRows
            }
        }
        let used = Array(cols.prefix(maxCols))
        textAlign = .center
        for (cIdx, chars) in used.enumerated() {
            let xx = (startRightX - CGFloat(cIdx) * colStep).rounded()
            for (rIdx, ch) in chars.enumerated() {
                fillText(String(ch), xx, (startY + CGFloat(rIdx) * charStep).rounded())
            }
        }
        return used.count
    }

    // MARK: - 图像

    /// 在 y 向下的画布中正向绘制 CGImage 的指定源区域到目标矩形
    func draw(_ cg: CGImage, from source: CGRect, to rect: CGRect) {
        let bounds = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
        let clipped = source.intersection(bounds)
        guard clipped.width >= 1, clipped.height >= 1, rect.width > 0, rect.height > 0 else { return }
        guard let cropped = cg.cropping(to: clipped) else { return }
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    /// 按 webapp 照片模板的参数调整亮度与对比度（直接改像素缓冲）
    func adjustBrightnessContrast(bright: Int, contrast: Int) {
        let factor = Float(259 * (contrast + 255)) / Float(255 * (259 - contrast))
        let b = Float(bright)
        let n = width * height
        for i in 0..<n {
            let p = i * 4
            for k in 0..<3 {
                let v = Float(buffer[p + k])
                let out = factor * (v - 128) + 128 + b
                buffer[p + k] = UInt8(max(0, min(255, out)))
            }
        }
    }

    // MARK: - 量化 / 抖动 / 反色

    private static func nearestColor(_ r: Float, _ g: Float, _ b: Float, _ redSens: Float, _ textMode: Bool) -> Int {
        let rr = min(255, r * redSens)
        let dW = (255 - r) * (255 - r) + (255 - g) * (255 - g) + (255 - b) * (255 - b)
        let dB = r * r + g * g + b * b
        let dR = (255 - rr) * (255 - rr) + g * g + b * b
        if textMode {
            if rr - g > 30 && rr - b > 30 && (g < 195 || b < 195) && dR < dB { return 2 }
            if dR < dW && dR < dB && rr > g + 35 && rr > b + 35 { return 2 }
            let luma = 0.299 * r + 0.587 * g + 0.114 * b
            return luma < 155 ? 1 : 0
        }
        if dR < dW && dR < dB && rr > g + 35 && rr > b + 35 { return 2 }
        return dB < dW ? 1 : 0
    }

    func finalize(invert: Bool = false, dither: Bool = false, redSens: CGFloat = 1.0) {
        let w = width
        let h = height
        var buf = [Float](repeating: 0, count: w * h * 3)
        for i in 0..<(w * h) {
            buf[i * 3] = Float(buffer[i * 4])
            buf[i * 3 + 1] = Float(buffer[i * 4 + 1])
            buf[i * 3 + 2] = Float(buffer[i * 4 + 2])
        }
        let rs = Float(redSens)
        let textMode = !dither
        for y in 0..<h {
            for x in 0..<w {
                let idx = (y * w + x) * 3
                let r = max(0, min(255, buf[idx]))
                let g = max(0, min(255, buf[idx + 1]))
                let b = max(0, min(255, buf[idx + 2]))
                let ci = TLSCanvas.nearestColor(r, g, b, rs, textMode)
                let p = TLSCanvas.palette[ci]
                let pi = (y * w + x) * 4
                buffer[pi] = UInt8(p.0)
                buffer[pi + 1] = UInt8(p.1)
                buffer[pi + 2] = UInt8(p.2)
                buffer[pi + 3] = 255
                if dither {
                    let er = r - p.0
                    let eg = g - p.1
                    let eb = b - p.2
                    spread(&buf, x + 1, y, w, h, er, eg, eb, 0.4375)
                    spread(&buf, x - 1, y + 1, w, h, er, eg, eb, 0.1875)
                    spread(&buf, x, y + 1, w, h, er, eg, eb, 0.3125)
                    spread(&buf, x + 1, y + 1, w, h, er, eg, eb, 0.0625)
                }
            }
        }
        if invert { invertBlackWhite() }
    }

    private func spread(_ buf: inout [Float], _ nx: Int, _ ny: Int, _ w: Int, _ h: Int,
                        _ er: Float, _ eg: Float, _ eb: Float, _ f: Float) {
        if nx < 0 || nx >= w || ny < 0 || ny >= h { return }
        let ni = (ny * w + nx) * 3
        buf[ni] += er * f
        buf[ni + 1] += eg * f
        buf[ni + 2] += eb * f
    }

    private func invertBlackWhite() {
        let n = width * height
        for i in 0..<n {
            let p = i * 4
            let r = buffer[p], g = buffer[p + 1], b = buffer[p + 2]
            let isBlack = r < 128 && g < 128 && b < 128
            let isWhite = r > 180 && g > 180 && b > 180
            if isBlack {
                buffer[p] = 255; buffer[p + 1] = 255; buffer[p + 2] = 255
            } else if isWhite {
                buffer[p] = 0; buffer[p + 1] = 0; buffer[p + 2] = 0
            }
        }
    }

    // MARK: - 输出

    func makeImage() -> UIImage? {
        guard let cg = ctx.makeImage() else { return nil }
        return UIImage(cgImage: cg, scale: 1, orientation: .up)
    }

    /// 生成硬件位平面：黑白平面 4000B + 红平面 4000B（128×250，每行 16B，MSB 在左），与 webapp buildHardwareBitplanesHex 一致
    func hardwarePayload(portrait: Bool, flip180: Bool) -> Data {
        let lw = width
        let lh = height
        var hwBlack = [Bool](repeating: false, count: 128 * 250)
        var hwRed = [Bool](repeating: false, count: 128 * 250)
        for ly in 0..<lh {
            for lx in 0..<lw {
                let idx = (ly * lw + lx) * 4
                let r = buffer[idx], g = buffer[idx + 1], b = buffer[idx + 2]
                let isBlack = r < 128 && g < 128 && b < 128
                let isRed = !isBlack && r > 128 && g < 128 && b < 128
                var hx: Int
                var hy: Int
                if portrait {
                    if flip180 { hx = 121 - lx; hy = 249 - ly } else { hx = lx; hy = ly }
                } else {
                    if flip180 { hx = 121 - ly; hy = lx } else { hx = ly; hy = 249 - lx }
                }
                if hx >= 0 && hx < 128 && hy >= 0 && hy < 250 {
                    hwBlack[hy * 128 + hx] = isBlack
                    hwRed[hy * 128 + hx] = isRed
                }
            }
        }
        var bw: [UInt8] = []
        var red: [UInt8] = []
        bw.reserveCapacity(4000)
        red.reserveCapacity(4000)
        for y in 0..<250 {
            var curBW: UInt8 = 0
            var curRed: UInt8 = 0
            for x in 0..<128 {
                let bit = UInt8(7 - (x % 8))
                let p = y * 128 + x
                let isBlack = hwBlack[p]
                let isRed = hwRed[p]
                if !isBlack && !isRed {
                    curBW |= (1 << bit)
                } else if isRed {
                    curBW |= (1 << bit)
                    curRed |= (1 << bit)
                }
                // 每 8 个像素输出 1 字节（128 列 → 每行 16 字节，每平面共 4000 字节）
                if x % 8 == 7 {
                    bw.append(~curBW)
                    red.append(curRed)
                    curBW = 0
                    curRed = 0
                }
            }
        }
        var out = Data(capacity: 8000)
        out.append(contentsOf: bw)
        out.append(contentsOf: red)
        return out
    }

    // MARK: - 涂鸦

    func drawStrokes(_ strokes: [TLSStroke], W: CGFloat, H: CGFloat) {
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for st in strokes {
            guard !st.points.isEmpty else { continue }
            let color = TLSCanvas.color(hex: st.color)
            ctx.setStrokeColor(color.cgColor)
            ctx.setFillColor(color.cgColor)
            let lw = CGFloat(st.size > 0 ? st.size : 3)
            ctx.setLineWidth(lw)
            if st.points.count == 1 {
                let p = st.points[0]
                let r = lw / 2
                ctx.fillEllipse(in: CGRect(x: p.x * W - r, y: p.y * H - r, width: lw, height: lw))
            } else {
                ctx.beginPath()
                ctx.move(to: CGPoint(x: st.points[0].x * W, y: st.points[0].y * H))
                for p in st.points.dropFirst() {
                    ctx.addLine(to: CGPoint(x: p.x * W, y: p.y * H))
                }
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    func drawDashedRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, dash: [CGFloat] = [4, 4]) {
        ctx.saveGState()
        ctx.setStrokeColor(strokeColor.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineDash(phase: 0, lengths: dash)
        ctx.stroke(CGRect(x: x, y: y, width: w, height: h))
        ctx.restoreGState()
    }

    static func color(hex: String) -> UIColor {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        if s == "FF0000" || s == "RED" { return .tlRed }
        if s == "FFFFFF" || s == "WHITE" { return .white }
        if s.count == 6, let v = UInt32(s, radix: 16) {
            return UIColor(red: CGFloat((v >> 16) & 0xff) / 255.0,
                           green: CGFloat((v >> 8) & 0xff) / 255.0,
                           blue: CGFloat(v & 0xff) / 255.0, alpha: 1)
        }
        return .black
    }

    // MARK: - 二维码（CoreImage 生成，输出逐模块位图）

    @discardableResult
    func drawQR(_ text: String, _ cx: CGFloat, _ cy: CGFloat, _ maxSize: CGFloat, _ quiet: Int = 1) -> CGFloat {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if content.isEmpty { return 0 }
        guard let modules = TLSCanvas.qrModules(content) else { return 0 }
        let count = modules.count
        let total = count + quiet * 2
        let cell = (maxSize / CGFloat(total)).rounded(.down)
        if cell < 1 { return 0 }
        let drawSize = CGFloat(total) * cell
        let ox = (cx - drawSize / 2).rounded()
        let oy = (cy - drawSize / 2).rounded()
        let savedFill = fillColor
        fillColor = .white
        fillRect(ox, oy, drawSize, drawSize)
        fillColor = .black
        for r in 0..<count {
            for c in 0..<count where modules[r][c] {
                fillRect(ox + CGFloat(c + quiet) * cell, oy + CGFloat(r + quiet) * cell, cell, cell)
            }
        }
        fillColor = savedFill
        return drawSize
    }

    private static func finderAt(_ m: [[Bool]], _ r0: Int, _ c0: Int) -> Bool {
        let n = m.count
        guard r0 >= 0, c0 >= 0, r0 + 7 <= n, c0 + 7 <= n else { return false }
        let pat = [0b1111111, 0b1000001, 0b1011101, 0b1011101, 0b1011101, 0b1000001, 0b1111111]
        for r in 0..<7 {
            for c in 0..<7 {
                let want = ((pat[r] >> (6 - c)) & 1) == 1
                if m[r0 + r][c0 + c] != want { return false }
            }
        }
        return true
    }

    private static func validQR(_ m: [[Bool]]) -> Bool {
        let n = m.count
        return finderAt(m, 0, 0) && finderAt(m, 0, n - 7) && finderAt(m, n - 7, 0)
    }

    static func qrModules(_ content: String) -> [[Bool]]? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(content.utf8), forKey: "inputMessage")
        filter.setValue("L", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let extent = output.extent
        let ew = Int(extent.width.rounded())
        let eh = Int(extent.height.rounded())
        guard ew > 0, eh > 0, ew == eh else { return nil }
        var buf = [UInt8](repeating: 0, count: ew * eh * 4)
        let ci = CIContext(options: nil)
        buf.withUnsafeMutableBytes { ptr in
            if let base = ptr.baseAddress {
                ci.render(output, toBitmap: base, rowBytes: ew * 4,
                          bounds: CGRect(x: 0, y: 0, width: ew, height: eh),
                          format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            }
        }
        var mat = [[Bool]](repeating: [Bool](repeating: false, count: ew), count: eh)
        for y in 0..<eh {
            for x in 0..<ew {
                mat[y][x] = buf[(y * ew + x) * 4] < 128
            }
        }
        // 去掉白边，裁到实际模块矩阵
        var minX = ew, maxX = -1, minY = eh, maxY = -1
        for y in 0..<eh {
            for x in 0..<ew where mat[y][x] {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        let w = maxX - minX + 1
        let h = maxY - minY + 1
        guard w == h, w >= 21 else { return nil }
        var m = [[Bool]](repeating: [Bool](repeating: false, count: w), count: h)
        for y in 0..<h {
            for x in 0..<w {
                m[y][x] = mat[minY + y][minX + x]
            }
        }
        if validQR(m) { return m }
        // 兼容可能的上下/左右翻转：依据三个定位角自动校正
        let rowRev = Array(m.reversed())
        if validQR(rowRev) { return rowRev }
        let colRev = m.map { Array($0.reversed()) }
        if validQR(colRev) { return colRev }
        let both = rowRev.map { Array($0.reversed()) }
        if validQR(both) { return both }
        return m
    }

    /// 从图片中识别标准二维码（Vision 框架）
    static func decodeQR(uiImage: UIImage) -> String? {
        guard let cg = uiImage.cgImage else { return nil }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([request])
        let observations = (request.results ?? []).compactMap { $0 as? VNBarcodeObservation }
        return observations.first?.payloadStringValue
    }
}

// MARK: - 图像工具

/// 统一方向：重新绘制为 .up 的 UIImage，避免相册照片方向错乱
func tlNormalizeImage(_ image: UIImage) -> UIImage {
    if image.imageOrientation == .up && image.cgImage != nil { return image }
    let format = UIGraphicsImageRendererFormat()
    format.scale = image.scale
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
    return renderer.image { _ in
        image.draw(in: CGRect(origin: .zero, size: image.size))
    }
}

/// 最近邻放大预览图（导出 4× 高清 PNG 用）
func tlUpscaleNearest(_ image: UIImage, scale: Int) -> UIImage? {
    guard let cg = image.cgImage else { return nil }
    let w = cg.width * scale
    let h = cg.height * scale
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format)
    return renderer.image { ctx in
        ctx.cgContext.interpolationQuality = .none
        UIImage(cgImage: cg).draw(in: CGRect(x: 0, y: 0, width: w, height: h))
    }
}