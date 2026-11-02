import CoreBluetooth
import Foundation

/// Scans for the Omron HEM-7600T, subscribes (indicate) to 0x2A35 and rescans after every disconnect.
final class BLEManager: NSObject, ObservableObject {
    static let bpService = CBUUID(string: "1810")
    static let bpMeasurement = CBUUID(string: "2A35")
    static let bpFeature = CBUUID(string: "2A49")
    static let nameKeys = ["7600", "EVOLV", "BLESMART", "OMRON", "BP7000"]

    @Published var status = "กด Scan เพื่อเริ่ม"
    @Published private(set) var isScanning = false
    var onReading: ((BPReading) -> Void)?

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func start() {
        isScanning = true
        scan()
    }

    func stop() {
        isScanning = false
        central.stopScan()
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        peripheral = nil
        status = "หยุดสแกนแล้ว"
    }

    private func scan() {
        guard isScanning, central.state == .poweredOn else { return }
        status = "กำลังสแกนหาเครื่อง Omron..."
        // No service filter: the HEM-7600T does not always advertise 0x1810, so we match by name too.
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    static func isOmron(name: String?, services: [CBUUID]) -> Bool {
        let n = (name ?? "").uppercased()
        return nameKeys.contains { n.contains($0) } || services.contains(bpService)
    }
}

extension BLEManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn: scan()
        case .unauthorized: status = "ไม่ได้รับสิทธิ์บลูทูธ"
        case .poweredOff: status = "บลูทูธปิดอยู่"
        default: break
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData ad: [String: Any], rssi: NSNumber) {
        let services = ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let name = p.name ?? ad[CBAdvertisementDataLocalNameKey] as? String
        guard peripheral == nil, Self.isOmron(name: name, services: services) else { return }
        peripheral = p
        p.delegate = self
        c.stopScan()
        status = "พบเครื่อง: \(name ?? "Omron") กำลังเชื่อมต่อ..."
        c.connect(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        status = "เชื่อมต่อแล้ว"
        p.discoverServices([Self.bpService])
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        status = "เชื่อมต่อไม่สำเร็จ: \(error?.localizedDescription ?? "-")"
        rescan()
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        status = "ตัดการเชื่อมต่อ กำลังรอเครื่องส่งค่าครั้งถัดไป..."
        rescan()
    }

    private func rescan() {
        peripheral = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.scan() }
    }
}

extension BLEManager: CBPeripheralDelegate {
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        for s in p.services ?? [] where s.uuid == Self.bpService {
            p.discoverCharacteristics([Self.bpMeasurement, Self.bpFeature], for: s)
        }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        for c in s.characteristics ?? [] {
            if c.uuid == Self.bpMeasurement {
                p.setNotifyValue(true, for: c)   // 0x2A35 uses indications; CoreBluetooth writes the CCCD
                status = "รอค่า: กด START/STOP เพื่อวัด"
            } else if c.uuid == Self.bpFeature {
                p.readValue(for: c)
            }
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard error == nil, c.uuid == Self.bpMeasurement, let data = c.value else { return }
        if let r = BPParser.parse(data) { onReading?(r) } else { status = "แปลงข้อมูลไม่ได้: \(data.map { String(format: "%02x", $0) }.joined())" }
    }
}
