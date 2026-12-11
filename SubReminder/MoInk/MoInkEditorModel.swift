import SwiftUI
import UIKit
import Combine

final class MoInkEditorModel: ObservableObject {
    @Published var source: UIImage?
    @Published var rotationQuarterTurns: Int = 0
    @Published var flipHorizontal: Bool = false
    @Published var zoom: CGFloat = 1
    @Published var offset: CGSize = .zero
    @Published var fill: Bool = true
    @Published var crop: MoInkCrop = .screen
    @Published var cropRatio: Double = 0.75
    @Published var style: MoInkQuantStyle = .warm
    @Published var dither: MoInkDither = .fs
    @Published var strength: Double = 0.85
    @Published var brightness: Double = 0
    @Published var contrast: Double = 0
    @Published var saturation: Double = 0
    @Published var filter: MoInkFilter = .none
    @Published var liveImage: UIImage?
    @Published var previewImage: UIImage?
    @Published var frameData: Data?
    @Published var isProcessing: Bool = false
    @Published var status: String = "选择一张照片开始"
    @Published var errorMessage: String?

    private var previewWork: DispatchWorkItem?
    private var generation: Int = 0

    func setImage(_ image: UIImage) {
        let normalized = MoInkImageTools.normalized(image)
        source = normalized
        rotationQuarterTurns = 0
        flipHorizontal = false
        zoom = 1
        offset = .zero
        fill = true
        crop = .screen
        cropRatio = 0.75
        style = .warm
        dither = .fs
        strength = 0.85
        brightness = 0
        contrast = 0
        saturation = 0
        filter = .none
        previewImage = nil
        frameData = nil
        errorMessage = nil
        refreshLive()
        invalidatePreview()
        status = "照片已载入，调整构图后点「预览」"
    }

    func rotate(by delta: Int) {
        guard source != nil else { return }
        rotationQuarterTurns = (rotationQuarterTurns + delta + 4) % 4
        clampOffset()
        refreshLive()
        invalidatePreview()
    }

    func toggleFlip() {
        guard source != nil else { return }
        flipHorizontal.toggle()
        refreshLive()
        invalidatePreview()
    }

    func setFill(_ value: Bool) {
        guard source != nil, fill != value else { return }
        fill = value
        if !value { zoom = 1 }
        offset = .zero
        clampOffset()
        refreshLive()
        invalidatePreview()
    }

    func setCrop(_ value: MoInkCrop) {
        guard crop != value else { return }
        crop = value
        offset = .zero
        clampOffset()
        refreshLive()
        invalidatePreview()
    }

    func setCropRatio(_ value: Double) {
        let next = min(max(value, 0.5), 1.5)
        guard abs(next - cropRatio) > 0.001 else { return }
        cropRatio = next
        offset = .zero
        clampOffset()
        refreshLive()
        invalidatePreview()
    }

    func setZoom(_ value: CGFloat) {
        guard source != nil else { return }
        let next = min(max(value, 1), 3)
        guard abs(next - zoom) > 0.0005 else { return }
        zoom = next
        clampOffset()
        refreshLive()
        invalidatePreview()
    }

    func setOffset(_ value: CGSize) {
        guard source != nil else { return }
        let next = CGSize(width: value.width, height: value.height)
        guard abs(next.width - offset.width) > 0.2 ||
              abs(next.height - offset.height) > 0.2 else { return }
        offset = next
        clampOffset()
        refreshLive()
        invalidatePreview()
    }

    func resetTransform() {
        guard source != nil else { return }
        rotationQuarterTurns = 0
        flipHorizontal = false
        zoom = 1
        offset = .zero
        fill = true
        crop = .screen
        cropRatio = 0.75
        refreshLive()
        invalidatePreview()
    }

    func setStyle(_ value: MoInkQuantStyle) {
        guard style != value else { return }
        style = value
        invalidatePreview()
    }

    func setDither(_ value: MoInkDither) {
        guard dither != value else { return }
        dither = value
        invalidatePreview()
    }

    func setStrength(_ value: Double) {
        let next = min(max(value, 0), 1)
        guard abs(next - strength) > 0.001 else { return }
        strength = next
        invalidatePreview()
    }

