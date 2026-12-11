import Foundation
import CoreLocation

// MARK: - 支持的轨迹文件格式

enum TrackFileFormat: String {
    case gpx
    case fit
    case json

    static func detect(_ url: URL) -> TrackFileFormat {
        TrackFileFormat(rawValue: url.pathExtension.lowercased()) ?? .json
    }

    var title: String {
        switch self {
        case .gpx: return "GPX"
        case .fit: return "FIT"
        case .json: return "JSON"
        }
    }
}

enum TrackFileError: LocalizedError {
    case empty
    case broken

    var errorDescription: String? {
        switch self {
        case .empty: return "文件里没有可用的轨迹点"
        case .broken: return "文件格式不对，解析失败"
        }
    }
}

// MARK: - 工具

enum TrackMath {

    static func distance(_ points: [TrackPoint]) -> Double {
        guard points.count >= 2 else { return 0 }
        var total: Double = 0
        var previous = CLLocation(latitude: points[0].latitude, longitude: points[0].longitude)
        for point in points.dropFirst() {
            let current = CLLocation(latitude: point.latitude, longitude: point.longitude)
            total += current.distance(from: previous)
            previous = current
        }
        return total
    }
}

// MARK: - GPX

enum TrackGPXCodec {

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    static func parseDate(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: trimmed) { return date }

        if let date = isoFormatter.date(from: trimmed) { return date }

