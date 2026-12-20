import UIKit

// MARK: - 三色撕历

private func tlRenderCal(_ x: TLSContext) {
    let c = x.c
    let W = x.W
    let H = x.H
    let parts = tlDateParts(x.s("date"))
    let year = parts.year
    let month = parts.month
    let day = parts.day
    let weekday = parts.weekday // 0 = 周日
    let wkNames = ["星期日", "星期一", "星期二", "星期三", "星期四", "星期五", "星期六"]
    let monNames = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
    let wkCN = wkNames[weekday % 7]
    let monEN = monNames[(month - 1) % 12]
    let sub = x.s("sub").tlTrim.isEmpty ? "\(monEN) \(year)" : x.s("sub").tlTrim
    let quote = x.s("quote").tlTrim
    let theme = x.s("theme", "redTop")
    let headerColor: UIColor = theme == "blackTop" ? .black : .tlRed
    let isLand = x.isLand
    let inv = x.invert

    c.fillColor = .white
    c.fillRect(0, 0, W, H)

    if !isLand {
        if theme == "frame" {
            c.strokeColor = .black
            c.lineWidth = 2
            c.strokeRect(4, 4, W - 8, H - 8)
            c.strokeColor = .tlRed
            c.lineWidth = 1
            c.strokeRect(8, 8, W - 16, H - 16)
            c.fillColor = .tlRed
            c.font = c.pixel(12)
            c.textAlign = .center
            c.fillText("\(year) · \(tlPad2(month))月", W / 2, 30)
        } else {
            c.fillColor = headerColor
            c.fillRect(0, 0, W, 46)
            c.fillColor = .white
            c.font = c.pixel(12)
            c.textAlign = .center
            c.fillText("\(year) / \(tlPad2(month))", W / 2, 21)
            c.font = c.pixel(12)
            c.fillText(wkCN, W / 2, 38)
        }

        c.fillColor = (weekday == 0 || weekday == 6) ? .tlRed : .black
        c.font = c.pixel(72)
        c.textAlign = .center
        c.fillText(String(day), W / 2, theme == "frame" ? 116 : 128)

        c.fillColor = .black
        c.font = c.pixel(12)
        c.fillText(theme == "frame" ? "\(wkCN) · \(sub)" : sub, W / 2, 156)

        c.fillColor = .tlRed
        c.fillRect(20, 168, W - 40, 2)

        c.fillColor = .black
        c.font = c.pixel(12)
        c.drawWrappedText(quote, W / 2, 192, W - 22, 17, 3, .center)
    } else {
        let leftW: CGFloat = 104
        if theme == "frame" {
            c.strokeColor = .black
            c.lineWidth = 2
            c.strokeRect(3, 3, W - 6, H - 6)
            c.fillColor = .tlRed
            c.fillRect(leftW, 12, 2, H - 24)
            c.font = c.pixel(12)
            c.textAlign = .center
            c.fillText("\(year)/\(month)", leftW / 2, 26)
            c.fillColor = .black
            c.font = c.pixel(60)
            c.fillText(String(day), leftW / 2, 86)
            c.font = c.pixel(12)
            c.fillText(wkCN, leftW / 2, 108)
        } else {
            c.fillColor = headerColor
            c.fillRect(0, 0, leftW, H)
            c.fillColor = .white
            c.textAlign = .center
            c.font = c.pixel(12)
            c.fillText("\(year) · \(tlPad2(month))月", leftW / 2, 24)
            c.font = c.pixel(60)
            c.fillText(String(day), leftW / 2, 84)
            c.font = c.pixel(12)
            c.fillText(wkCN, leftW / 2, 108)
        }

        let rx = leftW + 12
        let rw = W - rx - 10
        c.fillColor = .tlRed
        c.font = c.pixel(12)
        c.textAlign = .left
        c.fillText(sub, rx, 32)

        c.fillColor = .black
        c.fillRect(rx, 42, rw, 2)

        c.font = c.pixel(12)
        c.drawWrappedText(quote, rx, 66, rw, 18, 3, .left)
    }
    c.finalize(invert: inv)
}

