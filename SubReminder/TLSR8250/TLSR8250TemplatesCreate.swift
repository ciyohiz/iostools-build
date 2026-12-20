import UIKit

// MARK: - 竖排诗词

private func tlRenderPoem(_ x: TLSContext) {
    let c = x.c
    let W = x.W
    let H = x.H
    let body = x.s("body").tlOr("行到水穷处\n坐看云起时")
    let author = x.s("author").tlTrim
    let seal = String(Array(x.s("seal").tlTrim.prefix(2)))
    let border = x.s("border", "double")
    let isLand = x.isLand

    c.fillColor = .white
    c.fillRect(0, 0, W, H)

    if border == "double" {
        c.strokeColor = .black
        c.lineWidth = 2
        c.strokeRect(5, 5, W - 10, H - 10)
        c.lineWidth = 1
        c.strokeRect(9, 9, W - 18, H - 18)
    } else if border == "single" {
        c.strokeColor = .black
        c.lineWidth = 1.5
        c.strokeRect(7, 7, W - 14, H - 14)
    }

    if !isLand {
        c.fillColor = .black
        c.font = c.pixel(24)
        c.drawVerticalText(body, W - 26, 40, 26, 25, 8, 3)

        if !author.isEmpty {
            c.fillColor = .black
            c.font = c.pixel(12)
            c.drawVerticalText(author, 22, 66, 14, 14, 10, 1)
        }

        if !seal.isEmpty {
            let sx: CGFloat = 14
            let sy = H - 46
            let sealChars = Array(seal)
            c.fillColor = .tlRed
            c.fillRect(sx, sy, 18, sealChars.count == 2 ? 32 : 18)
            c.fillColor = .white
            c.font = c.pixel(12)
            c.textAlign = .center
            c.fillText(String(sealChars[0]), sx + 9, sy + 13)
            if sealChars.count > 1 { c.fillText(String(sealChars[1]), sx + 9, sy + 27) }
        }
    } else {
        c.fillColor = .black
        c.font = c.pixel(24)
        let lines = body.components(separatedBy: "\n").map { $0.tlTrim }.filter { !$0.isEmpty }
        let take = Array(lines.prefix(3))
        let startY: CGFloat = take.count == 1 ? 58 : (take.count == 2 ? 46 : 36)
        c.textAlign = .center
        for (i, l) in take.enumerated() {
            c.fillText(l, (W / 2).rounded(), startY + CGFloat(i) * 26)
        }

        if !author.isEmpty {
            c.font = c.pixel(12)
            c.textAlign = .right
            c.fillText("—— \(author)", W - 44, H - 16)
        }
        if !seal.isEmpty {
            let sx = W - 36
            let sy = H - 36
            c.fillColor = .tlRed
            c.fillRect(sx, sy, 26, 20)
            c.fillColor = .white
            c.font = c.pixel(12)
            c.textAlign = .center
            c.fillText(seal, sx + 13, sy + 14)
        }
    }
    c.finalize(invert: x.invert)
}

// MARK: - 万能二维码

private func tlRenderQrcode(_ x: TLSContext) {
    let c = x.c
    let W = x.W
    let H = x.H
    let title = x.s("title").tlOr("QR CODE")
    let content = x.s("content").tlOr(TLSR8250AuthorBilibili)
    let footer = x.s("footer").tlTrim
    let accent = tlAccent(x.s("theme"))
    let isLand = x.isLand
    let inv = x.invert

    c.fillColor = .white
    c.fillRect(0, 0, W, H)

    if !isLand {
        c.fillColor = accent
        c.fillRect(0, 0, W, 42)
        c.fillColor = .white
        c.textAlign = .center
        c.fitFontSize(title, W - 14, 20, 10)
        c.fillText(title, W / 2, 27)

        if !footer.isEmpty {
            c.fillColor = .black
            c.fitFontSize(footer, W - 14, 12, 10)
            c.fillText(footer, W / 2, H - 16)
        }

        c.finalize(invert: inv)
        c.drawQR(content, W / 2, 134, 108, 1)
    } else {
        let qrBox: CGFloat = 104
        let rx = qrBox + 10
        let rw = W - rx - 8

        c.fillColor = accent
        c.fillRect(rx, 10, rw, 30)
        c.fillColor = .white
        c.textAlign = .left
        c.fitFontSize(title, rw - 10, 20, 10)
        c.fillText(title, rx + 6, 30)

        if !footer.isEmpty {
            c.fillColor = .black
            c.font = c.pixel(12)
            c.drawWrappedText(footer, rx + 2, 66, rw - 4, 18, 3, .left)
        }

        c.finalize(invert: inv)
        c.drawQR(content, qrBox / 2 + 4, H / 2, 100, 1)
    }
}

