import SwiftUI
import PhotosUI

struct MoInkEditorView: View {
    @EnvironmentObject var store: MoInkStore
    @StateObject private var model = MoInkEditorModel()
    @State private var showPicker = false
    @State private var panStart: CGSize?
    @State private var pinchStart: CGFloat?
    @GestureState private var canvasDragging = false
    @GestureState private var canvasPinching = false
    @State private var showTonePanel = false
    @State private var showStylePanel = false

    private var panelWidth: CGFloat {
        min(340, UIScreen.main.bounds.width - 56)
    }

    private var canvasWidth: CGFloat {
        // 预览框比卡片内宽再收窄一些，两边留白；仍保持 552×768 比例，
        // 裁剪框才能贴住画面。
        max(240, min(320, UIScreen.main.bounds.width - 92))
    }

    private var canvasHeight: CGFloat {
        canvasWidth * CGFloat(MoInkFrameGeometry.editorHeight) /
            CGFloat(MoInkFrameGeometry.editorWidth)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                canvasCard
                if !store.message.isEmpty || model.errorMessage != nil {
                    Text(model.errorMessage ?? store.message)
                        .font(.system(size: 12))
                        .foregroundColor(model.errorMessage != nil || store.lastError != nil
                                         ? .red : MoInkTheme.muted)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.horizontal, 4)
                }

                Divider()
                    .padding(.top, 2)

