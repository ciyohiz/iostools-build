import Foundation

struct FirmwareFile {
    let name: String
    let data: Data

    var sizeText: String {
        return ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
    }

    /// SUOTA 镜像文件头是 70 51
    var hasValidMagic: Bool {
        guard data.count >= 2 else { return false }
        return data[data.startIndex] == 0x70 && data[data.startIndex + 1] == 0x51
    }

    var isImgFile: Bool {
        return name.lowercased().hasSuffix(".img")
    }

    /// 整包异或值，会作为最后 1 字节追加在镜像尾部
    var xorByte: UInt8 {
        var value: UInt8 = 0
        for byte in data {
            value ^= byte
        }
        return value
    }

    var isSuspicious: Bool {
        return !hasValidMagic || data.count < 4096 || data.count > 1_048_576
    }

    func blockCount(chunk: Int) -> Int {
        guard chunk > 0 else { return 0 }
        return (data.count + 1 + chunk - 1) / chunk
    }

    static func load(url: URL) throws -> FirmwareFile {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        return FirmwareFile(name: url.lastPathComponent, data: data)
    }

    /// App 沙盒 Documents 里的 .img / .bin（通过「文件」App 放进来）
    static func listDocuments() -> [URL] {
        guard let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return []
        }
        let contents = (try? FileManager.default.contentsOfDirectory(at: directory,
                                                                    includingPropertiesForKeys: nil,
                                                                    options: [.skipsHiddenFiles])) ?? []
        return contents.filter { ["img", "bin"].contains($0.pathExtension.lowercased()) }
    }
}
