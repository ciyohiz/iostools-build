import UIKit

/// 固件 `/api/carousel/list` 在没预存 JPEG 缩略时，会现算 fmt=1 的 2bpp 小帧。
/// 这个解码器按与 packIdx 相同的契约还原：行自下而上、列右到左、字节内 MSB。
enum MoInkFrameThumbnail {
    private static let palette: [(UInt8, UInt8, UInt8)] = [
        (0, 0, 0),
        (255, 255, 255),
        (255, 230, 0),
        (230, 0, 0)
    ]

    static func image(base64: String, width: Int, height: Int) -> UIImage? {
        guard width > 0, height > 0, width % 4 == 0 else { return nil }
        guard let data = Data(base64Encoded: base64) else { return nil }
        let rowBytes = width / 4
        guard data.count >= rowBytes * height else { return nil }

        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let sourceRow = height - 1 - y
            let sourceOffset = sourceRow * rowBytes
            for xb in 0..<rowBytes {
                let byte = data[sourceOffset + xb]
                for k in 0..<4 {
                    let shift = 6 - k * 2
                    let index = Int((byte >> UInt8(shift)) & 0x03)
                    let x = xb * 4 + k
                    let p = palette[index]
                    let o = (y * width + x) * 4
                    rgba[o] = p.0
                    rgba[o + 1] = p.1
                    rgba[o + 2] = p.2
                    rgba[o + 3] = 255
                }
            }
        }
        guard let image = MoInkImageTools.image(rgba: rgba, width: width, height: height) else {
            return nil
        }
        // 固件当前给的是 192×138 横屏；只对横屏缩略图做转正，避免以后
        // 固件直接给竖屏缩略图时又被转一次。
        return image.size.width > image.size.height ? rotateClockwise(image) : image
    }

    /// 设备帧是 768×552 横屏，图片编辑器的构图是 552×768 竖屏；
    /// 按 packIdx 的存储方向解开后，照片顶部落在横屏左侧。
    /// 图库卡片按竖屏展示，所以把缩略图顺时针转 90° 回到正立。
    private static func rotateClockwise(_ image: UIImage) -> UIImage {
        let newSize = CGSize(width: image.size.height, height: image.size.width)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = image.scale
        format.opaque = true
        if #available(iOS 12.0, *) {
            format.preferredRange = .standard
        }
        return UIGraphicsImageRenderer(size: newSize, format: format).image { ctx in
            let cg = ctx.cgContext
            cg.translateBy(x: newSize.width, y: 0)
            cg.rotate(by: .pi / 2)
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }
}