// MARK: - 倒数日

private func tlRenderCountdown(_ x: TLSContext) {
    let c = x.c
    let W = x.W
    let H = x.H
    let title = x.s("title").tlOr("倒数日")
    let dateStr = x.s("date")
    let cal = Calendar.current
    let today = cal.startOfDay(for: Date())
    let target = cal.startOfDay(for: tlParseDate(dateStr) ?? Date())
    let diffDays = cal.dateComponents([.day], from: today, to: target).day ?? 0
    let accent: UIColor = x.s("color", "red") == "black" ? .black : .tlRed
    let note = x.s("note").tlTrim
    let label = diffDays > 0 ? "还有" : (diffDays < 0 ? "已经" : "就是")
    let numStr = diffDays == 0 ? "今天" : String(abs(diffDays))
    let unitStr = diffDays == 0 ? "" : "DAYS"
    let isLand = x.isLand
    let inv = x.invert

    c.fillColor = .white
    c.fillRect(0, 0, W, H)

    if !isLand {
        c.fillColor = accent
        c.fillRect(0, 0, W, 52)
        c.fillColor = .white
        c.font = c.pixel(12)
        c.drawWrappedText(title, W / 2, 30, W - 14, 16, 2, .center)

        c.fillColor = .black
        c.font = c.pixel(12)
        c.textAlign = .center
        c.fillText(label, W / 2, 82)

        c.fillColor = accent
        c.font = diffDays == 0 ? c.pixel(24) : (numStr.count >= 4 ? c.pixel(48) : c.pixel(60))
        c.fillText(numStr, W / 2, 148)

        if !unitStr.isEmpty {
            c.fillColor = .black
            c.font = c.pixel(12)
            c.fillText(unitStr, W / 2, 172)
        }

        c.fillColor = .black
        c.fillRect(16, 186, W - 32, 2)
        c.font = c.pixel(12)
        c.fillText(dateStr, W / 2, 208)
        c.drawWrappedText(note, W / 2, 228, W - 16, 15, 2, .center)
    } else {
        c.fillColor = accent
        c.fillRect(0, 0, W, 34)
        c.fillColor = .white
        c.font = c.pixel(12)
        c.textAlign = .left
        c.fillText(title, 12, 22)
        c.textAlign = .right
        c.font = c.pixel(12)
        c.fillText(dateStr, W - 12, 22)

        c.fillColor = .black
        c.textAlign = .left
        c.font = c.pixel(12)
        c.fillText(label, 14, 68)

        c.fillColor = accent
        c.font = diffDays == 0 ? c.pixel(24) : c.pixel(48)
        c.textAlign = .center
        c.fillText(numStr, W / 2 + 6, 88)

        if !unitStr.isEmpty {
            c.fillColor = .black
            c.textAlign = .right
            c.font = c.pixel(12)
            c.fillText(unitStr, W - 14, 86)
        }

        c.fillColor = .black
        c.font = c.pixel(12)
        c.textAlign = .center
        c.fillText(note, W / 2, 112)
    }
    c.finalize(invert: inv)
}

// MARK: - 工位桌牌