                MoInkGalleryView(embedded: true)
            }
            .padding(14)
        }
        .modifier(MoInkScrollLock(locked: canvasDragging || canvasPinching))
        .background(MoInkTheme.paper.edgesIgnoringSafeArea(.all))
        .navigationTitle("编辑")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPicker) {
            MoInkPhotoPicker(
                onPick: { image in
                    showPicker = false
                    model.setImage(image)
                },
                onCancel: { showPicker = false }
            )
        }
    }

    private var canvasCard: some View {
        VStack(spacing: 10) {
            GeometryReader { geo in
                let scale = geo.size.width / CGFloat(MoInkFrameGeometry.editorWidth)
                let cropRect = MoInkImageEngine.contentRect(
                    crop: model.crop,
                    freeRatio: model.cropRatio,
                    canvasWidth: geo.size.width,
                    canvasHeight: geo.size.height)
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(white: 0.97))

                    if let image = displayImage {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 40))
                                .foregroundColor(MoInkTheme.accent)
                            Text("选择一张照片")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(MoInkTheme.ink)
                            Text("照片会按 552×768 竖屏画布构图")
                                .font(.system(size: 11))
                                .foregroundColor(MoInkTheme.muted)
                        }
                    }

                    if model.source != nil, cropRect.width > 0, cropRect.height > 0 {
                        MoInkCropFrameOverlay(rect: cropRect, canvasSize: geo.size)
                            .allowsHitTesting(false)
                    }

                    if model.isProcessing {
                        VStack(spacing: 6) {
                            ProgressView()
                            Text("四色预览生成中")
                                .font(.system(size: 11))
                                .foregroundColor(MoInkTheme.muted)
                        }
                        .padding(10)
                        .background(MoInkTheme.card.opacity(0.92))
                        .cornerRadius(10)
                    }
                }
                .contentShape(Rectangle())
                .clipped()
                .cornerRadius(12)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(MoInkTheme.line, lineWidth: 1))
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0)
                        .updating($canvasDragging) { _, state, _ in
                            state = true
                        }
                        .onChanged { value in
                            guard model.source != nil, model.fill else { return }
                            if panStart == nil { panStart = model.offset }
                            let base = panStart ?? .zero
                            model.setOffset(CGSize(
                                width: base.width + value.translation.width / max(scale, 0.001),
                                // CoreGraphics 画布翻转后，视觉上的上下与 UIKit 手势相反。
                                height: base.height - value.translation.height / max(scale, 0.001)
                            ))
                        }
                        .onEnded { _ in panStart = nil }
                )
                .simultaneousGesture(
                    MagnificationGesture()
                        .updating($canvasPinching) { _, state, _ in
                            state = true
                        }
                        .onChanged { value in
                            guard model.source != nil else { return }
                            if pinchStart == nil { pinchStart = model.zoom }
                            model.setZoom((pinchStart ?? 1) * value)
                        }
                        .onEnded { _ in pinchStart = nil }
                )
            }
            .frame(width: canvasWidth, height: canvasHeight)

            HStack(spacing: 8) {
                Button {
                    showPicker = true
                } label: {
                    Label(model.source == nil ? "选择照片" : "换一张",
                          systemImage: "photo")
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MoInkSecondaryButtonStyle())

                Button {
                    model.resetTransform()
                } label: {
                    Label("重置构图", systemImage: "arrow.counterclockwise")
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MoInkSecondaryButtonStyle())
                .disabled(model.source == nil)

                Button {
                    upload(save: true)
                } label: {
                    Label("存入图库", systemImage: "square.and.arrow.down")
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MoInkSecondaryButtonStyle())
                .disabled(!canUpload || store.channel == .ble)
            }
            .frame(maxWidth: .infinity)

            toolButtons

            HStack(spacing: 8) {
                Button {
                    model.rotate(by: -1)
                } label: {
                    Label("左转 90°", systemImage: "rotate.left")
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .buttonStyle(MoInkSecondaryButtonStyle())
                .disabled(model.source == nil)

                Button {
                    model.renderPreview()
                } label: {
                    Label(model.isProcessing ? "生成中" : "预览",
                          systemImage: "eye")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MoInkPrimaryButtonStyle())
                .disabled(model.source == nil || model.isProcessing)
                .opacity(model.source == nil ? 0.45 : 1)

                Button {
                    upload(save: false)
                } label: {
                    Label("上屏", systemImage: "display")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MoInkPrimaryButtonStyle())
                .disabled(!canUpload)
            }
            .frame(maxWidth: .infinity)

            Text(model.status)
                .font(.system(size: 11))
                .foregroundColor(MoInkTheme.muted)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(store.channel == .ble
                 ? "当前是蓝牙通道：只支持上屏；存图库请切到 WiFi。先点「预览」生成四色。整帧 106 KB。"
                 : "当前是 WiFi 通道：先点「预览」生成四色，再上屏或存图库；上屏不占图库。")
                .font(.system(size: 11))
                .foregroundColor(MoInkTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(MoInkTheme.card)
        .cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(MoInkTheme.line, lineWidth: 1))
    }

    private var displayImage: UIImage? {
        if model.isProcessing {
            return model.liveImage ?? model.previewImage
        }
        return model.previewImage ?? model.liveImage
    }

    private var toolButtons: some View {
        HStack(spacing: 8) {
            Button {
                showTonePanel = true
            } label: {
                Label("影调", systemImage: "slider.horizontal.3")
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(MoInkSecondaryButtonStyle())
            .popover(isPresented: $showTonePanel,
                     attachmentAnchor: .rect(.bounds),
                     arrowEdge: .bottom) {
                tonePanel
                    .modifier(MoInkCompactPopover())
            }

            Button {
                showStylePanel = true
            } label: {
                Label("四色风格", systemImage: "circle.hexagongrid")
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(MoInkSecondaryButtonStyle())
            .popover(isPresented: $showStylePanel,
                     attachmentAnchor: .rect(.bounds),
                     arrowEdge: .bottom) {
                stylePanel
                    .modifier(MoInkCompactPopover())
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func toneSlider(_ title: String,
                            value: Binding<Double>,
                            range: ClosedRange<Double>,
                            display: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 12))
                .foregroundColor(MoInkTheme.muted)
                .frame(width: 42, alignment: .leading)
            Slider(value: value, in: range)
                .disabled(model.source == nil)
            Text(display)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(MoInkTheme.muted)
                .frame(width: 42, alignment: .trailing)
        }
    }

    private var tonePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("影调")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(MoInkTheme.ink)
                Spacer()
                Button("重置") {
                    model.resetTone()
                }
                .font(.system(size: 12))
                .foregroundColor(MoInkTheme.accent)
                .disabled(model.source == nil)
                Button {
                    showTonePanel = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 19))
                        .foregroundColor(MoInkTheme.muted)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Text("滤镜")
                    .font(.system(size: 12))
                    .foregroundColor(MoInkTheme.muted)
                Picker("滤镜", selection: Binding(
                    get: { model.filter },
                    set: { model.setFilter($0) }
                )) {
                    ForEach(MoInkFilter.allCases) { filter in
                        Text(filter.title).tag(filter)
                    }
                }
                .pickerStyle(MenuPickerStyle())
                .disabled(model.source == nil)
                Spacer()
                Text("先滤镜，再手动微调")
                    .font(.system(size: 10))
                    .foregroundColor(MoInkTheme.muted)
            }

            toneSlider("亮度", value: Binding(
                get: { model.brightness },
                set: { model.setBrightness($0) }
            ), range: -1...1, display: String(format: "%+.0f", model.brightness * 100))

            toneSlider("对比度", value: Binding(
                get: { model.contrast },
                set: { model.setContrast($0) }
            ), range: -1...1, display: String(format: "%+.0f", model.contrast * 100))

            toneSlider("饱和度", value: Binding(
                get: { model.saturation },
                set: { model.setSaturation($0) }
            ), range: -1...1, display: String(format: "%+.0f", model.saturation * 100))

            Text("影调在自动色阶之后应用，再进入四色量化和抖动；所有调整都会反映到上屏帧。")
                .font(.system(size: 11))
                .foregroundColor(MoInkTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: panelWidth)
    }

    private var stylePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("四色风格")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(MoInkTheme.ink)
                Spacer()
                Button {
                    showStylePanel = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 19))
                        .foregroundColor(MoInkTheme.muted)
                }
                .buttonStyle(.plain)
            }

            Picker("风格", selection: Binding(
                get: { model.style },
                set: { model.setStyle($0) }
            )) {
                ForEach(MoInkQuantStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }
            .pickerStyle(SegmentedPickerStyle())
            .disabled(model.source == nil)

            HStack {
                Text("抖动")
                    .font(.system(size: 12))
                    .foregroundColor(MoInkTheme.muted)
                Picker("抖动", selection: Binding(
                    get: { model.dither },
                    set: { model.setDither($0) }
                )) {
                    ForEach(MoInkDither.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(MenuPickerStyle())
                .disabled(model.source == nil)
                Spacer()
                if model.dither != .none {
                    Text("强度")
                        .font(.system(size: 11))
                        .foregroundColor(MoInkTheme.muted)
                    Slider(value: Binding(
                        get: { model.strength },
                        set: { model.setStrength($0) }
                    ), in: 0...1)
                    .frame(width: 100)
                    .disabled(model.source == nil)
                }
            }

            Text("自然暖调会先做与网页一致的分通道 γ=1.75、黄/红目标色和自动色阶；灰度只保留明暗。")
                .font(.system(size: 11))
                .foregroundColor(MoInkTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: panelWidth)
    }

    private var canUpload: Bool {
        model.frameData != nil && !model.isProcessing && !store.busy
    }

    private func upload(save: Bool) {
        guard let data = model.frameData else { return }
        if save && store.channel == .ble {
            return
        }
        store.uploadFrame(data, save: save, show: !save)
    }
}

// MARK: - 编辑区手势锁

/// iPhone 上默认会把 popover 折成 sheet；iOS 16.4 起强制保持浮动气泡。
private struct MoInkCompactPopover: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationCompactAdaptation(.popover)
        } else {
            content
        }
    }
}

