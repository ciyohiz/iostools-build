import SwiftUI

// MARK: - 8250价签 模板编辑器

struct TLSR8250EditorView: View {
    let template: TLTemplate
    @ObservedObject var client: TLSR8250Client
    @ObservedObject var store: TLSR8250Store

    @Environment(\.dismiss) private var dismiss

    @State private var text: [String: String]
    @State private var flags: [String: Bool]
    @State private var orientation: TLSROrientation
    @State private var invert: Bool
    @State private var strokes: [TLSStroke] = []
    @State private var photo: UIImage?
    @State private var previewImage: UIImage?
    @State private var payload = Data()
    @State private var brushColor = "#000000"
    @State private var brushSize: Double = 3
    @State private var currentStroke: TLSStroke?
    @State private var photoDragBase: CGPoint?
    @State private var photoPos: CGPoint
    @State private var showPhotoPicker = false
    @State private var showQRPicker = false
    @State private var showSaveAlert = false
    @State private var schemeName = ""
    @State private var shareImage: UIImage?
    @State private var shareVisible = false
    @State private var didLoad = false

    init(template: TLTemplate, client: TLSR8250Client, store: TLSR8250Store) {
        self.template = template
        _client = ObservedObject(wrappedValue: client)
        _store = ObservedObject(wrappedValue: store)
        let saved = store.states[template.id]
        let t = saved?.text ?? template.defaultText
        let f = saved?.flags ?? template.defaultFlags
        _text = State(initialValue: t)
        _flags = State(initialValue: f)
        let savedOri = saved?.orientation.flatMap { TLSROrientation(rawValue: $0) } ?? template.defaultOrientation
        _orientation = State(initialValue: savedOri)
        _invert = State(initialValue: saved?.invert ?? false)
        let px = Double(t["posX"] ?? "") ?? 0.0
        let py = Double(t["posY"] ?? "") ?? 0.0
        _photoPos = State(initialValue: CGPoint(x: px, y: py))
    }

    /// 逻辑画布与 webapp 一致：竖屏 122×250，横屏 250×122（硬件 128×250，竖屏右侧 6 列留白）
    private var W: CGFloat { orientation == .portrait ? 122 : 250 }
    private var H: CGFloat { orientation == .portrait ? 250 : 122 }

    private var previewWidth: CGFloat {
        let screenW = UIScreen.main.bounds.width
        if orientation == .portrait {
            return min(max(110, screenW - 230), 148)
        }
        return screenW - 76
    }
    private var previewHeight: CGFloat {
        (previewWidth * H / W).rounded()
    }

