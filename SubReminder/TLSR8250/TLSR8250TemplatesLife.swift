import UIKit

// MARK: - 挪车电话

private func tlRenderParking(_ x: TLSContext) {
    let c = x.c
    let W = x.W
    let H = x.H
    let header = x.s("header").tlOr("临时停靠 · 请多关照")
    let phoneDisp = tlFormatPhoneDisplay(x.s("phone"))
    let digits = tlSanitizePhoneDigits(x.s("phone"))
    let note = x.s("note").tlTrim
    let theme = x.s("theme", "redTop")
    let accent = tlAccent(theme)
    let isLand = x.isLand
    let hasQr = x.flag("showQr") && digits.count >= 3
    let inv = x.invert

    c.fillColor = .white
    c.fillRect(0, 0, W, H)

    if isLand {
        let barH: CGFloat = 24
        if theme == "redFrame" {
            c.strokeColor = .tlRed
            c.lineWidth = 3
            c.strokeRect(3, 3, W - 6, H - 6)
            c.fillColor = .tlRed
            c.font = c.pixel(12)
            c.textAlign = hasQr ? .left : .center
            c.fillText(header, hasQr ? 12 : W / 2, 21)
            c.fillRect(10, 28, hasQr ? W - 96 : W - 20, 2)
        } else {
            c.fillColor = accent
            c.fillRect(0, 0, W, barH)
            c.fillColor = .white
            c.font = c.pixel(12)
            c.textAlign = .center
            c.fillText(header, W / 2, 17)
        }

        if hasQr {
            let qrArea: CGFloat = 80
            let textW = W - qrArea
            let cx = (textW / 2).rounded() + 2
            c.fillColor = .black
            c.fitFontSize(phoneDisp, textW - 8, 24, 12)
            c.textAlign = .center
            c.fillText(phoneDisp, cx, 68)

            if !note.isEmpty {
                c.fillColor = .black
                c.fillRect(10, 82, textW - 18, 1)
                c.fillColor = accent == .tlRed ? .tlRed : .black
                c.fitFontSize(note, textW - 10, 12, 10)
                c.fillText(note, cx, 104)
            }

            c.fillColor = .black
            c.font = c.pixel(10)
            c.textAlign = .center
            c.fillText("扫码拨号", W - (qrArea / 2).rounded(), H - 6)

            c.finalize(invert: inv)
            c.drawQR("tel:\(digits)", W - (qrArea / 2).rounded(), 66, 74, 1)
        } else {
            c.fillColor = .black
            c.fitFontSize(phoneDisp, W - 16, 36, 12)
            c.textAlign = .center
            c.fillText(phoneDisp, W / 2, 72)

            if !note.isEmpty {
                c.fillColor = .black
                c.fillRect(24, 86, W - 48, 2)
                c.fillColor = accent == .tlRed ? .tlRed : .black
                c.fitFontSize(note, W - 20, 12, 10)
                c.fillText(note, W / 2, 107)
            }
            c.finalize(invert: inv)
        }
    } else {
        if theme == "redFrame" {
            c.strokeColor = .tlRed
            c.lineWidth = 3
            c.strokeRect(3, 3, W - 6, H - 6)
            c.fillColor = .tlRed
            c.font = c.pixel(12)
            c.drawWrappedText(header, W / 2, 26, W - 18, 16, 2, .center)
            c.fillRect(14, 52, W - 28, 2)
        } else {
            c.fillColor = accent
            c.fillRect(0, 0, W, 48)
            c.fillColor = .white
            c.font = c.pixel(12)
            c.drawWrappedText(header, W / 2, 22, W - 14, 16, 2, .center)
        }

        let parts = phoneDisp.components(separatedBy: " ")
        c.fillColor = .black
        c.textAlign = .center
        if parts.count == 3 {
            c.font = c.pixel(24)
            c.fillText(parts[0], W / 2, 82)
            c.fillText(parts[1], W / 2, 108)
            c.fillText(parts[2], W / 2, 134)
        } else {
            c.fitFontSize(phoneDisp, W - 14, 24, 10)
            c.fillText(phoneDisp, W / 2, 104)
        }

        if hasQr {
            let bottomText = note.isEmpty ? "扫码一键拨号" : note
            c.fillColor = .black
            c.fitFontSize(bottomText, W - 10, 12, 10)
            c.fillText(bottomText, W / 2, H - 9)
            c.finalize(invert: inv)
            c.drawQR("tel:\(digits)", W / 2, 186, 86, 1)
        } else {
            c.fillColor = accent
            c.fillRect(16, 156, W - 32, 2)
            c.fillColor = .black
            c.font = c.pixel(12)
            c.drawWrappedText(note.isEmpty ? "来电即挪 · 感谢理解" : note, W / 2, 184, W - 18, 18, 3, .center)
            c.finalize(invert: inv)
        }
    }
}

