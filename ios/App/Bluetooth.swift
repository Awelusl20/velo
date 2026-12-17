import CoreBluetooth
import Foundation

protocol BikeLink: AnyObject {
    func scan(kind: String)
    func stopScan()
    func connect(kind: String, id: String)
    func disconnect(kind: String)
    func connected() -> [Message]
}

/// Finds devices, subscribes to the standard measurements and passes raw packets to the page, which decodes them.
final class Bluetooth: NSObject, BikeLink, CBCentralManagerDelegate, CBPeripheralDelegate {
    /// service -> measurement characteristic
    private static let measurements: [String: [String: String]] = [
        "bike": ["1826": "2AD2", "1818": "2A63", "1816": "2A5B"],
        "hr": ["180D": "2A37"],
    ]
    private static let standard: Set<String> = ["1800", "1801", "180A", "180F", "180D"]

    private final class Link {
        let kind: String, peripheral: CBPeripheral
        var name: String
        var services: [String] = []
        var waiting = 0          // subscriptions or characteristic lookups not answered yet
        var wasReady = false     // worked at least once, so a drop means "reconnect"
        var on = false
        init(kind: String, peripheral: CBPeripheral, name: String) { self.kind = kind; self.peripheral = peripheral; self.name = name }
    }

    private let emit: (Message) -> Void
    private var central: CBCentralManager?
    private var wantedScan: String?
    private var found: [String: (peripheral: CBPeripheral, name: String)] = [:]
    private var links: [String: Link] = [:]

    init(emit: @escaping (Message) -> Void) { self.emit = emit }

    // MARK: commands

    func scan(kind: String) {
        wantedScan = kind
        // Created on first use, so iOS asks for Bluetooth permission only when the user taps Connect.
        if central == nil { central = CBCentralManager(delegate: self, queue: .main) } else { radioChanged() }
    }

    func stopScan() {
        wantedScan = nil
        if central?.state == .poweredOn { central?.stopScan() }
    }

