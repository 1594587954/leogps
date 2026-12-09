import Foundation
import CoreBluetooth
import CoreLocation
import Combine
import UIKit

// MARK: - 协议常量（从 sysdiagnose 还原，勿改）
enum Leo {
    static let svcAuth = CBUUID(string: "0000FAA1-0000-1000-8000-00805F8C12AB")
    static let svcGPS  = CBUUID(string: "0000FBB2-0000-1000-8000-00805F8C12AB")
    static let chAuthWrite = CBUUID(string: "000021E1-0000-1000-8000-00805F8C12AB")
    static let chAuthNotify = CBUUID(string: "000021E2-0000-1000-8000-00805F8C12AB")
    static let chGPS = CBUUID(string: "000032E1-0000-1000-8000-00805F8C12AB")
}

enum LinkState: String {
    case idle = "未开始"
    case scanning = "正在搜索尾插…"
    case connecting = "连接中…"
    case authing = "握手中…"
    case running = "已连接 · 正在发送定位"
    case waiting = "已断开 · 等待重连…"
}

// MARK: - NMEA 组帧
enum NMEA {
    static func frame(for location: CLLocation, at date: Date) -> Data {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.hour, .minute, .second, .day, .month, .year], from: date)
        let time = String(format: "%02d%02d%02d.0", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        let dmy = String(format: "%02d%02d%02d", c.day ?? 1, c.month ?? 1, (c.year ?? 2000) % 100)
        let lat = coord(location.coordinate.latitude, digits: 2)
        let lon = coord(location.coordinate.longitude, digits: 3)

        let gga = "$GPGGA,\(time),\(lat),N,\(lon),E,1,09,0.6,100.0,M,0.0,M,,"
        let rmc = "$GPRMC,\(time),A,\(lat),N,\(lon),E,0.0,0.0,\(dmy),0.0,E,A"
        return Data((gga + rmc).utf8)
    }

    static func coord(_ value: Double, digits: Int) -> String {
        let a = abs(value)
        let deg = Int(a)
        var min = (a - Double(deg)) * 60.0
        if min >= 60.0 { min = 59.999999 }
        return String(format: "%0\(digits)d%09.6f", deg, min)
    }
}

// MARK: - 主控制器
final class AppModel: NSObject, ObservableObject {

    @Published var state: LinkState = .idle
    @Published var deviceName = "—"
    @Published var latText = "—"
    @Published var lonText = "—"
    @Published var sentCount = 0
    @Published var logLines: [String] = []
    @Published var permissionHint = ""

    private var central: CBCentralManager?
    private var target: CBPeripheral?
    private var chAuthWrite: CBCharacteristic?
    private var chAuthNotify: CBCharacteristic?
    private var chGPS: CBCharacteristic?
    private var authed = false
    private var timer: Timer?
    private var wantRun = false
    private var scanWatchdog: DispatchWorkItem?

    private let locManager = CLLocationManager()
    private var lastLocation: CLLocation?

    override init() {
        super.init()
        locManager.delegate = self
        locManager.desiredAccuracy = kCLLocationAccuracyBest
        locManager.distanceFilter = kCLDistanceFilterNone
        locManager.pausesLocationUpdatesAutomatically = false
        locManager.showsBackgroundLocationIndicator = true
    }

    // MARK: 生命周期

    func start() {
        wantRun = true
        requestLocation()
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil)
        } else if central?.state == .poweredOn {
            beginScan()
        }
        locManager.startUpdatingLocation()
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func restart() {
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { self.start() }
    }

    func stop() {
        wantRun = false
        scanWatchdog?.cancel()
        timer?.invalidate()
        timer = nil
        authed = false
        central?.stopScan()
        if let p = target, let c = central {
            c.cancelPeripheralConnection(p)
        }
        target = nil
        chAuthWrite = nil
        chAuthNotify = nil
        chGPS = nil
        setState(.idle)
        append("已停止")
    }

    // MARK: 权限

    private func requestLocation() {
        switch locManager.authorizationStatus {
        case .notDetermined:
            locManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            locManager.requestAlwaysAuthorization()
        default:
            break
        }
    }

    // MARK: 扫描与连接

    private func beginScan() {
        guard let central = central, central.state == .poweredOn, target == nil else { return }
        setState(.scanning)
        // 允许重复回调，避免 iOS 只上报一次后我们就再也收不到
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        append("开始扫描…")

        // iOS 扫描会被系统限流，6 秒没有结果就重启一次
        scanWatchdog?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, self.wantRun, self.target == nil else { return }
            self.central?.stopScan()
            self.append("重新扫描…")
            self.beginScan()
        }
        scanWatchdog = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    }

    private func setState(_ s: LinkState) {
        DispatchQueue.main.async { self.state = s }
    }

    func append(_ line: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        let s = "\(f.string(from: Date()))  \(line)"
        DispatchQueue.main.async {
            self.logLines.append(s)
            if self.logLines.count > 300 { self.logLines.removeFirst(self.logLines.count - 300) }
        }
    }
}