// MARK: - Wi-Fi 分享

private func tlRenderWifi(_ x: TLSContext) {
    let c = x.c
    let W = x.W
    let H = x.H
    let title = x.s("title").tlOr("WI-FI")
    let ssid = x.s("ssid").tlOr("MyHome_5G")
    let enc = x.s("enc", "WPA")
    let rawPwd = x.s("password")
    let pwd = enc == "nopass" ? "无密码" : (x.flag("hidePwd") ? "••••••（扫码连）" : rawPwd)
    let payload = tlBuildWifiPayload(ssid: ssid, password: rawPwd, encType: enc)
    let accent = tlAccent(x.s("theme"))
    let isLand = x.isLand
    let inv = x.invert

    c.fillColor = .white
    c.fillRect(0, 0, W, H)

    if isLand {
        let qrBox: CGFloat = 98
        let leftW = W - qrBox - 8

        c.fillColor = accent
        c.fillRect(0, 0, leftW, 24)
        c.fillColor = .white
        c.font = c.pixel(12)
        c.textAlign = .left
        c.fillText(title, 10, 17)

        c.fillColor = .black
        c.font = c.pixel(10)
        c.fillText("网络名称", 10, 46)
        c.fitFontSize(ssid, leftW - 14, 20, 10)
        c.fillText(ssid, 10, 68)

        c.fillColor = accent
        c.fillRect(10, 76, leftW - 18, 1.5)

        c.fillColor = .black
        c.font = c.pixel(10)
        c.fillText("密码", 10, 91)
        c.fitFontSize(pwd, leftW - 14, 12, 10)
        c.fillText(pwd, 10, 110)

        c.font = c.pixel(10)
        c.textAlign = .center
        c.fillText("扫码直连", W - qrBox / 2 - 2, H - 5)

        c.finalize(invert: inv)
        c.drawQR(payload, W - qrBox / 2 - 2, 54, 94, 1)
    } else {
        c.fillColor = accent
        c.fillRect(0, 0, W, 36)
        c.fillColor = .white
        c.font = c.pixel(12)
        c.textAlign = .center
        c.fillText(title, W / 2, 23)

        c.fillColor = .black
        c.font = c.pixel(10)
        c.fillText("扫码连接无线网", W / 2, 162)

        c.fillColor = accent
        c.fillRect(14, 170, W - 28, 2)

        c.fillColor = .black
        c.textAlign = .left
        c.font = c.pixel(10)
        c.fillText("SSID:", 10, 190)
        c.fitFontSize(ssid, W - 20, 20, 10)
        c.fillText(ssid, 10, 208)

        c.font = c.pixel(10)
        c.fillText("PWD:", 10, 226)
        c.fitFontSize(pwd, W - 20, 12, 10)
        c.fillText(pwd, 10, 242)

        c.finalize(invert: inv)
        c.drawQR(payload, W / 2, 96, 104, 1)
    }
}

// MARK: - 门口提示牌

