import Foundation

/// InkCard / Telink OTA 协议编解码（移植自 webapp 的 lib/ble.ts 与 lib/ota.ts）
enum TLCodec {

    // MARK: - Hex / CRC

    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined()
    }

    static func crc32(_ bytes: Data) -> UInt32 {
        var c: UInt32 = 0xffffffff
        for b in bytes {
            c ^= UInt32(b)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xedb88320 ^ (c >> 1)) : (c >> 1)
            }
        }
        return c ^ 0xffffffff
    }

    static func crc16Modbus(_ data: Data) -> UInt16 {
        var crc: UInt16 = 0xffff
        for b in data {
            crc ^= UInt16(b)
            for _ in 0..<8 {
                let odd = crc & 1
                crc >>= 1
                if odd != 0 { crc ^= 0xa001 }
            }
        }
        return crc
    }

    // MARK: - InkCard RLE

    /// InkCard unsigned PackBits RLE：
    ///   0x00..0x7F：字面量，长度为 h + 1（1..128）
    ///   0x80..0xFF：重复，长度 (h - 128) + 2（2..129），后跟 1 字节重复值
    static func encodeInkRle(_ input: Data) -> Data {
        let bytes = [UInt8](input)
        let n = bytes.count
        var out: [UInt8] = []
        out.reserveCapacity(n)
        var i = 0
        while i < n {
            var run = 1
            while i + run < n && bytes[i + run] == bytes[i] && run < 129 { run += 1 }
            if run >= 3 {
                out.append(UInt8(0x80 + (run - 2)))
                out.append(bytes[i])
                i += run
            } else {
                let litStart = i
                var litLen = 0
                while i < n && litLen < 128 {
                    var nextRun = 1
                    while i + nextRun < n && bytes[i + nextRun] == bytes[i] && nextRun < 3 { nextRun += 1 }
                    if nextRun >= 3 && litLen > 0 { break }
                    i += 1
                    litLen += 1
                }
                out.append(UInt8(litLen - 1))
                for k in 0..<litLen { out.append(bytes[litStart + k]) }
            }
        }
        return Data(out)
    }

    // MARK: - InkCard packets

    static func inkStart(mode: UInt8, payload: Data) -> Data {
        let len = payload.count
        let crc = crc32(payload)
        return Data([
            0x01, mode,
            UInt8(len & 0xff), UInt8((len >> 8) & 0xff),
            UInt8(crc & 0xff), UInt8((crc >> 8) & 0xff),
            UInt8((crc >> 16) & 0xff), UInt8((crc >> 24) & 0xff)
        ])
    }

    static func inkChunk(seq: Int, payload: Data, chunk: Int) -> Data {
        let start = seq * chunk
        let end = min(payload.count, start + chunk)
        var d = Data([0x02, UInt8(seq & 0xff), UInt8((seq >> 8) & 0xff)])
        if start < end { d.append(payload.subdata(in: start..<end)) }
        return d
    }

    // MARK: - Battery

    static func batteryInfo(mv: Int, lowFlag: Bool) -> TLBatteryInfo {
        let pct = max(0, min(100, Int(((Double(mv) - 2300.0) / 700.0 * 100.0).rounded())))
        let low = lowFlag || (mv > 0 && mv < 2550)
        return TLBatteryInfo(mv: mv, pct: pct, low: low)
    }
}

// MARK: - Telink BLE OTA 固件镜像

struct TLSROtaImage {
    let fileName: String
    let rawSize: Int
    let padded: Data

    var blockCount: Int { padded.count / 16 }

    var summary: String {
        "\(fileName) · \(rawSize) B · \(blockCount) 块"
    }

    /// 解析 .bin：长度 ≥ 16 且偏移 8..11 为 "KNLT"（4b 4e 4c 54），不足 16 字节倍数的部分补 0xFF
    static func load(url: URL) throws -> TLSROtaImage {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let raw = try Data(contentsOf: url)
        guard raw.count >= 16 else {
            throw TLSR8250Error.failed("文件太小，不是有效的 Telink 固件 (.bin)")
        }
        let magic = [UInt8](raw[8..<12])
        guard magic == [0x4b, 0x4e, 0x4c, 0x54] else {
            throw TLSR8250Error.failed("所选文件不是有效的 Telink 固件 (.bin)，缺少 KNLT 标记")
        }
        var d = raw
        let rem = d.count % 16
        if rem != 0 { d.append(Data(repeating: 0xff, count: 16 - rem)) }
        return TLSROtaImage(fileName: url.lastPathComponent, rawSize: raw.count, padded: d)
    }

    /// 单块：块号 u16 LE + 16B 数据 + CRC16-Modbus u16 LE
    func blockData(_ nr: Int) -> Data {
        var d = Data([UInt8(nr & 0xff), UInt8((nr >> 8) & 0xff)])
        let start = nr * 16
        d.append(padded.subdata(in: start..<(start + 16)))
        let crc = TLCodec.crc16Modbus(d)
        d.append(UInt8(crc & 0xff))
        d.append(UInt8((crc >> 8) & 0xff))
        return d
    }

    /// 结束包：02 ff + (blockCount-1) LE + ~(blockCount-1) LE
    var endData: Data {
        let n = blockCount - 1
        let inv: UInt16 = ~UInt16(truncatingIfNeeded: n)
        return Data([
            0x02, 0xff,
            UInt8(n & 0xff), UInt8((n >> 8) & 0xff),
            UInt8(inv & 0xff), UInt8((inv >> 8) & 0xff)
        ])
    }
}