// MARK: - 图片刷图

private func tlRenderPhoto(_ x: TLSContext) {
    let c = x.c
    let W = x.W
    let H = x.H

    c.fillColor = .white
    c.fillRect(0, 0, W, H)

    guard let photo = x.photo, let cg = photo.cgImage else {
        c.strokeColor = .black
        c.lineWidth = 2
        c.strokeRect(8, 8, W - 16, H - 16)
        c.fillColor = .tlRed
        c.font = c.pixel(12)
        c.textAlign = .center
        c.fillText("请选择图片", (W / 2).rounded(), (H / 2 - 4).rounded())
        c.fillColor = .black
        c.font = c.pixel(12)
        c.fillText("\(Int(W)) × \(Int(H)) px", (W / 2).rounded(), (H / 2 + 16).rounded())
        c.finalize(invert: x.invert)
        return
    }

    let fit = x.s("fit", "cover")
    let zoom = CGFloat(x.num("zoom", 1.0))
    let posX = CGFloat(x.num("posX", 0))
    let posY = CGFloat(x.num("posY", 0))
    let iw = CGFloat(cg.width)
    let ih = CGFloat(cg.height)

    if fit == "cover" {
        let scale = max(W / iw, H / ih) * zoom
        let sw = W / scale
        let sh = H / scale
        let maxShiftX = max(0, (iw - sw) / 2)
        let maxShiftY = max(0, (ih - sh) / 2)
        let sx = (iw - sw) / 2 - (posX / 100) * maxShiftX
        let sy = (ih - sh) / 2 - (posY / 100) * maxShiftY
        c.draw(cg, from: CGRect(x: sx, y: sy, width: sw, height: sh), to: CGRect(x: 0, y: 0, width: W, height: H))
    } else {
        let scale = min(W / iw, H / ih) * zoom
        let dw = iw * scale
        let dh = ih * scale
        let dx = (W - dw) / 2 + (posX / 100) * (W / 2)
        let dy = (H - dh) / 2 + (posY / 100) * (H / 2)
        c.draw(cg, from: CGRect(x: 0, y: 0, width: iw, height: ih), to: CGRect(x: dx, y: dy, width: dw, height: dh))
    }

    c.adjustBrightnessContrast(bright: Int(x.num("bright", 0)), contrast: Int(x.num("contrast", 10)))
    c.finalize(invert: x.invert, dither: x.s("dither", "fs") != "none", redSens: CGFloat(x.num("redSens", 1.0)))
}

// MARK: - 三色涂鸦

private func tlRenderDraw(_ x: TLSContext) {
    let c = x.c
    let W = x.W
    let H = x.H

    c.fillColor = .white
    c.fillRect(0, 0, W, H)

    if x.strokes.isEmpty {
        c.strokeColor = .black
        c.lineWidth = 1
        c.drawDashedRect(8, 8, W - 16, H - 16, dash: [4, 4])
        c.fillColor = .black
        c.font = c.pixel(12)
        c.textAlign = .center
        c.fillText("直接在画布上涂鸦或签名", (W / 2).rounded(), (H / 2 + 4).rounded())
    } else {
        c.drawStrokes(x.strokes, W: W, H: H)
    }
    c.finalize(invert: x.invert)
}

// MARK: - 注册