private func tlRenderMemo(_ x: TLSContext) {
    let c = x.c
    let W = x.W
    let H = x.H
    let tag = x.s("tag").tlOr("NOTE")
    let title = x.s("title").tlTrim
    let body = x.s("body")
    let accent: UIColor = x.s("color", "red") == "black" ? .black : .tlRed
    let isLand = x.isLand

    c.fillColor = .white
    c.fillRect(0, 0, W, H)

    let barH: CGFloat = isLand ? 32 : 40
    c.fillColor = accent
    c.fillRect(0, 0, W, barH)
    c.fillColor = .white
    c.font = c.pixel(12)
    c.textAlign = .left
    c.fillText(tag, 10, barH - 11)

    var y: CGFloat = barH + 26
    if !title.isEmpty {
        c.fillColor = .black
        c.font = isLand ? c.pixel(24) : c.pixel(20)
        c.textAlign = .left
        let used = c.drawWrappedText(title, 10, y, W - 20, 26, 2, .left)
        y += CGFloat(used) * 26 - 6
        c.fillColor = accent
        c.fillRect(10, y, W - 20, 2)
        y += 18
    }

    let lines = body.components(separatedBy: "\n")
    c.font = c.pixel(12)
    for rawLine in lines {
        if y > H - 6 { break }
        let l = rawLine.tlTrim
        if l.hasPrefix("[x]") || l.hasPrefix("[X]") || l.hasPrefix("[ ]") {
            let chars = Array(l)
            let checked = chars.count > 1 && chars[1] != " "
            c.strokeColor = .black
            c.lineWidth = 2
            c.strokeRect(10, y - 11, 12, 12)
            if checked {
                c.fillColor = accent
                c.fillRect(13, y - 8, 6, 6)
            }
            c.fillColor = .black
            c.textAlign = .left
            let text = String(l.dropFirst(3)).tlTrim
            c.fillText(text, 28, y)
            y += 20
        } else {
            c.fillColor = .black
            let n = c.drawWrappedText(l, 10, y, W - 20, 18, 4, .left)
            y += CGFloat(max(1, n)) * 18 + 2
        }
    }
    c.finalize(invert: x.invert)
}

// MARK: - 习惯打卡

private func tlDrawPixelCheck(_ c: TLSCanvas, _ cx: CGFloat, _ cy: CGFloat) {
    let ox = (cx - 4).rounded()
    let oy = (cy - 3).rounded()
    let pts: [(CGFloat, CGFloat)] = [
        (0, 3), (0, 4),
        (1, 4), (1, 5),
        (2, 5), (2, 6),
        (3, 4), (3, 5),
        (4, 3), (4, 4),
        (5, 2), (5, 3),
        (6, 1), (6, 2),
        (7, 0), (7, 1),
        (8, 0)
    ]
    for (dx, dy) in pts {
        c.fillRect(ox + dx, oy + dy, 1, 1)
    }
}