private func tlRenderDoor(_ x: TLSContext) {
    let c = x.c
    let W = x.W
    let H = x.H
    let badge = x.s("badge").tlOr("NOTICE")
    let title = x.s("title").tlOr("请放门口")
    let sub = x.s("sub").tlTrim
    let phone = x.s("phone").tlTrim
    let accent = tlAccent(x.s("theme"))
    let isLand = x.isLand
    let inv = x.invert

    c.fillColor = .white
    c.fillRect(0, 0, W, H)

    if isLand {
        c.fillColor = accent
        c.fillRect(0, 0, W, 24)
        c.fillColor = .white
        c.font = c.pixel(12)
        c.textAlign = .center
        c.fillText(badge, W / 2, 17)

        c.fillColor = .black
        c.fitFontSize(title, W - 20, 24, 12)
        c.textAlign = .center
        c.fillText(title, W / 2, 60)

        c.fillColor = accent
        c.fillRect(24, 70, W - 48, 2)

        c.fillColor = .black
        c.font = c.pixel(12)
        if !phone.isEmpty {
            c.drawWrappedText(sub, W / 2, 90, W - 20, 15, 1, .center)
            c.fillColor = accent
            c.font = c.pixel(12)
            c.fillText("TEL: \(tlFormatPhoneDisplay(phone))", W / 2, 112)
        } else {
            c.drawWrappedText(sub, W / 2, 92, W - 22, 16, 2, .center)
        }
    } else {
        c.fillColor = accent
        c.fillRect(0, 0, W, 44)
        c.fillColor = .white
        c.font = c.pixel(12)
        c.textAlign = .center
        c.fillText(badge, W / 2, 27)

        c.fillColor = .black
        c.font = c.pixel(20)
        let used = c.drawWrappedText(title, W / 2, 82, W - 18, 26, 2, .center)
        let lineY = 82 + CGFloat(used) * 26 - 8

        c.fillColor = accent
        c.fillRect(16, lineY, W - 32, 2)

        c.fillColor = .black
        c.font = c.pixel(12)
        c.drawWrappedText(sub, W / 2, lineY + 24, W - 18, 18, 4, .center)

        if !phone.isEmpty {
            c.fillColor = accent
            c.fillRect(12, H - 30, W - 24, 22)
            c.fillColor = .white
            let disp = tlFormatPhoneDisplay(phone)
            c.fitFontSize(disp, W - 30, 12, 10)
            c.textAlign = .center
            c.fillText(disp, W / 2, H - 15)
        }
    }
    c.finalize(invert: inv)
}

// MARK: - 收纳标签

private func tlRenderLabel(_ x: TLSContext) {
    let c = x.c
    let W = x.W
    let H = x.H
    let code = x.s("code").tlOr("TAG")
    let title = x.s("title").tlOr("收纳箱")
    let items = x.s("items").components(separatedBy: "\n")
        .map { $0.tlTrim }
        .filter { !$0.isEmpty }
    let date = x.s("date").tlTrim
    let accent = tlAccent(x.s("theme"))
    let isLand = x.isLand
    let inv = x.invert

    c.fillColor = .white
    c.fillRect(0, 0, W, H)
    c.strokeColor = .black
    c.lineWidth = 2
    c.strokeRect(2, 2, W - 4, H - 4)

    if isLand {
        c.fillColor = accent
        c.fillRect(2, 2, W - 4, 30)
        c.fillColor = .white
        c.textAlign = .left
        c.fitFontSize(title, W - 82, 20, 10)
        c.fillText(title, 10, 22)

        c.fillColor = .white
        c.font = c.pixel(10)
        c.textAlign = .right
        c.fillText(code, W - 10, 21)

        c.fillColor = .black
        c.textAlign = .left
        var y: CGFloat = 50
        for line in items.prefix(4) {
            c.fitFontSize(line, W - 20, 12, 10)
            c.fillText(line, 10, y)
            y += 17
        }

        if !date.isEmpty {
            c.fillColor = accent
            c.font = c.pixel(10)
            c.textAlign = .right
            c.fillText(date, W - 8, H - 7)
        }
    } else {
        c.fillColor = accent
        c.fillRect(2, 2, W - 4, 52)
        c.fillColor = .white
        c.font = c.pixel(10)
        c.textAlign = .left
        c.fillText(code, 10, 19)
        c.fitFontSize(title, W - 18, 20, 10)
        c.fillText(title, 10, 41)

        c.fillColor = .black
        var y: CGFloat = 74
        for line in items.prefix(7) {
            c.fitFontSize(line, W - 18, 12, 10)
            c.fillText(line, 9, y)
            y += 22
        }

        if !date.isEmpty {
            c.fillColor = .black
            c.fillRect(10, H - 24, W - 20, 1.5)
            c.fillColor = accent
            c.font = c.pixel(10)
            c.textAlign = .center
            c.fillText(date, W / 2, H - 9)
        }
    }
    c.finalize(invert: inv)
}

