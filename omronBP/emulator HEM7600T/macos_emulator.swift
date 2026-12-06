// HEM-7600T peripheral emulator for macOS (CBPeripheralManager). Run:  swift macos_emulator.swift [count]
// Advertises 'BLESmart_HEM7600T-EMU' + service 0x1810; 0x2A35 indicate, 0x2A49 read (0x27 0x00).
// After a central subscribes it sends a normal-range reading (flags 0x1E) every 5 s, `count` times
// (default 3), then stops advertising and removes the service so the app sees disconnect + rescan.
// Grant Bluetooth permission to Terminal (System Settings > Privacy & Security > Bluetooth).
import CoreBluetooth
import Foundation

final class Emulator: NSObject, CBPeripheralManagerDelegate {
    let bps = CBUUID(string: "1810"), bpm = CBUUID(string: "2A35"), bpf = CBUUID(string: "2A49")
    var manager: CBPeripheralManager!
    var measurement: CBMutableCharacteristic!
    var timer: Timer?
    var sent = 0
    let count: Int
    var pending: Data?

    init(count: Int) { self.count = count; super.init(); manager = CBPeripheralManager(delegate: self, queue: nil) }

    func peripheralManagerDidUpdateState(_ p: CBPeripheralManager) {
        guard p.state == .poweredOn else { print("Bluetooth state:", p.state.rawValue, "(need poweredOn = 5)"); return }
        measurement = CBMutableCharacteristic(type: bpm, properties: [.indicate], value: nil, permissions: [.readable])
        let feature = CBMutableCharacteristic(type: bpf, properties: [.read], value: Data([0x27, 0x00]), permissions: [.readable])
        let service = CBMutableService(type: bps, primary: true)
        service.characteristics = [measurement, feature]
        p.add(service)
    }

    func peripheralManager(_ p: CBPeripheralManager, didAdd s: CBService, error: Error?) {
        if let error { print("add service failed:", error); return }
        p.startAdvertising([CBAdvertisementDataLocalNameKey: "BLESmart_HEM7600T-EMU", CBAdvertisementDataServiceUUIDsKey: [bps]])
    }

    func peripheralManagerDidStartAdvertising(_ p: CBPeripheralManager, error: Error?) {
        print(error.map { "advertising failed: \($0)" } ?? "ADVERTISING BLESmart_HEM7600T-EMU")
    }

    func peripheralManager(_ p: CBPeripheralManager, central: CBCentral, didSubscribeTo c: CBCharacteristic) {
        print("central subscribed:", central.identifier)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.send() }
    }

    func peripheralManager(_ p: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom c: CBCharacteristic) {
        print("central unsubscribed"); timer?.invalidate()
    }

    func peripheralManagerIsReady(toUpdateSubscribers p: CBPeripheralManager) {
        if let d = pending, p.updateValue(d, for: measurement, onSubscribedCentrals: nil) { pending = nil }
    }

    static func encode(sys: Int, dia: Int, pulse: Int, date: Date = Date()) -> Data {
        var b: [UInt8] = [0x1E]
        func put16(_ v: Int) { b.append(UInt8(v & 0xFF)); b.append(UInt8((v >> 8) & 0xFF)) }
        let map = dia + (sys - dia) / 3
        put16(sys & 0x0FFF); put16(dia & 0x0FFF); put16(map & 0x0FFF)
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        put16(c.year!); b += [c.month!, c.day!, c.hour!, c.minute!, c.second!].map { UInt8($0) }
        put16(pulse & 0x0FFF); b.append(1); put16(0)
        return Data(b)
    }

    func send() {
        let d = Self.encode(sys: Int.random(in: 108...118), dia: Int.random(in: 68...78), pulse: Int.random(in: 62...76))
        if !manager.updateValue(d, for: measurement, onSubscribedCentrals: nil) { pending = d }
        sent += 1
        print("SENT \(sent):", d.map { String(format: "%02x", $0) }.joined())
        if sent >= count {
            timer?.invalidate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                self.manager.stopAdvertising(); self.manager.removeAllServices()
                print("STOPPED (service removed -> the app should see a disconnect and rescan)")
            }
        }
    }
}

let count = CommandLine.arguments.count > 1 ? Int(CommandLine.arguments[1]) ?? 3 : 3
let emulator = Emulator(count: count)
RunLoop.main.run()