private func tlRenderHabit(_ x: TLSContext) {
    let c = x.c
    let W = x.W
    let H = x.H
    let title = x.s("title").tlOr("每日打卡")
    var bits = x.s("days", "0000000")
    while bits.count < 7 { bits += "0" }
    let bitArr = Array(bits)
    let doneCount = bitArr.filter { $0 == "1" }.count
    let streak = x.s("streak").tlTrim.isEmpty ? "本周 \(doneCount)/7" : x.s("streak").tlTrim
    let note = x.s("note").tlTrim
    let accent = tlAccent(x.s("theme"))
    let labels = ["一", "二", "三", "四", "五", "六", "日"]
    let isLand = x.isLand

    c.fillColor = .white
    c.fillRect(0, 0, W, H)

    if isLand {
        c.fillColor = accent
        c.fillRect(0, 0, W, 30)
        c.fillColor = .white
        c.textAlign = .left
        c.fitFontSize(title, W - 76, 20, 10)
        c.fillText(title, 10, 21)
        c.font = c.pixel(12)
        c.textAlign = .right
        c.fillText("\(doneCount)/7", W - 10, 20)

        let boxW: CGFloat = 28
        let gap: CGFloat = 5
        let startX = ((W - (7 * boxW + 6 * gap)) / 2).rounded()
        let y: CGFloat = 44
        for i in 0..<7 {
            let bx = startX + CGFloat(i) * (boxW + gap)
            let checked = bitArr[i] == "1"
            c.fillColor = checked ? accent : .white
            c.fillRect(bx, y, boxW, 38)
            c.strokeColor = .black
            c.lineWidth = 2
            c.strokeRect(bx, y, boxW, 38)

            c.fillColor = checked ? .white : .black
            c.font = c.pixel(12)
            c.textAlign = .center
            c.fillText(labels[i], bx + boxW / 2, y + 16)
            if checked {
                tlDrawPixelCheck(c, bx + boxW / 2, y + 28)
            } else {
                c.fillRect((bx + boxW / 2 - 1).rounded(), y + 27, 2, 2)
            }
        }

        c.fillColor = .black
        c.font = c.pixel(12)
        c.textAlign = .left
        c.fillText(streak, 10, 106)
        if !note.isEmpty {
            c.textAlign = .right
            c.fitFontSize(note, W - 110, 12, 10)
            c.fillText(note, W - 10, 106)
        }
    } else {
        c.fillColor = accent
        c.fillRect(0, 0, W, 46)
        c.fillColor = .white
        c.font = c.pixel(12)
        c.drawWrappedText(title, W / 2, 22, W - 14, 17, 2, .center)

        c.fillColor = .black
        c.font = c.pixel(24)
        c.textAlign = .center
        c.fillText("\(doneCount) / 7", W / 2, 78)

        for i in 0..<7 {
            let col = i < 4 ? i : i - 4
            let row = i < 4 ? 0 : 1
            let countInRow = row == 0 ? 4 : 3
            let bw: CGFloat = 24
            let g: CGFloat = 5
            let rx = ((W - (CGFloat(countInRow) * bw + CGFloat(countInRow - 1) * g)) / 2).rounded() + CGFloat(col) * (bw + g)
            let ry = 94 + CGFloat(row) * 42
            let checked = bitArr[i] == "1"
            c.fillColor = checked ? accent : .white
            c.fillRect(rx, ry, bw, 34)
            c.strokeColor = .black
            c.lineWidth = 2
            c.strokeRect(rx, ry, bw, 34)
            c.fillColor = checked ? .white : .black
            c.font = c.pixel(12)
            c.fillText(labels[i], rx + bw / 2, ry + 14)
            if checked {
                tlDrawPixelCheck(c, rx + bw / 2, ry + 25)
            } else {
                c.fillRect((rx + bw / 2 - 1).rounded(), ry + 24, 2, 2)
            }
        }

        c.fillColor = accent
        c.fillRect(14, 186, W - 28, 2)
        c.fillColor = .black
        c.font = c.pixel(12)
        c.fillText(streak, W / 2, 208)
        c.drawWrappedText(note, W / 2, 228, W - 14, 15, 2, .center)
    }
    c.finalize(invert: x.invert)
}

// MARK: - 注册