    private var hasFields: Bool {
        !template.fields.isEmpty || template.qrDecodeField != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(spacing: 14) {
                    previewCard
                    pushButton
                    TLSR8250ConnectionCard(client: client)
                    if !template.presets.isEmpty {
                        presetRow
                    }
                    if template.isDraw {
                        drawTools
                    }
                    if template.isPhoto {
                        photoTools
                    }
                    resetRow
                    if hasFields {
                        fieldsCard
                    }
                    savedSchemesSection
                    aboutCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 120)
            }
        }
        .background(Theme.page.ignoresSafeArea())
        .sheet(isPresented: $showPhotoPicker) {
            MoInkPhotoPicker(onPick: { img in
                showPhotoPicker = false
                let norm = tlNormalizeImage(img)
                DispatchQueue.main.async {
                    photo = norm
                    client.setToast("已载入照片，可在预览框中拖动调整位置", false)
                }
            }, onCancel: {
                showPhotoPicker = false
            })
        }
        .sheet(isPresented: $showQRPicker) {
            MoInkPhotoPicker(onPick: { img in
                showQRPicker = false
                let norm = tlNormalizeImage(img)
                DispatchQueue.main.async {
                    if let code = TLSCanvas.decodeQR(uiImage: norm) {
                        if let key = template.qrDecodeField {
                            text[key] = code
                        } else {
                            text["content"] = code
                        }
                        client.setToast("已识别二维码内容并重新生成高清矢量码", false)
                    } else {
                        client.setToast("未识别到标准二维码（小程序码、模糊或倾斜过大可能识别失败）", true)
                    }
                }
            }, onCancel: {
                showQRPicker = false
            })
        }
        .sheet(isPresented: $shareVisible) {
            ShareSheet(items: [shareImage as Any])
        }
        .alert("保存为我的方案", isPresented: $showSaveAlert) {
            TextField("方案名称", text: $schemeName)
            Button("保存") { saveCurrentScheme() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("保存后可在「我的方案」中一键恢复这套模板的设置。")
        }
        .onAppear {
            if !didLoad {
                didLoad = true
                render()
            }
            if template.isPhoto && photo == nil {
                showPhotoPicker = true
            }
        }
        .onChange(of: text) { _ in
            render()
            persist()
        }
        .onChange(of: flags) { _ in
            render()
            persist()
        }
        .onChange(of: orientation) { _ in
            render()
            persist()
        }
        .onChange(of: invert) { _ in
            render()
            persist()
        }
        .onChange(of: photo) { _ in
            render()
        }
        .onChange(of: strokes) { _ in
            render()
        }
    }

    // MARK: 顶部栏

    private var topBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    dismiss()
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left")
                        Text("模板")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Theme.accent)
                    .padding(.vertical, 6)
                    .padding(.trailing, 6)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
                Text(template.title)
                    .font(.system(size: 16, weight: .bold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 5) {
                    Circle()
                        .fill(client.isConnected ? Color.green : Color.gray.opacity(0.6))
                        .frame(width: 7, height: 7)
                    Text(client.isConnected ? "已连接" : "未连接")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .frame(width: 62, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 8)
            Divider().opacity(0.4)
        }
        .background(Theme.page)
    }

    // MARK: 预览

    private var previewCard: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(white: 0.86))
                    .frame(width: previewWidth, height: previewHeight)
                if let img = previewImage {
                    Image(uiImage: img)
                        .resizable()
                        .interpolation(.none)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: previewWidth, height: previewHeight)
                        .clipped()
                } else {
                    ProgressView()
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.black.opacity(0.25), lineWidth: 1))
            .overlay(pushOverlay)
            .contentShape(Rectangle())
            .gesture(previewGesture)
            .shadow(color: .black.opacity(0.18), radius: 8, x: 0, y: 4)
            .padding(.top, 4)

            HStack(alignment: .top, spacing: 8) {
                Text(template.desc)
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(Int(W))×\(Int(H))")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            HStack(spacing: 8) {
                Button {
                    invert.toggle()
                } label: {
                    Label("反色", systemImage: "circle.lefthalf.filled")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(invert ? Theme.accent : .primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10).fill(invert ? Theme.accent.opacity(0.18) : Theme.page.opacity(0.6)))
                }
                .buttonStyle(.plain)

                Button {
                    if let img = previewImage {
                        shareImage = tlUpscaleNearest(img, scale: 4) ?? img
                        shareVisible = true
                    }
                } label: {
                    Label("保存 PNG", systemImage: "square.and.arrow.up")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.page.opacity(0.6)))
                }
                .buttonStyle(.plain)
                .disabled(previewImage == nil)

                Button {
                    orientation = orientation == .portrait ? .landscape : .portrait
                } label: {
                    Label(orientation == .portrait ? "转横屏" : "转竖屏", systemImage: "rotate.right")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.page.opacity(0.6)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    @ViewBuilder
    private var pushOverlay: some View {
        if client.uploading {
            VStack(spacing: 8) {
                ProgressView(value: Double(client.progress), total: 100)
                    .tint(Theme.accent)
                Text(client.progressText)
                    .font(.system(size: 11.5, weight: .semibold))
                    .multilineTextAlignment(.center)
            }
            .padding(12)
            .frame(width: min(previewWidth - 20, 210))
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.card.opacity(0.96)))
            .shadow(radius: 6)
        }
    }

    private var previewGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let size = CGSize(width: previewWidth, height: previewHeight)
                if template.isDraw {
                    let p = normalized(value.location, in: size)
                    guard var s = currentStroke else {
                        currentStroke = TLSStroke(color: brushColor, size: brushSize, points: [p])
                        strokes.append(TLSStroke(color: brushColor, size: brushSize, points: [p]))
                        return
                    }
                    guard let last = s.points.last else {
                        s.points = [p]
                        currentStroke = s
                        return
                    }
                    let dx = (p.x - last.x) * W
                    let dy = (p.y - last.y) * H
                    if dx * dx + dy * dy >= 0.006 * 0.006 + 0.0000001 {
                        s.points.append(p)
                        currentStroke = s
                        strokes.append(TLSStroke(color: s.color, size: s.size, points: s.points))
                    }
                } else if template.isPhoto && photo != nil {
                    if photoDragBase == nil { photoDragBase = photoPos }
                    guard let base = photoDragBase else { return }
                    let nx = clamp100(base.x + value.translation.width / max(1, size.width) * 200.0)
                    let ny = clamp100(base.y + value.translation.height / max(1, size.height) * 200.0)
                    let pt = CGPoint(x: nx.rounded(), y: ny.rounded())
                    if photoPos != pt {
                        photoPos = pt
                        text["posX"] = String(format: "%.0f", Double(pt.x))
                        text["posY"] = String(format: "%.0f", Double(pt.y))
                    }
                }
            }
            .onEnded { _ in
                currentStroke = nil
                photoDragBase = nil
            }
    }

    private func normalized(_ loc: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: clamp01(loc.x / max(1, size.width)), y: clamp01(loc.y / max(1, size.height)))
    }

    private func clamp01(_ v: CGFloat) -> CGFloat {
        min(1, max(0, v))
    }

    private func clamp100(_ v: CGFloat) -> CGFloat {
        min(100, max(-100, v))
    }

    // MARK: 推送

    private var pushButton: some View {
        VStack(spacing: 8) {
            Button {
                client.push(payload: payload)
            } label: {
                HStack(spacing: 8) {
                    if client.uploading || client.connecting {
                        ProgressView().scaleEffect(0.85).tint(.white)
                    } else {
                        Image(systemName: "arrow.up.circle.fill")
                    }
                    Text(client.uploading ? client.progressText : (client.isConnected ? "推送到墨水屏" : "连接并推送到墨水屏"))
                        .font(.system(size: 15, weight: .bold))
                        .lineLimit(1)
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill((client.uploading || client.otaRunning) ? Color.gray : Theme.accent))
            }
            .buttonStyle(.plain)
            .disabled(payload.isEmpty || client.uploading || client.otaRunning || client.connecting)

            if client.uploading {
                ProgressView(value: Double(client.progress), total: 100)
                    .tint(Theme.accent)
            }
            if let toast = client.toast {
                Text(toast)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(client.toastIsError ? Theme.danger : Theme.accent)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: 预设

    private var presetRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(template.presets.indices, id: \.self) { i in
                    let p = template.presets[i]
                    Button {
                        applyPreset(p)
                    } label: {
                        Text(p.label)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(Theme.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(Theme.accent.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 1)
        }
    }

    private func applyPreset(_ p: TLPreset) {
        for (k, v) in p.text { text[k] = v }
        for (k, v) in p.flags { flags[k] = v }
        if template.id == "cal" && p.label.contains("今天") {
            text["date"] = tlTodayStr()
        }
        if template.id == "cd" && p.label.contains("下周六") {
            text["date"] = tlNextSaturdayStr()
        }
    }

    // MARK: 涂鸦工具

    private var drawTools: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(["#000000", "#FF0000", "#FFFFFF"], id: \.self) { hex in
                    Button {
                        brushColor = hex
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(hex == "#000000" ? Color.black : (hex == "#FF0000" ? Color.red : Color.white))
                                .frame(width: 12, height: 12)
                                .overlay(Circle().stroke(Color.gray.opacity(0.55), lineWidth: 0.6))
                            Text(hex == "#000000" ? "黑笔" : (hex == "#FF0000" ? "红笔" : "白笔"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.primary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 9).fill(brushColor == hex ? Theme.accent.opacity(0.20) : Theme.page.opacity(0.6)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                Button {
                    if !strokes.isEmpty {
                        strokes.removeLast()
                        render()
                    }
                } label: {
                    Label("撤销", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(strokes.isEmpty ? .secondary : .primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Theme.page.opacity(0.6)))
                }
                .buttonStyle(.plain)
                .disabled(strokes.isEmpty)
            }

            HStack(spacing: 8) {
                Text("画笔粗细").font(.system(size: 12)).foregroundColor(.secondary)
                Slider(value: $brushSize, in: 1...10, step: 1)
                Text("\(Int(brushSize)) px")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(.secondary)
                    .frame(width: 46, alignment: .trailing)
            }

            Text("直接在上方墨水屏预览框里用手指涂鸦；白笔相当于橡皮。三色屏支持黑、白、红三种颜色。")
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    // MARK: 照片工具

    private var photoTools: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    showPhotoPicker = true
                } label: {
                    Label(photo == nil ? "从相册选择照片" : "更换照片", systemImage: "photo.on.rectangle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Theme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent.opacity(0.12)))
                }
                .buttonStyle(.plain)
                if photo != nil {
                    Button {
                        photo = nil
                    } label: {
                        Text("移除")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.danger)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.danger.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("照片会自动压缩并抖动量化为黑 / 白 / 红三色；在预览框内拖动可调整取景位置。")
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    // MARK: 重置行

    private var resetRow: some View {
        HStack(spacing: 8) {
            if template.isPhoto && photo != nil {
                Button {
                    text["posX"] = "0"
                    text["posY"] = "0"
                    photoPos = CGPoint(x: 0, y: 0)
                } label: {
                    Label("图片居中", systemImage: "scope")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.page.opacity(0.6)))
                }
                .buttonStyle(.plain)
            }
            Button {
                resetAll()
            } label: {
                Label(resetTitle, systemImage: "arrow.counterclockwise")
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.page.opacity(0.6)))
            }
            .buttonStyle(.plain)
        }
    }

    private var resetTitle: String {
        if template.isDraw { return "清空画布" }
        if template.isPhoto { return "恢复默认位置" }
        return "恢复默认内容"
    }

    private func resetAll() {
        text = template.defaultText
        flags = template.defaultFlags
        if template.isDraw { strokes = [] }
        photoPos = CGPoint(x: 0, y: 0)
        store.save()
        client.setToast("已\(resetTitle)", false)
    }

    // MARK: 表单

    private func strBinding(_ key: String) -> Binding<String> {
        Binding<String>(
            get: { text[key] ?? "" },
            set: { text[key] = $0 }
        )
    }

    private func boolBinding(_ key: String) -> Binding<Bool> {
        Binding<Bool>(
            get: { flags[key] ?? false },
            set: { flags[key] = $0 }
        )
    }

    private func dateBinding(_ key: String) -> Binding<Date> {
        Binding<Date>(
            get: { tlParseDate(text[key] ?? "") ?? Date() },
            set: { text[key] = tlDateString($0) }
        )
    }

    private func rangeBinding(_ key: String, min mn: Double, max mx: Double, step: Double) -> Binding<Double> {
        Binding<Double>(
            get: {
                let v = Double(text[key] ?? "") ?? mn
                return min(mx, max(mn, v))
            },
            set: { newValue in
                text[key] = formatRange(newValue, step: step)
            }
        )
    }

    private func formatRange(_ value: Double, step: Double) -> String {
        if step >= 1 { return String(Int(value.rounded())) }
        let decimals = step >= 0.1 ? 1 : 2
        return String(format: "%.\(decimals)f", value)
    }

    private var fieldsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("内容设置").font(.system(size: 14, weight: .bold))

            if template.qrDecodeField != nil {
                Button {
                    showQRPicker = true
                } label: {
                    Label("从相册识别二维码内容", systemImage: "qrcode.viewfinder")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Theme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }

            ForEach(template.fields, id: \.key) { f in
                fieldView(f)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    @ViewBuilder
    private func fieldView(_ f: TLField) -> some View {
        switch f.kind {
        case .text:
            VStack(alignment: .leading, spacing: 5) {
                Text(f.label).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                TextField(f.placeholder, text: strBinding(f.key))
                    .font(.system(size: 14))
                    .disableAutocorrection(true)
                    .autocapitalization(.none)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.page.opacity(0.65)))
            }
        case .textarea:
            VStack(alignment: .leading, spacing: 5) {
                Text(f.label).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                TextEditor(text: strBinding(f.key))
                    .font(.system(size: 14))
                    .disableAutocorrection(true)
                    .autocapitalization(.none)
                    .frame(height: 88)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.page.opacity(0.65)))
            }
        case .date:
            VStack(alignment: .leading, spacing: 5) {
                Text(f.label).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                DatePicker("选择日期", selection: dateBinding(f.key), displayedComponents: [.date])
                    .labelsHidden()
                    .datePickerStyle(.compact)
            }
        case .select(let options):
            VStack(alignment: .leading, spacing: 5) {
                Text(f.label).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                Picker(f.label, selection: strBinding(f.key)) {
                    ForEach(options, id: \.value) { opt in
                        Text(opt.label).tag(opt.value)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.page.opacity(0.65)))
            }
        case .checkbox:
            Toggle(isOn: boolBinding(f.key)) {
                Text(f.label).font(.system(size: 13))
            }
        case .range(let mn, let mx, let step):
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(f.label).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                    Spacer()
                    if let fmt = f.fmt {
                        Text(fmt(text[f.key] ?? "")).font(.system(size: 12)).foregroundColor(.secondary)
                    } else {
                        Text(text[f.key] ?? "").font(.system(size: 12)).foregroundColor(.secondary)
                    }
                }
                Slider(value: rangeBinding(f.key, min: mn, max: mx, step: step), in: mn...mx, step: step)
            }
        case .weekdays:
            weekdaysView(f)
        }
    }

    private func weekdaysView(_ f: TLField) -> some View {
        let bits = paddedBits(text[f.key] ?? "0000000")
        let names = ["一", "二", "三", "四", "五", "六", "日"]
        return VStack(alignment: .leading, spacing: 6) {
            Text(f.label).font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
            HStack(spacing: 6) {
                ForEach(0..<7, id: \.self) { idx in
                    let on = bits[idx] == "1"
                    Button {
                        var arr = bits
                        arr[idx] = on ? "0" : "1"
                        text[f.key] = String(arr)
                    } label: {
                        Text(names[idx])
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(on ? .white : .secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 9).fill(on ? Theme.accent : Theme.page.opacity(0.6)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func paddedBits(_ s: String) -> [Character] {
        var arr = Array(s.prefix(7))
        while arr.count < 7 { arr.append("0") }
        return arr
    }

    // MARK: 我的方案（当前模板）

    private var savedSchemesSection: some View {
        let list = store.schemes.filter { $0.templateId == template.id }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("我的方案").font(.system(size: 14, weight: .bold))
                Spacer()
                Button {
                    schemeName = "\(template.title) \(currentDateShort())"
                    showSaveAlert = true
                } label: {
                    Label("保存当前方案", systemImage: "square.and.arrow.down")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Theme.accent)
                }
                .buttonStyle(.plain)
            }
            if list.isEmpty {
                Text("保存后可一键恢复这套模板的文字、选项、方向与反色设置。")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(list) { sc in
                    HStack(spacing: 8) {
                        Button {
                            loadScheme(sc)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(sc.name)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                Text("\(sc.orientation == TLSROrientation.portrait.rawValue ? "竖屏" : "横屏")\(sc.invert ? " · 反色" : "")")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button {
                            store.deleteScheme(id: sc.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                                .padding(6)
                        }
                        .buttonStyle(.plain)
                    }
                    if sc.id != list.last?.id {
                        Divider().opacity(0.4)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.card))
    }

    private func currentDateShort() -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: Date())
    }

    private func saveCurrentScheme() {
        let name = schemeName.tlTrim
        guard !name.isEmpty else { return }
        store.addScheme(templateId: template.id, name: name, text: text, flags: flags,
                        orientation: orientation.rawValue, invert: invert)
        client.setToast("已保存方案「\(name)」", false)
    }

    private func loadScheme(_ sc: TLSavedScheme) {
        if template.isDraw { strokes = [] }
        text = sc.text
        flags = sc.flags
        orientation = TLSROrientation(rawValue: sc.orientation) ?? template.defaultOrientation
        invert = sc.invert
        photoPos = CGPoint(x: Double(text["posX"] ?? "") ?? 0, y: Double(text["posY"] ?? "") ?? 0)
        client.setToast("已载入方案「\(sc.name)」", false)
    }

    // MARK: 关于

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("模板 ID：\(template.id) · 分类：\(template.category == "life" ? "生活实用" : (template.category == "desk" ? "桌面效率" : "创意与工具"))")
                .font(.system(size: 11)).foregroundColor(.secondary)
            Text("推送后进度与结果提示显示在预览框与上方按钮下方；若长时间无响应会自动重试握手，仍失败请检查价签电量与距离。")
                .font(.system(size: 11)).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("移植自 hungtcs/aesl0213c-tlsr8250 webapp 控制台 · InkCard 固件 v1.0 协议")
                .font(.system(size: 11)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    // MARK: 渲染与持久化

    private func render() {
        let canvas = TLSCanvas(width: Int(W), height: Int(H))
        let ctx = TLSContext(c: canvas, W: W, H: H, v: text, b: flags, strokes: strokes, photo: photo, invert: invert)
        template.render(ctx)
        previewImage = canvas.makeImage()
        payload = canvas.hardwarePayload(portrait: orientation == .portrait, flip180: store.flip180)
    }

    private func persist() {
        store.updateState(templateId: template.id, text: text, flags: flags,
                          orientation: orientation.rawValue, invert: invert)
    }
}