// MARK: - CoreBluetooth
extension AppModel: CBCentralManagerDelegate, CBPeripheralDelegate {

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            append("蓝牙已就绪")
            if wantRun { beginScan() }
        case .unauthorized:
            append("蓝牙权限被拒绝，请到设置里打开")
        case .poweredOff:
            append("蓝牙已关闭")
            setState(.idle)
        default:
            append("蓝牙状态 \(central.state.rawValue)")
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name
            ?? ""
        let upper = name.uppercased()

        // 名字匹配，或广播里带 AF30 服务——后者更可靠，名字为空也能认出来
        var match = upper.contains("LEO") || upper.contains("LBS")
        if !match {
            let advServices = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
            match = advServices.contains(CBUUID(string: "AF30"))
        }
        guard match else { return }

        scanWatchdog?.cancel()
        central.stopScan()
        target = peripheral
        peripheral.delegate = self
        deviceName = name.isEmpty ? "(未知设备)" : name
        setState(.connecting)
        append("发现 \(deviceName)  \(RSSI) dBm，正在连接")
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        append("已连接，开始发现服务")
        setState(.authing)
        peripheral.discoverServices([Leo.svcAuth, Leo.svcGPS])
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        append("连接失败：\(error?.localizedDescription ?? "未知")")
        scanWatchdog?.cancel()
        target = nil
        if wantRun {
            setState(.waiting)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.beginScan() }
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        timer?.invalidate()
        timer = nil
        authed = false
        scanWatchdog?.cancel()
        chAuthWrite = nil
        chAuthNotify = nil
        chGPS = nil
        target = nil
        append("连接已断开")
        if wantRun {
            setState(.waiting)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.beginScan() }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for s in services {
            peripheral.discoverCharacteristics(nil, for: s)
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        guard let chars = service.characteristics else { return }
        for c in chars {
            if c.uuid == Leo.chAuthWrite { chAuthWrite = c }
            if c.uuid == Leo.chAuthNotify { chAuthNotify = c }
            if c.uuid == Leo.chGPS { chGPS = c }
        }
        if let notify = chAuthNotify, !notify.isNotifying {
            peripheral.setNotifyValue(true, for: notify)
        }
        if chAuthWrite != nil && chAuthNotify != nil, !authed {
            handshake(peripheral)
        }
    }

    private func handshake(_ peripheral: CBPeripheral) {
        guard let c = chAuthWrite else { return }
        let id = "\(Int(Date().timeIntervalSince1970))_leogps"
        peripheral.writeValue(Data(id.utf8), for: c, type: .withResponse)
        append("发送握手标识 \(id)")
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard characteristic.uuid == Leo.chAuthNotify,
              let data = characteristic.value,
              let text = String(data: data, encoding: .utf8) else { return }
        append("尾插回应：\(text)")

        if !authed, text.contains("authSuc") {
            authed = true
            if let c = chAuthWrite {
                peripheral.writeValue(Data("authSuc".utf8), for: c, type: .withResponse)
            }
            setState(.running)
            startGPS(peripheral)
        }
    }

    private func startGPS(_ peripheral: CBPeripheral) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self,
                  let p = self.target,
                  let ch = self.chGPS else { return }
            guard let loc = self.lastLocation else { return }
            let frame = NMEA.frame(for: loc, at: Date())
            p.writeValue(frame, for: ch, type: .withResponse)
            DispatchQueue.main.async { self.sentCount += 1 }
        }
        append("开始发送定位（每秒 1 条）")
    }
}

// MARK: - CoreLocation
extension AppModel: CLLocationManagerDelegate {

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse:
            permissionHint = "当前是「使用期间」，锁屏后可能停止。建议到 设置 → 定位 改为「始终」"
            manager.requestAlwaysAuthorization()
            manager.startUpdatingLocation()
        case .authorizedAlways:
            permissionHint = ""
            manager.startUpdatingLocation()
        case .denied, .restricted:
            permissionHint = "定位权限被拒绝，收不到坐标"
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        lastLocation = loc
        DispatchQueue.main.async {
            self.latText = String(format: "%.6f", loc.coordinate.latitude)
            self.lonText = String(format: "%.6f", loc.coordinate.longitude)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        append("定位失败：\(error.localizedDescription)")
    }
}