    func connect(kind: String, id: String) {
        guard let device = found[id], let central, central.state == .poweredOn else {
            return emit(["ev": "failed", "kind": kind])
        }
        let link = Link(kind: kind, peripheral: device.peripheral, name: device.name)
        links[kind] = link
        device.peripheral.delegate = self
        central.connect(device.peripheral)
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self, weak link] in
            if let self, let link, !link.wasReady, self.links[kind] === link { self.giveUp(link, ["ev": "failed"]) }
        }
    }

    func disconnect(kind: String) {
        guard let link = links.removeValue(forKey: kind) else { return }
        if central?.state == .poweredOn { central?.cancelPeripheralConnection(link.peripheral) }
    }

    func connected() -> [Message] {
        links.values.filter { $0.wasReady }.map { ["kind": $0.kind, "id": $0.peripheral.identifier.uuidString, "name": $0.name] }
    }

    private func giveUp(_ link: Link, _ event: Message) {
        disconnect(kind: link.kind)
        emit(event.merging(["kind": link.kind]) { a, _ in a })
    }

    private func link(for peripheral: CBPeripheral) -> Link? {
        links.values.first { $0.peripheral.identifier == peripheral.identifier }
    }

    // MARK: radio and scanning

    private func radioChanged() {
        guard let central else { return }
        let on = central.state == .poweredOn
        if central.state != .unknown && central.state != .resetting {
            emit(["ev": "radio", "on": on, "denied": central.state == .unauthorized])
        }
        guard on, let kind = wantedScan else { return }
        found = [:]
        // Many bikes don't advertise their fitness service, so for a bike list every named device
        // and let the page put the ones that do advertise it first. Heart rate straps always advertise theirs.
        central.scanForPeripherals(withServices: kind == "hr" ? [CBUUID(string: "180D")] : nil)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        radioChanged()
        for link in links.values where link.wasReady {
            if central.state == .poweredOn { central.connect(link.peripheral) } else { dropped(link) }
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        let advertised = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map(\.uuidString)
        let fitness = advertised.contains { Self.measurements["bike"]?[$0] != nil || $0 == "180D" }
        if name == nil && !fitness { return }
        let id = peripheral.identifier.uuidString, label = name ?? "Unnamed device"
        guard found[id] == nil else { return }
        found[id] = (peripheral, label)
        emit(["ev": "found", "id": id, "name": label, "fit": fitness])
    }

    // MARK: connection

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard let link = link(for: peripheral) else { return central.cancelPeripheralConnection(peripheral) }
        link.services = []
        link.waiting = 0
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard let link = link(for: peripheral) else { return }
        if link.wasReady { central.connect(peripheral) } else { giveUp(link, ["ev": "failed"]) }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard let link = link(for: peripheral) else { return }
        guard link.wasReady else { return giveUp(link, ["ev": "failed"]) }
        dropped(link)
        central.connect(peripheral)     // stays pending until the device is back, also in the background
    }

    private func dropped(_ link: Link) {
        if link.on { link.on = false; emit(["ev": "lost", "kind": link.kind]) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let link = link(for: peripheral) else { return }
        let wanted = Self.measurements[link.kind] ?? [:], services = peripheral.services ?? []
        let useful = services.filter { wanted[$0.uuid.uuidString] != nil }
        if useful.isEmpty {
            if link.wasReady || error != nil { central?.cancelPeripheralConnection(peripheral); return }
            let own = services.map(\.uuid.uuidString).filter { !Self.standard.contains($0) }.map { String($0.prefix(8)) }
            return giveUp(link, ["ev": "nodata", "own": own])
        }
        link.waiting = useful.count
        for service in useful { peripheral.discoverCharacteristics([CBUUID(string: wanted[service.uuid.uuidString]!)], for: service) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let link = link(for: peripheral) else { return }
        if let characteristic = service.characteristics?.first { peripheral.setNotifyValue(true, for: characteristic) } else { answered(link, service: nil) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard let link = link(for: peripheral) else { return }
        answered(link, service: error == nil && characteristic.isNotifying ? characteristic.service?.uuid.uuidString : nil)
    }

    private func answered(_ link: Link, service: String?) {
        link.waiting -= 1
        if let service {
            link.services.append(service)
            link.wasReady = true
            link.on = true
            emit(["ev": "connected", "kind": link.kind, "services": link.services])
        } else if link.waiting <= 0 && link.services.isEmpty && !link.wasReady {
            giveUp(link, ["ev": "failed"])
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let value = characteristic.value, let link = link(for: peripheral) else { return }
        emit(["ev": "data", "kind": link.kind, "chr": characteristic.uuid.uuidString, "bytes": value.base64EncodedString()])
    }
}

#if DEBUG
/// Stands in for a bike in automated tests, because the iPhone simulator has no Bluetooth.
/// Sends FTMS packets: 28.5 km/h, 85 rpm, about 180 W, 138 bpm.
final class FakeBike: BikeLink {
    private let emit: (Message) -> Void
    private var timer: Timer?
    init(emit: @escaping (Message) -> Void) { self.emit = emit }

    func scan(kind: String) {
        emit(["ev": "radio", "on": true, "denied": false])
        emit(["ev": "found", "id": "fake", "name": "Test bike"])
    }
    func stopScan() {}
    func connect(kind: String, id: String) {
        emit(["ev": "connected", "kind": kind, "services": ["1826"]])
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            let watts = UInt8(170 + Int.random(in: 0...20))
            let packet = Data([0x44, 0x02, 0x22, 0x0B, 0xAA, 0x00, watts, 0x00, 138])
            self?.emit(["ev": "data", "kind": kind, "chr": "2AD2", "bytes": packet.base64EncodedString()])
        }
    }
    func disconnect(kind: String) { timer?.invalidate(); timer = nil }
    func connected() -> [Message] { [] }
}
#endif