        // 有些工具输出不带时区，按 UTC 处理
        let plain = DateFormatter()
        plain.locale = Locale(identifier: "en_US_POSIX")
        plain.timeZone = TimeZone(secondsFromGMT: 0)
        plain.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return plain.date(from: trimmed)
    }

    static func encode(_ tracks: [TrackRecord]) -> Data {
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        xml += "<gpx version=\"1.1\" creator=\"IOS工具箱\""
        xml += " xmlns=\"http://www.topografix.com/GPX/1/1\""
        xml += " xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\""
        xml += " xsi:schemaLocation=\"http://www.topografix.com/GPX/1/1 http://www.topografix.com/GPX/1/1/gpx.xsd\">\n"

        for track in tracks {
            xml += "  <trk>\n"
            xml += "    <name>\(escape(track.displayName))</name>\n"
            xml += "    <type>tracking</type>\n"
            xml += "    <trkseg>\n"
            for point in track.points {
                let lat = String(format: "%.7f", point.latitude)
                let lon = String(format: "%.7f", point.longitude)
                let ele = String(format: "%.2f", point.altitude)
                let time = isoFormatter.string(from: point.timestamp)
                xml += "      <trkpt lat=\"\(lat)\" lon=\"\(lon)\">"
                xml += "<ele>\(ele)</ele><time>\(time)</time></trkpt>\n"
            }
            xml += "    </trkseg>\n"
            xml += "  </trk>\n"
        }

        xml += "</gpx>\n"
        return Data(xml.utf8)
    }

    static func decode(_ data: Data) throws -> [TrackRecord] {
        let handler = GPXHandler()
        let parser = XMLParser(data: data)
        parser.delegate = handler

        guard parser.parse() else { throw TrackFileError.broken }
        guard !handler.tracks.isEmpty else { throw TrackFileError.empty }

        var records: [TrackRecord] = []
        for raw in handler.tracks {
            let points = raw.points.map { point in
                TrackPoint(latitude: point.latitude,
                           longitude: point.longitude,
                           altitude: point.altitude ?? 0,
                           timestamp: point.time ?? raw.fallbackTime)
            }
            guard points.count >= 2 else { continue }
            let start = points.first?.timestamp ?? Date()
            let end = points.last?.timestamp ?? start
            records.append(TrackRecord(id: UUID(),
                                       startedAt: start,
                                       endedAt: max(end, start),
                                       points: points,
                                       distance: TrackMath.distance(points),
                                       name: raw.name))
        }

        guard !records.isEmpty else { throw TrackFileError.empty }
        return records
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

private final class GPXHandler: NSObject, XMLParserDelegate {

    struct RawPoint {
        var latitude: Double
        var longitude: Double
        var altitude: Double?
        var time: Date?
    }

    struct RawTrack {
        var name: String?
        var points: [RawPoint] = []
        var fallbackTime: Date = Date()
    }

    private(set) var tracks: [RawTrack] = []

    private var currentTrack: RawTrack?
    private var currentPoint: RawPoint?
    private var text = ""

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String]) {
        text = ""

        switch elementName {
        case "trk":
            currentTrack = RawTrack()
        case "trkpt", "wpt":
            if let lat = attributeDict["lat"].flatMap(Double.init),
               let lon = attributeDict["lon"].flatMap(Double.init) {
                currentPoint = RawPoint(latitude: lat, longitude: lon)
            } else {
                currentPoint = nil
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        switch elementName {
        case "name":
            if currentPoint == nil, currentTrack != nil, !trimmed.isEmpty {
                currentTrack?.name = trimmed
            }
        case "ele":
            if currentPoint != nil, let value = Double(trimmed) {
                currentPoint?.altitude = value
            }
        case "time":
            if currentPoint != nil {
                currentPoint?.time = TrackGPXCodec.parseDate(trimmed)
            }
        case "trkpt", "wpt":
            if let point = currentPoint {
                currentTrack?.points.append(point)
            }
            currentPoint = nil
        case "trk":
            if let track = currentTrack, track.points.count >= 2 {
                tracks.append(track)
            }
            currentTrack = nil
        default:
            break
        }

        text = ""
    }
}

// MARK: - FIT

enum TrackFITCodec {

    private static let epochOffset: TimeInterval = 631065600
    private static let semicirclesPerDegree = 2147483648.0 / 180.0

    private static let crcTable: [UInt16] = [
        0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401,
        0xA001, 0x6C00, 0x7800, 0xB401, 0x5000, 0x9C01, 0x8801, 0x4400
    ]

    struct FieldDefinition {
        let number: UInt8
        let size: UInt8
        let baseType: UInt8
    }

    struct Writer {
        var bytes: [UInt8] = []

        mutating func u8(_ value: UInt8) {
            bytes.append(value)
        }

        mutating func u16(_ value: UInt16) {
            bytes.append(UInt8(value & 0xFF))
            bytes.append(UInt8((value >> 8) & 0xFF))
        }

        mutating func u32(_ value: UInt32) {
            bytes.append(UInt8(value & 0xFF))
            bytes.append(UInt8((value >> 8) & 0xFF))
            bytes.append(UInt8((value >> 16) & 0xFF))
            bytes.append(UInt8((value >> 24) & 0xFF))
        }

        mutating func s32(_ value: Int32) {
            u32(UInt32(bitPattern: value))
        }

        mutating func definition(local: UInt8, global: UInt16, fields: [FieldDefinition]) {
            u8(0x40 | (local & 0x0F))
            u8(0)
            u8(0)
            u16(global)
            u8(UInt8(fields.count))
            for field in fields {
                u8(field.number)
                u8(field.size)
                u8(field.baseType)
            }
        }
    }

    // MARK: 编码

    static func encode(_ track: TrackRecord) -> Data {
        var writer = Writer()

        // file_id
        writer.definition(local: 0, global: 0, fields: [
            FieldDefinition(number: 0, size: 1, baseType: 0x00),
            FieldDefinition(number: 1, size: 2, baseType: 0x84),
            FieldDefinition(number: 2, size: 2, baseType: 0x84),
            FieldDefinition(number: 3, size: 4, baseType: 0x8C),
            FieldDefinition(number: 4, size: 4, baseType: 0x86)
        ])
        writer.u8(0)
        writer.u8(4)
        writer.u16(255)
        writer.u16(0)
        writer.u32(20261204)
        writer.u32(timestamp(track.startedAt))

        // record
        writer.definition(local: 1, global: 20, fields: [
            FieldDefinition(number: 253, size: 4, baseType: 0x86),
            FieldDefinition(number: 0, size: 4, baseType: 0x85),
            FieldDefinition(number: 1, size: 4, baseType: 0x85),
            FieldDefinition(number: 2, size: 2, baseType: 0x84),
            FieldDefinition(number: 78, size: 4, baseType: 0x86),
            FieldDefinition(number: 5, size: 4, baseType: 0x86),
            FieldDefinition(number: 6, size: 2, baseType: 0x84)
        ])

        var cumulative: Double = 0
        var previousLocation: CLLocation?
        var previousTime: Date?
        var peakSpeed: Double = 0

        for point in track.points {
            let location = CLLocation(latitude: point.latitude, longitude: point.longitude)
            var step: Double = 0
            var speed: Double = 0

            if let previousLocation = previousLocation, let previousTime = previousTime {
                step = location.distance(from: previousLocation)
                let gap = point.timestamp.timeIntervalSince(previousTime)
                if gap > 0, gap < 120 {
                    speed = step / gap
                }
            }
            cumulative += step
            peakSpeed = max(peakSpeed, speed)
            previousLocation = location
            previousTime = point.timestamp

            writer.u8(1)
            writer.u32(timestamp(point.timestamp))
            writer.s32(semicircles(point.latitude))
            writer.s32(semicircles(point.longitude))
            writer.u16(altitudeRaw(point.altitude))
            writer.u32(altitudeRaw32(point.altitude))
            writer.u32(distanceRaw(cumulative))
            writer.u16(speedRaw(speed))
        }

        let elapsed = max(track.activeDuration, 0)
        let averageSpeed = elapsed > 1 ? track.distance / elapsed : 0

        // lap
        writer.definition(local: 2, global: 19, fields: [
            FieldDefinition(number: 253, size: 4, baseType: 0x86),
            FieldDefinition(number: 2, size: 4, baseType: 0x86),
            FieldDefinition(number: 7, size: 4, baseType: 0x86),
            FieldDefinition(number: 9, size: 4, baseType: 0x86)
        ])
        writer.u8(2)
        writer.u32(timestamp(track.endedAt))
        writer.u32(timestamp(track.startedAt))
        writer.u32(UInt32(max(0, elapsed * 1000)))
        writer.u32(distanceRaw(track.distance))

        // session
        writer.definition(local: 3, global: 18, fields: [
            FieldDefinition(number: 253, size: 4, baseType: 0x86),
            FieldDefinition(number: 2, size: 4, baseType: 0x86),
            FieldDefinition(number: 5, size: 1, baseType: 0x00),
            FieldDefinition(number: 7, size: 4, baseType: 0x86),
            FieldDefinition(number: 9, size: 4, baseType: 0x86),
            FieldDefinition(number: 14, size: 2, baseType: 0x84),
            FieldDefinition(number: 15, size: 2, baseType: 0x84)
        ])
        writer.u8(3)
        writer.u32(timestamp(track.endedAt))
        writer.u32(timestamp(track.startedAt))
        writer.u8(0)
        writer.u32(UInt32(max(0, elapsed * 1000)))
        writer.u32(distanceRaw(track.distance))
        writer.u16(speedRaw(averageSpeed))
        writer.u16(speedRaw(peakSpeed))

        // activity
        writer.definition(local: 4, global: 34, fields: [
            FieldDefinition(number: 253, size: 4, baseType: 0x86),
            FieldDefinition(number: 0, size: 4, baseType: 0x86),
            FieldDefinition(number: 1, size: 2, baseType: 0x84),
            FieldDefinition(number: 2, size: 1, baseType: 0x00),
            FieldDefinition(number: 3, size: 1, baseType: 0x00),
            FieldDefinition(number: 4, size: 1, baseType: 0x00)
        ])
        writer.u8(4)
        writer.u32(timestamp(track.endedAt))
        writer.u32(UInt32(max(0, elapsed * 1000)))
        writer.u16(1)
        writer.u8(0)
        writer.u8(26)
        writer.u8(1)

        let body = writer.bytes

        var header = Writer()
        header.u8(14)
        header.u8(0x10)
        header.u16(2184)
        header.u32(UInt32(body.count))
        header.bytes.append(contentsOf: Array(".FIT".utf8))
        let headerCRC = crc16(header.bytes)
        header.u16(headerCRC)

        var file = header.bytes
        file.append(contentsOf: body)
        let fileCRC = crc16(file)
        file.append(UInt8(fileCRC & 0xFF))
        file.append(UInt8((fileCRC >> 8) & 0xFF))

        return Data(file)
    }

    // MARK: 解码

    struct LocalDefinition {
        let global: UInt16
        let fields: [FieldDefinition]
        let bigEndian: Bool
    }

    static func decode(_ data: Data) throws -> [TrackRecord] {
        let bytes = [UInt8](data)
        guard bytes.count >= 14 else { throw TrackFileError.broken }

        let headerSize = Int(bytes[0])
        guard headerSize >= 12, headerSize <= bytes.count else { throw TrackFileError.broken }

        let signature = Array(bytes[8..<12])
        guard signature == Array(".FIT".utf8) else { throw TrackFileError.broken }

        let dataSize = Int(readUInt32(bytes, at: 4))
        let bodyStart = headerSize
        let bodyEnd = min(bodyStart + dataSize, bytes.count - 2)
        guard bodyEnd > bodyStart else { throw TrackFileError.empty }

        var definitions: [UInt8: LocalDefinition] = [:]
        var points: [TrackPoint] = []
        var offset = bodyStart
        var lastValidAltitude: Double?

        while offset < bodyEnd {
            let headerByte = bytes[offset]
            if headerByte & 0x80 != 0 {
                // 压缩数据消息，本工具不生成，遇到就停
                break
            }

            let local = headerByte & 0x0F
            offset += 1

            if headerByte & 0x40 != 0 {
                guard offset + 5 <= bodyEnd else { break }
                let bigEndian = bytes[offset + 1] == 1
                let global = readUInt16(bytes, at: offset + 2, bigEndian: bigEndian)
                let count = Int(bytes[offset + 4])
                offset += 5

                var fields: [FieldDefinition] = []
                for _ in 0..<count {
                    guard offset + 3 <= bodyEnd else { break }
                    let number = bytes[offset]
                    let size = bytes[offset + 1]
                    let base = bytes[offset + 2]
                    fields.append(FieldDefinition(number: number, size: size, baseType: base))
                    offset += 3
                }
                definitions[local] = LocalDefinition(global: global, fields: fields, bigEndian: bigEndian)
            } else {
                guard let definition = definitions[local] else { break }

                var values: [UInt8: Double] = [:]
                for field in definition.fields {
                    let step = Int(field.size)
                    guard offset + step <= bodyEnd else { break }
                    if let value = readField(bytes,
                                             at: offset,
                                             size: step,
                                             base: field.baseType,
                                             bigEndian: definition.bigEndian) {
                        values[field.number] = value
                    }
                    offset += step
                }

                if definition.global == 20,
                   let latRaw = values[0],
                   let lonRaw = values[1],
                   let timeRaw = values[253],
                   abs(latRaw) < 2_147_483_647.0,
                   abs(lonRaw) < 2_147_483_647.0,
                   timeRaw < 4_294_967_295.0 {

                    // enhanced_altitude(78) 优先，老字段 altitude(2) 兜底；0xFFFF / 0xFFFFFFFF 是 FIT 缺失值
                    let altitude: Double
                    if let enhanced = values[78], enhanced != 4_294_967_295.0 {
                        altitude = enhanced / 5.0 - 500.0
                        lastValidAltitude = altitude
                    } else if let legacy = values[2], legacy != 65_535.0 {
                        altitude = legacy / 5.0 - 500.0
                        lastValidAltitude = altitude
                    } else {
                        altitude = lastValidAltitude ?? 0
                    }

                    let latitude = latRaw * 180.0 / 2147483648.0
                    let longitude = lonRaw * 180.0 / 2147483648.0
                    let timestamp = Date(timeIntervalSince1970: timeRaw + epochOffset)
                    points.append(TrackPoint(latitude: latitude,
                                             longitude: longitude,
                                             altitude: altitude,
                                             timestamp: timestamp))
                }
            }
        }

        guard points.count >= 2 else { throw TrackFileError.empty }

        let start = points[0].timestamp
        let end = points[points.count - 1].timestamp
        let record = TrackRecord(id: UUID(),
                                 startedAt: min(start, end),
                                 endedAt: max(start, end),
                                 points: points,
                                 distance: TrackMath.distance(points),
                                 name: nil)
        return [record]
    }

    // MARK: 数值

    private static func timestamp(_ date: Date) -> UInt32 {
        UInt32(max(date.timeIntervalSince1970 - epochOffset, 0))
    }

    private static func semicircles(_ degrees: Double) -> Int32 {
        let raw = degrees * semicirclesPerDegree
        let clamped = max(-2147483648.0, min(2147483647.0, raw.rounded()))
        return Int32(clamped)
    }

    private static func altitudeRaw(_ meters: Double) -> UInt16 {
        let raw = ((meters + 500) * 5).rounded()
        return UInt16(min(max(raw, 0), 65535))
    }

    private static func altitudeRaw32(_ meters: Double) -> UInt32 {
        let raw = ((meters + 500) * 5).rounded()
        return UInt32(min(max(raw, 0), 4294967294))
    }

    private static func distanceRaw(_ meters: Double) -> UInt32 {
        let raw = (meters * 100).rounded()
        return UInt32(min(max(raw, 0), 4294967295))
    }

    private static func speedRaw(_ metersPerSecond: Double) -> UInt16 {
        let raw = (metersPerSecond * 1000).rounded()
        return UInt16(min(max(raw, 0), 65535))
    }

    private static func crc16(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0
        for byte in bytes {
            let tmp = crcTable[Int(crc & 0x0F)]
            crc = (crc >> 4) & 0x0FFF
            crc = crc ^ tmp ^ crcTable[Int(byte & 0x0F)]

            let tmp2 = crcTable[Int(crc & 0x0F)]
            crc = (crc >> 4) & 0x0FFF
            crc = crc ^ tmp2 ^ crcTable[Int((byte >> 4) & 0x0F)]
        }
        return crc
    }

    private static func readUInt16(_ bytes: [UInt8], at offset: Int, bigEndian: Bool = false) -> UInt16 {
        let b0 = UInt16(bytes[offset])
        let b1 = UInt16(bytes[offset + 1])
        return bigEndian ? ((b0 << 8) | b1) : ((b1 << 8) | b0)
    }

    private static func readUInt32(_ bytes: [UInt8], at offset: Int, bigEndian: Bool = false) -> UInt32 {
        let b0 = UInt32(bytes[offset])
        let b1 = UInt32(bytes[offset + 1])
        let b2 = UInt32(bytes[offset + 2])
        let b3 = UInt32(bytes[offset + 3])
        if bigEndian {
            return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
        }
        return (b3 << 24) | (b2 << 16) | (b1 << 8) | b0
    }

    private static func readUInt64(_ bytes: [UInt8], at offset: Int, bigEndian: Bool) -> UInt64 {
        var value: UInt64 = 0
        if bigEndian {
            for index in 0..<8 {
                value = (value << 8) | UInt64(bytes[offset + index])
            }
        } else {
            for index in 0..<8 {
                value |= UInt64(bytes[offset + index]) << (8 * UInt64(index))
            }
        }
        return value
    }

    private static func readField(_ bytes: [UInt8],
                                  at offset: Int,
                                  size: Int,
                                  base: UInt8,
                                  bigEndian: Bool) -> Double? {
        guard size > 0 else { return nil }
        let type = base & 0x1F

        switch type {
        case 0x00, 0x02, 0x0A, 0x0D:
            return Double(bytes[offset])
        case 0x01:
            return Double(Int8(bitPattern: bytes[offset]))
        case 0x03:
            guard size >= 2 else { return nil }
            let raw = readUInt16(bytes, at: offset, bigEndian: bigEndian)
            return Double(Int16(bitPattern: raw))
        case 0x04, 0x0B:
            guard size >= 2 else { return nil }
            return Double(readUInt16(bytes, at: offset, bigEndian: bigEndian))
        case 0x05:
            guard size >= 4 else { return nil }
            let raw = readUInt32(bytes, at: offset, bigEndian: bigEndian)
            return Double(Int32(bitPattern: raw))
        case 0x06, 0x0C:
            guard size >= 4 else { return nil }
            return Double(readUInt32(bytes, at: offset, bigEndian: bigEndian))
        case 0x08:
            guard size >= 4 else { return nil }
            let raw = readUInt32(bytes, at: offset, bigEndian: bigEndian)
            return Double(Float(bitPattern: raw))
        case 0x09:
            guard size >= 8 else { return nil }
            let raw = readUInt64(bytes, at: offset, bigEndian: bigEndian)
            return Double(bitPattern: raw)
        default:
            return nil
        }
    }
}

// MARK: - 统一入口

enum TrackFileCodec {

    static func encode(_ tracks: [TrackRecord], format: TrackFileFormat) throws -> Data {
        switch format {
        case .gpx:
            return TrackGPXCodec.encode(tracks)
        case .fit:
            guard let first = tracks.first else { throw TrackFileError.empty }
            return TrackFITCodec.encode(first)
        case .json:
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            let payload = TrackExport(app: "IOS工具箱",
                                      kind: "tracks",
                                      version: 1,
                                      exportedAt: Date(),
                                      tracks: tracks)
            return try encoder.encode(payload)
        }
    }

    static func decode(_ data: Data, format: TrackFileFormat) throws -> [TrackRecord] {
        switch format {
        case .gpx:
            return try TrackGPXCodec.decode(data)
        case .fit:
            return try TrackFITCodec.decode(data)
        case .json:
            return try decodeJSON(data)
        }
    }

    /// 按扩展名 + 内容嗅探解码，返回识别到的格式（外部文件、共享打开、文档目录扫描都用它）
    static func decodeFlexible(_ data: Data, url: URL) throws -> ([TrackRecord], TrackFileFormat) {
        var format = TrackFileFormat.detect(url)
        if let tracks = try? decode(data, format: format), !tracks.isEmpty {
            return (tracks, format)
        }

        if let text = String(data: data.prefix(512), encoding: .utf8), text.contains("<gpx") {
            if let tracks = try? decode(data, format: .gpx), !tracks.isEmpty {
                return (tracks, .gpx)
            }
        }

        let head = [UInt8](data.prefix(14))
        if head.count >= 12,
           head[8] == 0x2E, head[9] == 0x46, head[10] == 0x49, head[11] == 0x54 {
            if let tracks = try? decode(data, format: .fit), !tracks.isEmpty {
                return (tracks, .fit)
            }
        }

        if let tracks = try? decode(data, format: .json), !tracks.isEmpty {
            return (tracks, .json)
        }

        throw TrackFileError.broken
    }

    private static func decodeJSON(_ data: Data) throws -> [TrackRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        if let payload = try? decoder.decode(TrackExport.self, from: data) {
            return payload.tracks
        }
        if let list = try? decoder.decode([TrackRecord].self, from: data) {
            return list
        }
        throw TrackFileError.broken
    }
}