// MARK: - 个人名片

private func tlRenderCard(_ x: TLSContext) {
    let c = x.c
    let W = x.W
    let H = x.H
    let name = x.s("name").tlOr("InkCard")
    let bio = x.s("bio").tlTrim
    let qrText = x.s("qrText").tlOr(TLSR8250AuthorGitHub)
    let footer = x.s("footer").tlOr("扫码联系我")
    let accent = tlAccent(x.s("theme"))
    let isLand = x.isLand
    let inv = x.invert

    c.fillColor = .white
    c.fillRect(0, 0, W, H)

    if !isLand {
        c.fillColor = accent
        c.fillRect(0, 0, W, 56)
        c.fillColor = .white
        c.textAlign = .center
        c.fitFontSize(name, W - 16, 20, 12)
        c.fillText(name, W / 2, 28)
        if !bio.isEmpty {
            c.fitFontSize(bio, W - 14, 12, 10)
            c.fillText(bio, W / 2, 47)
        }

        c.fillColor = .black
        c.fillRect(18, H - 34, W - 36, 2)
        c.fillColor = accent
        c.fitFontSize(footer, W - 14, 12, 10)
        c.textAlign = .center
        c.fillText(footer, W / 2, H - 14)

        c.finalize(invert: inv)
        c.drawQR(qrText, W / 2, 136, 106, 1)
    } else {
        let qrArea: CGFloat = 104
        let rx = qrArea + 8
        let rw = W - rx - 8

        c.fillColor = accent
        c.fillRect(rx, 10, rw, 28)
        c.fillColor = .white
        c.textAlign = .left
        c.fitFontSize(name, rw - 12, 20, 10)
        c.fillText(name, rx + 6, 29)

        c.fillColor = .black
        c.font = c.pixel(12)
        c.drawWrappedText(bio, rx + 2, 58, rw - 4, 18, 2, .left)

        c.fillColor = accent
        c.fillRect(rx, H - 28, rw, 2)
        c.fillColor = .black
        c.fitFontSize(footer, rw - 4, 12, 10)
        c.textAlign = .left
        c.fillText(footer, rx + 2, H - 10)

        c.finalize(invert: inv)
        c.drawQR(qrText, qrArea / 2 + 4, H / 2, 100, 1)
    }
}

// MARK: - 防丢 / 宠物牌