    func setBrightness(_ value: Double) {
        let next = min(max(value, -1), 1)
        guard abs(next - brightness) > 0.001 else { return }
        brightness = next
        invalidatePreview()
    }

    func setContrast(_ value: Double) {
        let next = min(max(value, -1), 1)
        guard abs(next - contrast) > 0.001 else { return }
        contrast = next
        invalidatePreview()
    }

    func setSaturation(_ value: Double) {
        let next = min(max(value, -1), 1)
        guard abs(next - saturation) > 0.001 else { return }
        saturation = next
        invalidatePreview()
    }

    func setFilter(_ value: MoInkFilter) {
        guard filter != value else { return }
        filter = value
        invalidatePreview()
    }

    func resetTone() {
        brightness = 0
        contrast = 0
        saturation = 0
        filter = .none
        invalidatePreview()
    }

    func currentState() -> MoInkEditState? {
        guard let image = source else { return nil }
        return MoInkEditState(image: image,
                              rotationQuarterTurns: rotationQuarterTurns,
                              flipHorizontal: flipHorizontal,
                              zoom: zoom,
                              offset: offset,
                              fill: fill,
                              crop: crop,
                              cropRatio: cropRatio,
                              style: style,
                              dither: dither,
                              strength: strength,
                              brightness: brightness,
                              contrast: contrast,
                              saturation: saturation,
                              filter: filter)
    }

    private func refreshLive() {
        guard let state = currentState() else {
            liveImage = nil
            return
        }
        liveImage = MoInkImageEngine.renderCanvas(state)?.image
    }

    /// 任何构图或参数变化都只更新彩色构图，不自动跑四色量化。
    /// 用户点「预览」时才生成四色帧，避免拖滑块时反复重算。
    private func invalidatePreview() {
        previewWork?.cancel()
        previewWork = nil
        generation += 1
        frameData = nil
        previewImage = nil
        isProcessing = false
        guard source != nil else {
            status = "选择一张照片开始"
            return
        }
        errorMessage = nil
        status = "参数已改，点「预览」生成四色"
    }

    func renderPreview() {
        guard let state = currentState(), !isProcessing else { return }
        previewWork?.cancel()
        generation += 1
        let token = generation
        frameData = nil
        previewImage = nil
        errorMessage = nil
        isProcessing = true
        status = "正在生成四色预览…"

        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            let result = MoInkImageEngine.process(state)
            DispatchQueue.main.async {
                guard self.generation == token else { return }
                self.previewWork = nil
                self.isProcessing = false
                if let result = result {
                    self.previewImage = result.preview
                    self.frameData = result.frame
                    self.status = "已生成 \(result.frame.count / 1024) KB · 552×768 四色"
                } else {
                    self.errorMessage = "画面生成失败，请重新选择照片"
                    self.status = "生成失败"
                }
            }
        }
        previewWork = work
        DispatchQueue.global(qos: .userInitiated).async(execute: work)
    }

    private func clampOffset() {
        guard let image = source?.cgImage else { return }
        let quarter = ((rotationQuarterTurns % 4) + 4) % 4
        let rotatedW = quarter % 2 == 0 ? CGFloat(image.width) : CGFloat(image.height)
        let rotatedH = quarter % 2 == 0 ? CGFloat(image.height) : CGFloat(image.width)
        guard rotatedW > 0, rotatedH > 0 else { return }
        let rect = MoInkImageEngine.contentRect(
            crop: crop,
            freeRatio: cropRatio,
            canvasWidth: CGFloat(MoInkFrameGeometry.editorWidth),
            canvasHeight: CGFloat(MoInkFrameGeometry.editorHeight))
        guard rect.width > 0, rect.height > 0 else { return }
        let base = fill
            ? max(rect.width / rotatedW, rect.height / rotatedH)
            : min(rect.width / rotatedW, rect.height / rotatedH)
        let scale = base * max(1, zoom)
        let maxX = max(0, (rotatedW * scale - rect.width) / 2)
        let maxY = max(0, (rotatedH * scale - rect.height) / 2)
        if fill {
            offset.width = min(max(offset.width, -maxX), maxX)
            offset.height = min(max(offset.height, -maxY), maxY)
        } else {
            offset = .zero
        }
    }
}