let TLSR8250DeskTemplates: [TLTemplate] = [
    TLTemplate(
        id: "cal",
        category: "desk",
        icon: "calendar",
        title: "三色撕历",
        desc: "桌面日历与每日格言",
        defaultOrientation: .portrait,
        defaultText: [
            "date": tlTodayStr(),
            "theme": "redTop",
            "sub": "",
            "quote": "Stay hungry, stay foolish."
        ],
        presets: [
            TLPreset(label: "设为今天", text: ["date": tlTodayStr()])
        ],
        fields: [
            TLField(key: "date", label: "选择日期", kind: .date),
            TLField(key: "theme", label: "版式主题", kind: .select([
                TLSOption(value: "redTop", label: "红顶撕历（推荐）"),
                TLSOption(value: "blackTop", label: "黑顶极简"),
                TLSOption(value: "frame", label: "白底双框")
            ])),
            TLField(key: "sub", label: "副标题 / 农历 / 节气（留空显示英文月）", kind: .text, placeholder: "例如：小雪 · 宜写代码"),
            TLField(key: "quote", label: "底部格言 / 今日提醒", kind: .text, placeholder: "Stay hungry, stay foolish.")
        ],
        render: tlRenderCal
    ),
    TLTemplate(
        id: "cd",
        category: "desk",
        icon: "hourglass",
        title: "倒数日",
        desc: "纪念日与目标日提醒",
        defaultOrientation: .portrait,
        defaultText: [
            "title": "距离周末",
            "date": tlNextSaturdayStr(),
            "color": "red",
            "note": "每一天都值得期待"
        ],
        fields: [
            TLField(key: "title", label: "事件名称", kind: .text, placeholder: "距离周末"),
            TLField(key: "date", label: "目标日期", kind: .date),
            TLField(key: "color", label: "强调色", kind: .select([
                TLSOption(value: "red", label: "经典红"),
                TLSOption(value: "black", label: "极简黑")
            ])),
            TLField(key: "note", label: "底部备注", kind: .text, placeholder: "每一天都值得期待")
        ],
        render: tlRenderCountdown
    ),
    TLTemplate(
        id: "memo",
        category: "desk",
        icon: "list.bullet.rectangle",
        title: "工位桌牌",
        desc: "专注状态与待办清单",
        defaultOrientation: .landscape,
        defaultText: [
            "tag": "FOCUS",
            "color": "red",
            "title": "专注编码中",
            "body": "请勿打扰 · 有事请留言"
        ],
        presets: [
            TLPreset(label: "专注中", text: ["tag": "FOCUS", "color": "red", "title": "专注编码中", "body": "请勿打扰 · 有事请留言"]),
            TLPreset(label: "会议中", text: ["tag": "MEETING", "color": "red", "title": "正在会议中", "body": "预计 30 分钟后结束"]),
            TLPreset(label: "马上回来", text: ["tag": "AWAY", "color": "black", "title": "马上回来", "body": "去接杯咖啡\n有急事请发消息"]),
            TLPreset(label: "请勿打扰", text: ["tag": "DND", "color": "red", "title": "请勿打扰", "body": "深度工作时间"]),
            TLPreset(label: "待办清单", text: ["tag": "TODO", "color": "black", "title": "今日待办", "body": "[x] 刷入三色固件\n[ ] 测试蓝牙刷图\n[ ] 喝够 8 杯水"])
        ],
        fields: [
            TLField(key: "tag", label: "顶部标签", kind: .text, placeholder: "STATUS"),
            TLField(key: "color", label: "主题色", kind: .select([
                TLSOption(value: "red", label: "红底白字"),
                TLSOption(value: "black", label: "黑底白字")
            ])),
            TLField(key: "title", label: "主标题", kind: .text, placeholder: "专注编码中"),
            TLField(key: "body", label: "正文 / 待办（支持 [x] / [ ] 勾选框）", kind: .textarea)
        ],
        render: tlRenderMemo
    ),
    TLTemplate(
        id: "habit",
        category: "desk",
        icon: "checkmark.square.fill",
        title: "习惯打卡",
        desc: "周打卡格子 · 周期记录",
        defaultOrientation: .landscape,
        defaultText: [
            "title": "每日运动 30 分钟",
            "days": "1110100",
            "streak": "已坚持 12 天",
            "note": "上次更新：" + tlTodayStr(),
            "theme": "redTop"
        ],
        presets: [
            TLPreset(label: "运动打卡", text: ["title": "每日运动 30 分钟", "streak": "本周目标 5 天", "note": "保持节奏，贵在坚持"]),
            TLPreset(label: "绿植浇水", text: ["title": "阳台多肉浇水记录", "streak": "每 7 天一次", "note": "上次浇水：" + tlTodayStr()]),
            TLPreset(label: "更换滤芯", text: ["title": "饮水机滤芯更换", "streak": "周期 90 天", "note": "上次更换：" + tlTodayStr()])
        ],
        fields: [
            TLField(key: "title", label: "习惯 / 事项名称", kind: .text, placeholder: "每日运动 30 分钟"),
            TLField(key: "days", label: "本周打卡（点击切换一~日）", kind: .weekdays),
            TLField(key: "streak", label: "进度 / 周期说明", kind: .text, placeholder: "已坚持 12 天"),
            TLField(key: "note", label: "底部备注 / 上次日期", kind: .text, placeholder: "上次更新：..."),
            TLField(key: "theme", label: "强调色", kind: .select([
                TLSOption(value: "redTop", label: "活力红"),
                TLSOption(value: "blackTop", label: "极简黑")
            ]))
        ],
        render: tlRenderHabit
    )
]