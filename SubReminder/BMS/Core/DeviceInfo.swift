import Foundation
import Combine
import CoreBluetooth

/// 读取设备标准 DIS 服务（0x180A）里的固件版本与身份信息。
/// 固件把 BMS_FW_VERSION 写进 0x2A26（固件版本）。
/// 设备页只展示固件版本、型号、制造商和可用的序列号；
/// 软件版本（0x2A28）和硬件版本（0x2A27）不再读取和显示。
final class DeviceInfo: ObservableObject {

    @Published private(set) var firmwareVersion = "—"
    @Published private(set) var modelNumber = "—"
    @Published private(set) var manufacturer = "—"
    @Published private(set) var serialNumber = "—"

    private enum Field {
        case firmware
        case model
        case manufacturer
        case serial
    }

    func reset() {
        firmwareVersion = "—"
        modelNumber = "—"
        manufacturer = "—"
        serialNumber = "—"
    }

    func readAll(using central: BLECentral) {
        guard central.isConnected else {
            reset()
            return
        }

        firmwareVersion = "读取中…"
        modelNumber = "读取中…"
        manufacturer = "读取中…"
        serialNumber = "读取中…"

        read(central, uuid: "2A26", field: .firmware)
        read(central, uuid: "2A24", field: .model)
        read(central, uuid: "2A29", field: .manufacturer)
        read(central, uuid: "2A25", field: .serial)
    }

    private func read(_ central: BLECentral, uuid: String, field: Field, fallback: String = "不支持") {
        let id = CBUUID(string: uuid)
        guard let characteristic = central.characteristic(id) else {
            set(field, fallback)
            return
        }

        central.observe(id) { [weak self] data in
            guard let self = self else { return }
            let text = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self.set(field, text.isEmpty ? "—" : text)
        }
        central.peripheral?.readValue(for: characteristic)
    }

    private func set(_ field: Field, _ value: String) {
        switch field {
        case .firmware:
            firmwareVersion = value
        case .model:
            modelNumber = value
        case .manufacturer:
            manufacturer = value
        case .serial:
            serialNumber = value
        }
    }
}