private func tlRenderLost(_ x: TLSContext) {
    let c = x.c
    let W = x.W
    let H = x.H
    let header = x.s("header").tlOr("拾获请联系")
    let item = x.s("item").tlOr("随身物品")
    let phoneDisp = tlFormatPhoneDisplay(x.s("phone"))
    let digits = tlSanitizePhoneDigits(x.s("phone"))
    let note = x.s("note").tlTrim
    let accent = tlAccent(x.s("theme"))
    let isLand = x.isLand
    let hasQr = x.flag("showQr") && digits.count >= 3
    let inv = x.invert

    c.fillColor = .white
    c.fillRect(0, 0, W, H)

    if isLand {
        c.fillColor = accent
        c.fillRect(0, 0, W, 24)
        c.fillColor = .white
        c.font = c.pixel(12)
        c.textAlign = .center
        c.fillText(header, W / 2, 17)

        let textW = hasQr ? W - 80 : W - 16
        let tx = hasQr ? CGFloat(10) : W / 2
        c.textAlign = hasQr ? .left : .center

        c.fillColor = .black
        c.fitFontSize(item, textW - 6, 12, 10)
        c.fillText(item, tx, 45)

        c.fillColor = accent
        c.fitFontSize(phoneDisp, textW - 6, 24, 12)
        c.fillText(phoneDisp, tx, 80)

        if !note.isEmpty {
            c.fillColor = .black
            c.fitFontSize(note, textW - 6, 10, 10)
            c.fillText(note, tx, 107)
        }

        c.finalize(invert: inv)
        if hasQr { c.drawQR("tel:\(digits)", W - 39, 73, 74, 1) }
    } else {
        c.fillColor = accent
        c.fillRect(0, 0, W, 44)
        c.fillColor = .white
        c.font = c.pixel(12)
        c.drawWrappedText(header, W / 2, 20, W - 14, 16, 2, .center)

        c.fillColor = .black
        c.textAlign = .center
        c.fitFontSize(item, W - 14, 20, 10)
        c.fillText(item, W / 2, 70)

        c.fillColor = accent
        c.fitFontSize(phoneDisp, W - 12, 20, 10)
        c.fillText(phoneDisp, W / 2, 98)

        c.fillColor = .black
        c.fillRect(14, 108, W - 28, 2)

        if hasQr {
            c.font = c.pixel(12)
            c.drawWrappedText(note.isEmpty ? "扫码拨号" : note, W / 2, H - 22, W - 14, 14, 2, .center)
            c.finalize(invert: inv)
            c.drawQR("tel:\(digits)", W / 2, 162, 86, 1)
        } else {
            c.font = c.pixel(12)
            c.drawWrappedText(note.isEmpty ? "拾获请联系" : note, W / 2, 142, W - 18, 18, 4, .center)
            c.finalize(invert: inv)
        }
    }
}

// MARK: - 注册