let TLSR8250CreateTemplates: [TLTemplate] = [
    TLTemplate(
        id: "poem",
        category: "create",
        icon: "textformat",
        title: "竖排诗词",
        desc: "古风竖排与红色印章",
        badge: "高颜值",
        defaultOrientation: .portrait,
        defaultText: [
            "body": "行到水穷处\n坐看云起时",
            "author": "王维 · 终南别业",
            "seal": "清欢",
            "border": "double"
        ],
        presets: [
            TLPreset(label: "终南别业", text: ["body": "行到水穷处\n坐看云起时", "author": "王维 · 终南别业", "seal": "清欢"]),
            TLPreset(label: "定风波", text: ["body": "竹杖芒鞋轻胜马\n一蓑烟雨任平生", "author": "苏轼 · 定风波", "seal": "自在"]),
            TLPreset(label: "静夜思", text: ["body": "举头望明月\n低头思故乡", "author": "李白 · 静夜思", "seal": "明月"]),
            TLPreset(label: "极客铭", text: ["body": "保持饥饿\n保持愚蠢", "author": "STAY FOOLISH", "seal": "极客"])
        ],
        fields: [
            TLField(key: "body", label: "诗词 / 格言正文（换行分列）", kind: .textarea),
            TLField(key: "author", label: "落款 / 作者", kind: .text, placeholder: "王维 · 终南别业"),
            TLField(key: "seal", label: "红色印章字（1~2 字）", kind: .text, placeholder: "清欢"),
            TLField(key: "border", label: "边框样式", kind: .select([
                TLSOption(value: "double", label: "古籍双线框"),
                TLSOption(value: "single", label: "极简细框"),
                TLSOption(value: "none", label: "无边框留白")
            ]))
        ],
        render: tlRenderPoem
    ),
    TLTemplate(
        id: "qrcode",
        category: "create",
        icon: "qrcode",
        title: "万能二维码",
        desc: "链接生成 · 截图识别重绘",
        defaultOrientation: .portrait,
        qrDecodeField: "content",
        defaultText: [
            "title": "扫码支持 / 联系",
            "content": TLSR8250AuthorBilibili,
            "footer": "微信 / 浏览器扫一扫",
            "theme": "redTop"
        ],
        presets: [
            TLPreset(label: "B站主页", text: ["title": "Bilibili 主页", "content": TLSR8250AuthorBilibili, "footer": "欢迎三连关注", "theme": "redTop"]),
            TLPreset(label: "GitHub", text: ["title": "开源项目", "content": TLSR8250AuthorGitHub, "footer": "扫码 Star 支持", "theme": "blackTop"]),
            TLPreset(label: "收款牌", text: ["title": "扫码支付", "footer": "感谢惠顾 · 扫码付款", "theme": "redTop"])
        ],
        fields: [
            TLField(key: "title", label: "顶部标题", kind: .text, placeholder: "扫码支持 / 收款"),
            TLField(key: "content", label: "二维码内容（可手动输入或从截图识别）", kind: .text, placeholder: "https://..."),
            TLField(key: "footer", label: "底部引导语", kind: .text, placeholder: "微信 / 浏览器扫一扫"),
            TLField(key: "theme", label: "配色主题", kind: .select([
                TLSOption(value: "redTop", label: "醒目红顶"),
                TLSOption(value: "blackTop", label: "商务黑顶")
            ]))
        ],
        render: tlRenderQrcode
    ),
    TLTemplate(
        id: "photo",
        category: "create",
        icon: "photo.fill",
        title: "图片刷图",
        desc: "相册选图与三色抖动",
        defaultOrientation: .portrait,
        isPhoto: true,
        defaultText: [
            "fit": "cover",
            "dither": "fs",
            "zoom": "1.0",
            "posX": "0",
            "posY": "0",
            "bright": "0",
            "contrast": "10",
            "redSens": "1.0"
        ],
        fields: [
            TLField(key: "fit", label: "缩放方式", kind: .select([
                TLSOption(value: "cover", label: "铺满裁切 (Cover)"),
                TLSOption(value: "contain", label: "完整留白 (Contain)")
            ])),
            TLField(key: "dither", label: "抖动算法", kind: .select([
                TLSOption(value: "fs", label: "Floyd-Steinberg"),
                TLSOption(value: "none", label: "阈值锐化（无抖动）")
            ])),
            TLField(key: "zoom", label: "缩放倍率", kind: .range(min: 1.0, max: 3.0, step: 0.05), fmt: { v in
                String(format: "%.2fx", Double(v) ?? 0)
            }),
            TLField(key: "posX", label: "水平位置 X", kind: .range(min: -100, max: 100, step: 1), fmt: { v in "\(v)%" }),
            TLField(key: "posY", label: "垂直位置 Y", kind: .range(min: -100, max: 100, step: 1), fmt: { v in "\(v)%" }),
            TLField(key: "bright", label: "亮度", kind: .range(min: -80, max: 80, step: 1)),
            TLField(key: "contrast", label: "对比度", kind: .range(min: -60, max: 80, step: 1)),
            TLField(key: "redSens", label: "红色灵敏度", kind: .range(min: 0.5, max: 1.8, step: 0.1))
        ],
        render: tlRenderPhoto
    ),
    TLTemplate(
        id: "draw",
        category: "create",
        icon: "paintbrush.pointed.fill",
        title: "三色涂鸦",
        desc: "手指自由手绘与签名",
        badge: "好玩",
        defaultOrientation: .landscape,
        isDraw: true,
        fields: [],
        render: tlRenderDraw
    )
]