/// 触摸画布时临时关掉外层 ScrollView，避免双指缩放/拖动画面时把整页带着滚。
/// `.scrollDisabled` 从 iOS 16 才有；iOS 15 仍靠画布的高优先级拖拽兜底。
private struct MoInkScrollLock: ViewModifier {
    let locked: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 16.0, *) {
            content.scrollDisabled(locked)
        } else {
            content
        }
    }
}

// MARK: - 裁剪框

private struct MoInkCropFrameOverlay: View {
    let rect: CGRect
    let canvasSize: CGSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            // 框外压暗，框内保持原样。
            Path { path in
                path.addRect(CGRect(origin: .zero, size: canvasSize))
                path.addRect(rect)
            }
            .fill(Color.black.opacity(0.30), style: FillStyle(eoFill: true))

            // 黑色描边垫底，白色细线在上，浅色和深色照片上都看得清。
            Path { path in
                path.addRect(rect)
            }
            .stroke(Color.black.opacity(0.55), lineWidth: 3)

            Path { path in
                path.addRect(rect)
            }
            .stroke(Color.white.opacity(0.95), lineWidth: 1.2)

            // 三分构图线。
            Path { path in
                for i in 1..<3 {
                    let x = rect.minX + rect.width * CGFloat(i) / 3
                    path.move(to: CGPoint(x: x, y: rect.minY))
                    path.addLine(to: CGPoint(x: x, y: rect.maxY))
                }
                for i in 1..<3 {
                    let y = rect.minY + rect.height * CGFloat(i) / 3
                    path.move(to: CGPoint(x: rect.minX, y: y))
                    path.addLine(to: CGPoint(x: rect.maxX, y: y))
                }
            }
            .stroke(Color.white.opacity(0.45), lineWidth: 0.7)

            // 四角短标。
            Path { path in
                let len = min(14, min(rect.width, rect.height) * 0.16)
                let corners: [(CGPoint, CGPoint, CGPoint)] = [
                    (CGPoint(x: rect.minX, y: rect.minY + len),
                     CGPoint(x: rect.minX, y: rect.minY),
                     CGPoint(x: rect.minX + len, y: rect.minY)),
                    (CGPoint(x: rect.maxX - len, y: rect.minY),
                     CGPoint(x: rect.maxX, y: rect.minY),
                     CGPoint(x: rect.maxX, y: rect.minY + len)),
                    (CGPoint(x: rect.maxX, y: rect.maxY - len),
                     CGPoint(x: rect.maxX, y: rect.maxY),
                     CGPoint(x: rect.maxX - len, y: rect.maxY)),
                    (CGPoint(x: rect.minX + len, y: rect.maxY),
                     CGPoint(x: rect.minX, y: rect.maxY),
                     CGPoint(x: rect.minX, y: rect.maxY - len))
                ]
                for (start, corner, end) in corners {
                    path.move(to: start)
                    path.addLine(to: corner)
                    path.addLine(to: end)
                }
            }
            .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .square))
        }
        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
    }
}

// MARK: - 系统相册（iOS 14+，不要求整库读取权限）

struct MoInkPhotoPicker: UIViewControllerRepresentable {
    var onPick: (UIImage) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let parent: MoInkPhotoPicker

        init(parent: MoInkPhotoPicker) {
            self.parent = parent
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let result = results.first,
                  result.itemProvider.canLoadObject(ofClass: UIImage.self) else {
                parent.onCancel()
                return
            }
            result.itemProvider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                DispatchQueue.main.async {
                    if let image = object as? UIImage {
                        self?.parent.onPick(image)
                    } else {
                        self?.parent.onCancel()
                    }
                }
            }
        }
    }
}