let TLSR8250LifeTemplates: [TLTemplate] = [
    TLTemplate(
        id: "parking",
        category: "life",
        icon: "car.fill",
        title: "挪车电话",
        desc: "大字号手机 · 扫码拨号",
        badge: "热门",
        defaultOrientation: .landscape,
        defaultText: [
            "header": "临时停靠 · 请多关照",
            "phone": "13800138000",
            "note": "来电即挪 · 感谢理解",
            "theme": "redTop"
        ],
        defaultFlags: ["showQr": true],
        fields: [
            TLField(key: "header", label: "顶部提示语", kind: .text, placeholder: "临时停靠 · 请多关照"),
            TLField(key: "phone", label: "手机号码", kind: .text, placeholder: "输入 11 位手机号，自动分段"),
            TLField(key: "note", label: "底部备注", kind: .text, placeholder: "来电即挪 · 感谢理解"),
            TLField(key: "theme", label: "配色样式", kind: .select([
                TLSOption(value: "redTop", label: "经典红顶（醒目）"),
                TLSOption(value: "redFrame", label: "白底红框（高对比）"),
                TLSOption(value: "blackTop", label: "极简黑顶")
            ])),
            TLField(key: "showQr", label: "显示扫码拨号二维码 (tel:)", kind: .checkbox)
        ],
        render: tlRenderParking
    ),
    TLTemplate(
        id: "wifi",
        category: "life",
        icon: "wifi",
        title: "Wi-Fi 分享",
        desc: "访客扫码一键连网",
        badge: "实用",
        defaultOrientation: .landscape,
        defaultText: [
            "title": "GUEST WI-FI",
            "ssid": "MyHome_5G",
            "password": "password123",
            "enc": "WPA",
            "theme": "redTop"
        ],
        defaultFlags: ["hidePwd": false],
        fields: [
            TLField(key: "title", label: "卡片标题", kind: .text, placeholder: "GUEST WI-FI"),
            TLField(key: "ssid", label: "Wi-Fi 名称 (SSID)", kind: .text, placeholder: "无线网络名称"),
            TLField(key: "password", label: "Wi-Fi 密码", kind: .text, placeholder: "留空或选无密码"),
            TLField(key: "enc", label: "加密方式", kind: .select([
                TLSOption(value: "WPA", label: "WPA / WPA2 / WPA3"),
                TLSOption(value: "WEP", label: "WEP"),
                TLSOption(value: "nopass", label: "无密码 (开放网络)")
            ])),
            TLField(key: "theme", label: "配色主题", kind: .select([
                TLSOption(value: "redTop", label: "经典红"),
                TLSOption(value: "blackTop", label: "极简黑")
            ])),
            TLField(key: "hidePwd", label: "隐藏明文密码（仅扫码直连）", kind: .checkbox)
        ],
        render: tlRenderWifi
    ),
    TLTemplate(
        id: "door",
        category: "life",
        icon: "house.fill",
        title: "门口提示牌",
        desc: "外卖挂门把 · 勿敲门",
        defaultOrientation: .landscape,
        defaultText: [
            "badge": "DOOR NOTICE",
            "title": "外卖请挂门把手",
            "sub": "辛苦小哥，放好发消息即可，祝一路顺风！",
            "phone": "",
            "theme": "redTop"
        ],
        presets: [
            TLPreset(label: "外卖挂门把", text: ["badge": "外卖提示", "title": "请挂门把手", "sub": "无需敲门 · 放好发消息即可 · 辛苦了！", "theme": "redTop"]),
            TLPreset(label: "宝宝睡觉", text: ["badge": "请勿敲门", "title": "宝宝正在睡觉", "sub": "快递/外卖请放门口，请勿按门铃！", "theme": "redTop"]),
            TLPreset(label: "快递放门口", text: ["badge": "快递提示", "title": "快递请放门口", "sub": "家中有人不便开门，放鞋柜上即可", "theme": "blackTop"]),
            TLPreset(label: "外出休假", text: ["badge": "AWAY", "title": "家中暂无人", "sub": "快递请放驿站或代收点，谢谢！", "theme": "blackTop"])
        ],
        fields: [
            TLField(key: "badge", label: "顶部小标题", kind: .text, placeholder: "外卖提示 / 请勿敲门"),
            TLField(key: "title", label: "醒目主提示", kind: .text, placeholder: "外卖请挂门把手"),
            TLField(key: "sub", label: "详细说明", kind: .textarea, placeholder: "补充说明..."),
            TLField(key: "phone", label: "联系电话（可选，留空不显示）", kind: .text, placeholder: "例如 13800138000"),
            TLField(key: "theme", label: "配色主题", kind: .select([
                TLSOption(value: "redTop", label: "警示红"),
                TLSOption(value: "blackTop", label: "极简黑")
            ]))
        ],
        render: tlRenderDoor
    ),
    TLTemplate(
        id: "label",
        category: "life",
        icon: "shippingbox.fill",
        title: "收纳标签",
        desc: "箱盒药箱分类清单",
        defaultOrientation: .landscape,
        defaultText: [
            "code": "BOX-01",
            "title": "数码线材与充电器",
            "items": "· Type-C 快充线 ×4\n· 氮化镓充电头\n· 读卡器 / 转接头\n· 备用电池",
            "date": tlTodayStr(),
            "theme": "blackTop"
        ],
        presets: [
            TLPreset(label: "线材盒", text: ["code": "CABLE-01", "title": "数码线材与充电器", "items": "· Type-C 快充线 ×4\n· 氮化镓充电头\n· 读卡器 / 转接头\n· 备用电池", "theme": "blackTop"]),
            TLPreset(label: "家庭药箱", text: ["code": "MED-A", "title": "常备感冒退烧药", "items": "· 布洛芬缓释胶囊\n· 体温计 / 酒精棉\n· 创可贴 / 碘伏\n· 有效期内请定期检查", "theme": "redTop"]),
            TLPreset(label: "电子元件", text: ["code": "DEV-03", "title": "TLSR8250 开发配件", "items": "· 2.13寸三色墨水屏\n· CH340 USB-TTL\n· 杜邦线 / 排针\n· 焊锡丝 / 助焊剂", "theme": "blackTop"])
        ],
        fields: [
            TLField(key: "code", label: "编号 / 位置码", kind: .text, placeholder: "BOX-01"),
            TLField(key: "title", label: "分类大标题", kind: .text, placeholder: "数码线材与充电器"),
            TLField(key: "items", label: "物品清单（每行一项）", kind: .textarea),
            TLField(key: "date", label: "整理 / 有效期日期", kind: .date),
            TLField(key: "theme", label: "配色主题", kind: .select([
                TLSOption(value: "blackTop", label: "极简黑标"),
                TLSOption(value: "redTop", label: "警示红标")
            ]))
        ],
        render: tlRenderLabel
    ),
    TLTemplate(
        id: "card",
        category: "life",
        icon: "person.crop.rectangle",
        title: "个人名片",
        desc: "主页与社交二维码",
        defaultOrientation: .portrait,
        qrDecodeField: "qrText",
        defaultText: [
            "name": "hungtcs",
            "bio": "硬件折腾 · 开源玩家",
            "qrText": TLSR8250AuthorGitHub,
            "footer": "扫码访问主页",
            "theme": "redTop"
        ],
        fields: [
            TLField(key: "name", label: "姓名 / 昵称", kind: .text, placeholder: "你的名字或 ID"),
            TLField(key: "bio", label: "头衔 / 一句话简介", kind: .text, placeholder: "例如：工程师 · 创客"),
            TLField(key: "qrText", label: "二维码内容（网址 / 微信链接 / 文本）", kind: .text, placeholder: "https://..."),
            TLField(key: "footer", label: "底部引导语", kind: .text, placeholder: "扫码联系我"),
            TLField(key: "theme", label: "配色主题", kind: .select([
                TLSOption(value: "redTop", label: "经典红"),
                TLSOption(value: "blackTop", label: "商务黑")
            ]))
        ],
        render: tlRenderCard
    ),
    TLTemplate(
        id: "lost",
        category: "life",
        icon: "tag.fill",
        title: "防丢 / 宠物牌",
        desc: "背包与宠物联系卡",
        defaultOrientation: .landscape,
        defaultText: [
            "header": "如果我走丢了 · 请联系",
            "item": "我的背包 / 小橘猫",
            "phone": "13800138000",
            "note": "拾获归还 · 必有重谢",
            "theme": "redTop"
        ],
        defaultFlags: ["showQr": true],
        presets: [
            TLPreset(label: "背包防丢", text: ["header": "物品防丢卡 · 拾获请联系", "item": "我的随身背包", "note": "内有重要物品 · 必有重谢"]),
            TLPreset(label: "宠物铭牌", text: ["header": "我走丢了 · 帮我回家", "item": "小橘 · 很乖不咬人", "note": "请联系主人 · 感激不尽"]),
            TLPreset(label: "行李牌", text: ["header": "LUGGAGE TAG", "item": "托运行李 · 勿错拿", "note": "如误拿请致电联系"])
        ],
        fields: [
            TLField(key: "header", label: "顶部警示语", kind: .text, placeholder: "如果我走丢了 · 请联系"),
            TLField(key: "item", label: "物品 / 宠物名称", kind: .text, placeholder: "例如：小橘 / 随身背包"),
            TLField(key: "phone", label: "联系电话", kind: .text, placeholder: "13800138000"),
            TLField(key: "note", label: "酬谢 / 备注", kind: .text, placeholder: "拾获归还 · 必有重谢"),
            TLField(key: "theme", label: "配色主题", kind: .select([
                TLSOption(value: "redTop", label: "醒目红顶"),
                TLSOption(value: "blackTop", label: "极简黑顶")
            ])),
            TLField(key: "showQr", label: "显示扫码拨号二维码", kind: .checkbox)
        ],
        render: tlRenderLost
    )
]