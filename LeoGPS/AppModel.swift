import Foundation
import CoreBluetooth
import CoreLocation
import Combine
import UIKit
import MapKit

// MARK: - 协议常量（从 sysdiagnose 还原）
// 匹配一律用字符串包含判断，避免 CBUUID 表示形式差异导致匹配失败
enum Leo {
    static let advKey = "AF30"
    static let svcAuthKey = "FAA1"
    static let svcGPSKey = "FBB2"
    static let chAuthWriteKey = "21E1"
    static let chAuthNotifyKey = "21E2"
    static let chGPSKey = "32E1"
}

struct SeenDevice: Identifiable {
    let id: UUID
    var name: String
    var rssi: Int
    var services: String
    var lastSeen: Date
}

enum LinkState: String {
    case idle = "未连接"
    case scanning = "搜索中"
    case connecting = "连接中"
    case authing = "握手中"
    case running = "发送中"
    case waiting = "重连中"
}

/// 系统定位是否真的被尾插接管（这是「别的 App / 地图也跟着变」的唯一证据）
enum SysSwitch: String {
    case unknown = "待检测"
    case checking = "检测中"
    case effective = "已接管"
    case notEffective = "未接管"

    var isGreen: Bool { self == .effective }
    var isOrange: Bool { self == .notEffective }
}

/// 旧尾插（LBS）不暴露 32E1/21E1，走 FF00 系特征。
/// 这里把「挑哪个特征写、订哪个通知」抽成纯函数，方便脱离蓝牙单测。
struct LegacyChannel: Equatable {
    let uuid: String      // 8 位短 UUID，大写
    let service: String
    let canWrite: Bool
    let canNotify: Bool
    let withResponse: Bool
    let withoutResponse: Bool
}

struct LegacyWriteOption {
    let channel: LegacyChannel
    let withoutResponse: Bool
    var writeType: CBCharacteristicWriteType { withoutResponse ? .withoutResponse : .withResponse }
    var modeName: String { withoutResponse ? "无响应" : "有响应" }
}

enum LegacyPick {
    /// 写通道优先 FF01，其次任一可写特征；通知优先 FF02，其次任一可通知特征
    static func pick(_ list: [LegacyChannel]) -> (write: LegacyChannel?, notify: LegacyChannel?) {
        let writable = list.filter { $0.canWrite }
        let notifyable = list.filter { $0.canNotify }
        let write = writable.first { $0.uuid.hasSuffix("FF01") } ?? writable.first
        let notify = notifyable.first { $0.uuid.hasSuffix("FF02") } ?? notifyable.first
        return (write, notify)
    }

    static func writeOptions(for channel: LegacyChannel) -> [LegacyWriteOption] {
        var options: [LegacyWriteOption] = []
        // Try the captured LBS-style Write Command first on dual-mode ports.
        if channel.withoutResponse {
            options.append(LegacyWriteOption(channel: channel, withoutResponse: true))
        }
        if channel.withResponse {
            options.append(LegacyWriteOption(channel: channel, withoutResponse: false))
        }
        return options
    }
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

    /// 校验和：`$` 与 `*` 之间所有字符逐字节异或，两位大写十六进制
    static func checksum(_ body: String) -> String {
        var x: UInt8 = 0
        for b in body.utf8 { x ^= b }
        return String(format: "%02X", x)
    }

    private static func line(_ body: String) -> Data {
        Data("$\(body)*\(checksum(body))\r\n".utf8)
    }

    /// 标准 NMEA 0183 语句（GGA + RMC，各带校验和与 CRLF）。
    /// 旧尾插（FF00/FF01/FF02）是串口透传模块，后级 GPS 芯片只按 `$…*hh\r\n`
    /// 断句；没有换行和校验和，整段字节流会被当成噪声丢掉 —— 这就是
    /// "写成功了但系统定位不动"的真正原因。
    static func standardSentences(for location: CLLocation, at date: Date) -> [Data] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.hour, .minute, .second, .day, .month, .year], from: date)
        let time = String(format: "%02d%02d%02d.0", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        let dmy = String(format: "%02d%02d%02d", c.day ?? 1, c.month ?? 1, (c.year ?? 2000) % 100)
        let lat = coord(location.coordinate.latitude, digits: 2)
        let lon = coord(location.coordinate.longitude, digits: 3)

        let gga = "GPGGA,\(time),\(lat),N,\(lon),E,1,09,0.6,100.0,M,0.0,M,,"
        let rmc = "GPRMC,\(time),A,\(lat),N,\(lon),E,0.0,0.0,\(dmy),0.0,E,A"
        return [line(gga), line(rmc)]
    }
}

// MARK: - 国内坐标系（GCJ-02 / WGS-84）

/// 高德、Apple 地图在国内用的是 GCJ-02（火星坐标）。尾插喂给 iOS 的坐标会被系统
/// 当成 WGS-84 再纠偏一次 → 地图上就偏几百米。这里做双向换算：
/// 选点(GCJ) → 下发前转 WGS-84；系统回传的 WGS-84 → 转回 GCJ 看"别人看到的位置"。
enum GeoFix {
    private static let a = 6378245.0
    private static let ee = 0.00669342162296594323

    static func outOfChina(_ lat: Double, _ lon: Double) -> Bool {
        lon < 72.004 || lon > 137.8347 || lat < 0.8293 || lat > 55.8271
    }

    private static func transformLat(_ x: Double, _ y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * Double.pi) + 40.0 * sin(y / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * Double.pi) + 320.0 * sin(y * Double.pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLon(_ x: Double, _ y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * Double.pi) + 40.0 * sin(x / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * Double.pi) + 300.0 * sin(x / 30.0 * Double.pi)) * 2.0 / 3.0
        return ret
    }

    static func wgs2gcj(_ lat: Double, _ lon: Double) -> CLLocationCoordinate2D {
        if outOfChina(lat, lon) { return CLLocationCoordinate2D(latitude: lat, longitude: lon) }
        var dLat = transformLat(lon - 105.0, lat - 35.0)
        var dLon = transformLon(lon - 105.0, lat - 35.0)
        let radLat = lat / 180.0 * Double.pi
        var magic = sin(radLat)
        magic = 1 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1 - ee)) / (magic * sqrtMagic) * Double.pi)
        dLon = (dLon * 180.0) / (a / sqrtMagic * cos(radLat) * Double.pi)
        return CLLocationCoordinate2D(latitude: lat + dLat, longitude: lon + dLon)
    }

    /// 逆换算用迭代逼近（没有解析解），8 轮足够收敛到厘米级
    static func gcj2wgs(_ lat: Double, _ lon: Double) -> CLLocationCoordinate2D {
        if outOfChina(lat, lon) { return CLLocationCoordinate2D(latitude: lat, longitude: lon) }
        var wLat = lat
        var wLon = lon
        for _ in 0..<8 {
            let g = wgs2gcj(wLat, wLon)
            let dLat = g.latitude - lat
            let dLon = g.longitude - lon
            if abs(dLat) < 1e-9 && abs(dLon) < 1e-9 { break }
            wLat -= dLat
            wLon -= dLon
        }
        return CLLocationCoordinate2D(latitude: wLat, longitude: wLon)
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
    /// 有尾插时永远是「选点发送」，不再有"跟随手机"这回事（跟随=发真实位置，没意义）
    @Published var manualMode = true
    @Published var manualCoord: CLLocationCoordinate2D?
    /// 地图可视中心（拖动地图时更新），供「用中心点」按钮取值
    @Published var mapCenter: CLLocationCoordinate2D?
    /// 扫描到的所有设备（可按行强制连接）
    @Published var devices: [SeenDevice] = []
    /// 复制结果提示（如「已复制 1234 字」）
    @Published var copyTip = ""
    /// 日志变化后自动写入剪贴板
    @Published var autoCopy = true
    /// 详细日志（每台设备的广播、逐帧十六进制、回执原文）—— 默认关闭，只留有用信息
    @Published var verbose = false
    /// 国内坐标系纠偏：选点(GCJ-02) 下发前转 WGS-84，避免系统再纠偏导致偏几百米
    @Published var geoFix = true
    /// 真正写进 NMEA 帧的那个坐标（界面直接显示，避免"以为改了其实没改"）
    @Published var sendingText = "—"
    /// 手机当前系统定位（转成与地图目标一致的坐标系，持续展示）
    @Published var actualLocationText = "等待手机定位"
    /// 系统定位接管状态：只有这里显示「已接管」才是真的生效
    @Published var sysSwitch: SysSwitch = .unknown
    /// 手机系统定位与手选坐标的直线距离（米），-1 表示还没有样本
    @Published var sysDelta: Double = -1
    /// 写入失败次数（帧被蓝牙层拒收时会涨，这是排查"发了但没生效"的关键数字）
    @Published var writeFail = 0

    // MARK: 地图搜索
    @Published var searchText = ""
    @Published var searchResults: [PlaceHit] = []
    @Published var searching = false
    @Published var searchHint = ""
    /// 地图要飞到的坐标（搜索命中时更新，token 变化才会真的移动，避免反复重置视野）
    @Published var mapFocus: CLLocationCoordinate2D?
    @Published var mapFocusToken = 0
    /// 定位真正生效时，触发地图"挪过去 + 落点波纹"的动画
    @Published var landCoord: CLLocationCoordinate2D?
    @Published var landToken = 0

    struct PlaceHit: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let subtitle: String
        let lat: Double
        let lon: Double
    }

    private var central: CBCentralManager?
    private var target: CBPeripheral?
    private var chAuthWrite: CBCharacteristic?
    private var chAuthNotify: CBCharacteristic?
    private var chGPS: CBCharacteristic?
    /// 旧尾插（FF00 系）的写 / 通知通道
    private var legacyWrite: CBCharacteristic?
    private var legacyNotify: CBCharacteristic?
    private var legacyChannels: [LegacyChannel] = []
    private var legacyMap: [String: CBCharacteristic] = [:]
    /// 可写的旧尾插通道按优先级排队（FF02 → FF03 → AE01 → 其它），逐个试
    private var legacyWriteCandidates: [LegacyWriteOption] = []
    private var legacyWriteIndex = 0
    /// 旧尾插自动换通道的兜底任务
    private var legacyFallback: DispatchWorkItem?
    /// 已经自动换过几次通道（轮两圈还没生效就停手，别无限折腾）
    private var legacyChannelTries = 0
    /// 旧尾插提示（界面只在走旧协议时显示换通道按钮）
    @Published var legacyActive = false
    @Published var legacyChannelName = ""
    private var pendingServices = 0
    private var finishedDiscovery = false
    private var handshakeSent = false
    private var notifiedOnce = Set<CBUUID>()
    private var legacyUuidDump = ""
    private var gpsWriteType: CBCharacteristicWriteType = .withResponse
    private var authed = false
    private var timer: Timer?
    private var wantRun = false
    private var scanWatchdog: DispatchWorkItem?
    private var discoverWatchdog: DispatchWorkItem?
    private var authFallback: DispatchWorkItem?
    private var pendingLBS: (CBPeripheral, String, NSNumber)?
    private var blocked: [UUID: Date] = [:]
    private var copyDebounce: DispatchWorkItem?
    private var checkedMissing = false
    private var lastSentCoord: CLLocationCoordinate2D?
    private var lastLogAt = Date.distantPast
    private var loggedFirstFrame = false
    private var loggedMtu = false
    /// 旧尾插首句是否已落日志
    private var loggedLegacyFrame = false
    /// 无响应写缓冲满被跳过的帧数
    private var writeDrop = 0
    /// 旧尾插回传帧数
    private var legacyRxCount = 0
    /// 验真结论上次写日志的时间（防刷屏）
    private var lastSysLogAt = Date.distantPast
    /// 模拟尾插（仅 -mockDongle 启动参数下存在）
    private var mock: MockDongle?
    /// 已打过日志的设备（每台只记一次，防止刷屏）
    private var seenLogged = Set<UUID>()
    /// 上次刷新设备列表的时间（限流，避免整屏重算）
    private var lastDevicesRefresh = Date.distantPast
    /// 连接超时兜底
    private var connectWatchdog: DispatchWorkItem?
    /// 本轮扫描起始时间 / 是否已提示过
    private var scanStartedAt: Date?
    private var scanHinted = false
    private var scanCycle = 0

    private let locManager = CLLocationManager()
    private var lastLocation: CLLocation?

    override init() {
        super.init()
        locManager.delegate = self
        locManager.desiredAccuracy = kCLLocationAccuracyBest
        locManager.distanceFilter = kCLDistanceFilterNone
        locManager.pausesLocationUpdatesAutomatically = false
        locManager.showsBackgroundLocationIndicator = true
        // 关键：不设这一项，App 一进后台/锁屏系统就停止投递坐标
        locManager.allowsBackgroundLocationUpdates = true
        locManager.activityType = .other

        // 仅用于模拟器截图预览：带 -manualPreview 参数启动时直接进入手动选点
        if ProcessInfo.processInfo.arguments.contains("-manualPreview") {
            manualMode = true
            manualCoord = CLLocationCoordinate2D(latitude: 23.129, longitude: 113.264)
            latText = "23.129000"
            lonText = "113.264000"
            // 1.6 秒后模拟"在地图上点了一下"（深圳市民中心），用于自检写回链路
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
                self?.pickManual(CLLocationCoordinate2D(latitude: 22.543099, longitude: 114.057868))
            }
            // 3.4 秒后再走一遍「用中心点」链路，验证不依赖点击手势的备选路径
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.4) { [weak self] in
                guard let self = self else { return }
                if self.mapCenter != nil { self.useMapCenter() }
            }
            // 模拟器没有真实蓝牙，注入两台假设备用于验证设备列表布局
            devices = [
                SeenDevice(id: UUID(), name: "Leo", rssi: -52, services: "AF30", lastSeen: Date()),
                SeenDevice(id: UUID(), name: "LBS123456", rssi: -61, services: "FF00", lastSeen: Date())
            ]
            // 2 秒后触发一次手动复制，验证剪贴板链路（截图里能看到「已复制 N 字」）
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.copyLogToClipboard()
            }
            // 5 秒后跑一次「验真判定」自检：同一位置应判已接管，跨城市应判未接管
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
                self?.previewSelfTest()
            }
        }

        // 仅用于截图：把「定位生效」的挪过去动画跑一遍（-landPreview）
        if ProcessInfo.processInfo.arguments.contains("-landPreview") {
            manualMode = true
            let c = CLLocationCoordinate2D(latitude: 23.113204, longitude: 113.263175)
            manualCoord = c
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self = self else { return }
                self.mapCenter = c
                self.landCoord = c
                self.landToken += 1
                self.sysSwitch = .effective
                NSLog("%@", "LEOGPS_GATE:LAND_PREVIEW_FIRED")
            }
        }
    }

    /// 仅预览模式用：验证「验真判定」的阈值逻辑是否会把两种情形分对
    private func previewSelfTest() {
        let a = CLLocation(latitude: 22.543099, longitude: 114.057868)
        let near = CLLocation(latitude: 22.543130, longitude: 114.057890)
        let far = CLLocation(latitude: 23.129000, longitude: 113.264000)
        let d1 = a.distance(from: near)
        let d2 = a.distance(from: far)
        let ok1 = d1 < 25
        let ok2 = d2 >= 25
        append("自检 同点差 \(Int(d1))m → \(ok1 ? "已接管" : "未接管")【期望已接管】\(ok1 ? "通过" : "失败")")
        append("自检 异地差 \(Int(d2))m → \(ok2 ? "未接管" : "已接管")【期望未接管】\(ok2 ? "通过" : "失败")")
    }

    // MARK: 模拟尾插自检（无实物时验证协议链路）

    private func runMockScenario() {
        append("【模拟】无实物尾插：内置模拟尾插按真机协议应答，开始两轮自检")
        let logic = logicSelftest()
        mockPass(index: 1, maxWrite: 185) { [weak self] ok1 in
            guard let self = self else { return }
            self.mockPass(index: 2, maxWrite: 20) { ok2 in
                let pass = ok1 && ok2 && logic
                let m = self.mock
                self.append(pass
                    ? "【模拟】自检通过：握手 + 138 字节帧完整 + 旧尾插选道 + 搜索坐标解析 ✓"
                    : "【模拟】自检失败，看上面断在哪一步")
                let marker = "LEOGPS_GATE:MOCK_\(pass ? "PASS" : "FAIL") p1=\(ok1 ? 1 : 0) p2=\(ok2 ? 1 : 0) frames=\(m?.frames ?? 0) bad=\(m?.badFrames ?? 0) chunks=\(m?.chunks ?? 0)"
                NSLog("%@", marker)
                self.copyLogToClipboard(silent: true)
            }
        }
    }

    /// 不碰蓝牙的纯逻辑自检：旧尾插特征挑选 + 搜索坐标解析
    private func logicSelftest() -> Bool {
        // 旧尾插：FF00 服务下 FF01 可写、FF02 可通知，另有一个噪声特征
        let cands = [
            LegacyChannel(uuid: "FF01", service: "FF00", canWrite: true, canNotify: false, withResponse: false, withoutResponse: true),
            LegacyChannel(uuid: "FF02", service: "FF00", canWrite: false, canNotify: true, withResponse: false, withoutResponse: false),
            LegacyChannel(uuid: "FF03", service: "FF00", canWrite: true, canNotify: true, withResponse: false, withoutResponse: true)
        ]
        let picked = LegacyPick.pick(cands)
        let legacyOK = picked.write?.uuid == "FF01" && picked.notify?.uuid == "FF02"

        // 只有噪声特征时也不能崩，得挑出能用的
        let noise = [
            LegacyChannel(uuid: "2A00", service: "1800", canWrite: false, canNotify: true, withResponse: false, withoutResponse: false),
            LegacyChannel(uuid: "FFE1", service: "FFE0", canWrite: true, canNotify: true, withResponse: true, withoutResponse: false)
        ]
        let p2 = LegacyPick.pick(noise)
        let noiseOK = p2.write?.uuid == "FFE1" && p2.notify?.uuid == "2A00"

        let dualWrite = LegacyChannel(uuid: "FF02", service: "FF00", canWrite: true,
                                      canNotify: false, withResponse: true, withoutResponse: true)
        let modeNames = LegacyPick.writeOptions(for: dualWrite).map(\.modeName)
        let writeModesOK = modeNames == ["无响应", "有响应"]

        let coordOK = AppModel.parseCoord("23.1291,113.2644") != nil
            && AppModel.parseCoord("23.1291 113.2644") != nil
            && AppModel.parseCoord("广州塔") == nil
            && AppModel.parseCoord("200,300") == nil

        // 旧尾插帧：标准 NMEA 0183，必须 "$…*hh\r\n"，且校验和能被独立算法自校验
        let loc = CLLocation(latitude: 23.113204, longitude: 113.263175)
        let sents = NMEA.standardSentences(for: loc, at: Date(timeIntervalSince1970: 1_700_000_000))
        let heads = sents.compactMap { String(data: $0, encoding: .utf8) }
        let nmeaOK = sents.count == 2
            && sents.allSatisfy { AppModel.validateNMEA($0) }
            && (heads.first?.hasPrefix("$GPGGA,") ?? false)
            && (heads.count > 1 && heads[1].hasPrefix("$GPRMC,"))
            && (heads.allSatisfy { $0.hasSuffix("\r\n") })

        // 坐标系：广州确有数百米偏移，且逆换算必须能回到原点（往返误差 < 1cm）
        let w = GeoFix.gcj2wgs(23.099857, 113.308411)
        let back = GeoFix.wgs2gcj(w.latitude, w.longitude)
        let shiftLat = abs(w.latitude - 23.099857)
        let shiftLon = abs(w.longitude - 113.308411)
        let geoOK = abs(back.latitude - 23.099857) < 1e-7
            && abs(back.longitude - 113.308411) < 1e-7
            && (shiftLat > 0.001 || shiftLon > 0.001)
            && GeoFix.outOfChina(51.5, -0.12)
            && GeoFix.wgs2gcj(51.5, -0.12).latitude == 51.5

        append("自检 旧尾插选道 \(legacyOK ? "通过" : "失败")（期望 FF00/FF01 + FF00/FF02）")
        append("自检 兜底选道 \(noiseOK ? "通过" : "失败")（期望 FFE0/FFE1 写、1800/2A00 通知）")
        append("自检 旧尾插双写模式 \(writeModesOK ? "通过" : "失败")（FF02 先无响应、再有响应）")
        append("自检 坐标解析 \(coordOK ? "通过" : "失败")")
        append("自检 标准NMEA帧 \(nmeaOK ? "通过" : "失败")（GGA+RMC，校验和+CRLF）")
        append(String(format: "自检 坐标纠偏 %@（广州偏移 %.5f,%.5f，往返误差 %.7f,%.7f）",
                      geoOK ? "通过" : "失败", shiftLat, shiftLon,
                      abs(back.latitude - 23.099857), abs(back.longitude - 113.308411)))
        if !nmeaOK {
            append("自检 标准NMEA帧 明细：\(heads.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: " | "))")
        }
        NSLog("%@", "LEOGPS_GATE:LEGACY_\(legacyOK && noiseOK && writeModesOK ? "PASS" : "FAIL")")
        NSLog("%@", "LEOGPS_GATE:SEARCH_\(coordOK ? "PASS" : "FAIL")")
        NSLog("%@", "LEOGPS_GATE:NMEA_STD_\(nmeaOK ? "PASS" : "FAIL")")
        NSLog("%@", "LEOGPS_GATE:GEO_\(geoOK ? "PASS" : "FAIL")")
        return legacyOK && noiseOK && writeModesOK && coordOK && nmeaOK && geoOK
    }

    /// 校验一条标准 NMEA 语句：`$BODY*hh\r\n`，且 hh 等于 BODY 的逐字节异或。
    /// 注意必须按字节判断：Swift 把 "\r\n" 当成**一个** Character，
    /// 用 dropLast(2) 会多砍一个字符，校验和永远对不上。
    static func validateNMEA(_ d: Data) -> Bool {
        let b = [UInt8](d)
        guard b.count > 6,
              b.first == 0x24,                       // '$'
              b[b.count - 2] == 0x0D,                // CR
              b[b.count - 1] == 0x0A else { return false }  // LF
        guard let star = b.lastIndex(of: 0x2A), star > 1, star + 3 <= b.count else { return false }
        guard let given = String(bytes: b[(star + 1)..<(star + 3)], encoding: .ascii) else { return false }
        var x: UInt8 = 0
        for c in b[1..<star] { x ^= c }
        return given.uppercased() == String(format: "%02X", x)
    }

    /// 跑一轮：模拟尾插回 authSuc → App 进入 1Hz 发帧 → 检查帧数/完整性
    private func mockPass(index: Int, maxWrite: Int, done: @escaping (Bool) -> Void) {
        let m = MockDongle(maxWrite: maxWrite)
        mock = m
        authed = false
        loggedFirstFrame = false
        checkedMissing = false
        let label = "第\(index)轮（单包上限 \(maxWrite) 字节）"
        append("【模拟】\(label) 开始，单包上限 \(maxWrite) / 帧长 138 → \(138 > maxWrite ? "分 \(Int(ceil(138.0 / Double(maxWrite)))) 片" : "一次写完")")
        setState(.connecting)

        m.onAuth = { [weak self, weak m] in
            guard let self = self, let m = m else { return }
            self.append("【模拟】尾插回执 authSuc")
            m.write(Data("authSuc".utf8))   // 按协议把 authSuc 回给尾插
            self.authed = true
            self.startGPS(nil)
            self.append("【模拟】握手成功 → 开始每秒发帧")
        }

        setState(.authing)
        let id = "\(Int(Date().timeIntervalSince1970))_leogps"
        append("【模拟】写握手 \(id)")
        m.write(Data(id.utf8))

        DispatchQueue.main.asyncAfter(deadline: .now() + 5.2) { [weak self] in
            guard let self = self else { return }
            self.timer?.invalidate()
            self.timer = nil
            self.authed = false
            let ok = m.frames >= 3 && m.badFrames == 0
            self.append("【模拟】\(label) 结果：收 \(m.frames) 帧 / 坏 \(m.badFrames) 帧 / 写入 \(m.chunks) 次 → \(ok ? "通过" : "失败")")
            if !m.lastFrame.isEmpty {
                self.append("【模拟】末帧 \(m.lastFrame.count) 字节 \(m.lastFrame)")
            }
            done(ok)
        }
    }

    // MARK: 生命周期

    func start() {
        wantRun = true
        requestLocation()
        locManager.startUpdatingLocation()
        UIApplication.shared.isIdleTimerDisabled = true

        // 模拟模式：不走真蓝牙，用内置模拟尾插把整个协议链路跑一遍
        if ProcessInfo.processInfo.arguments.contains("-mockDongle") {
            runMockScenario()
            return
        }

        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil)
        } else if central?.state == .poweredOn {
            beginScan()
        }
    }

    func restart() {
        stop()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { self.start() }
    }

    func stop() {
        wantRun = false
        cancelWatchdogs()
        timer?.invalidate()
        timer = nil
        authed = false
        pendingLBS = nil
        central?.stopScan()
        if let p = target, let c = central {
            c.cancelPeripheralConnection(p)
        }
        target = nil
        clearChannels()
        setState(.idle)
        lastSentCoord = nil
        scanStartedAt = nil
        scanHinted = false
        append("已停止")
    }

    private func clearChannels() {
        chAuthWrite = nil
        chAuthNotify = nil
        chGPS = nil
        legacyWrite = nil
        legacyNotify = nil
        legacyChannels = []
        legacyMap = [:]
        pendingServices = 0
        finishedDiscovery = false
        handshakeSent = false
        notifiedOnce = []
        loggedMtu = false
        loggedLegacyFrame = false
        writeDrop = 0
        legacyRxCount = 0
        legacyWriteCandidates = []
        legacyWriteIndex = 0
        legacyChannelTries = 0
        legacyActive = false
        legacyChannelName = ""
        checkedMissing = false
    }

    private func cancelWatchdogs() {
        scanWatchdog?.cancel(); scanWatchdog = nil
        discoverWatchdog?.cancel(); discoverWatchdog = nil
        authFallback?.cancel(); authFallback = nil
        connectWatchdog?.cancel(); connectWatchdog = nil
        legacyFallback?.cancel(); legacyFallback = nil
    }

    // MARK: 手动选点

    /// 实际要发送的坐标：手动模式用手选点，否则用手机定位
    var effectiveLocation: CLLocation? {
        if manualMode, let c = manualCoord {
            return CLLocation(latitude: c.latitude, longitude: c.longitude)
        }
        return lastLocation
    }

    /// 手机上最后一次真实定位（供「定位」按钮把地图飞回去）
    var lastKnownCoord: CLLocationCoordinate2D? { lastLocation?.coordinate }

    /// 真正下发给尾插的坐标：选点是 GCJ-02，尾插坐标会被系统当 WGS-84 再纠偏，
    /// 所以先转成 WGS-84，系统加偏后正好落回选点。
    private func outbound(_ loc: CLLocation) -> CLLocation {
        guard geoFix else { return loc }
        let c = loc.coordinate
        let w = GeoFix.gcj2wgs(c.latitude, c.longitude)
        return CLLocation(latitude: w.latitude, longitude: w.longitude)
    }

    /// 系统给回来的坐标 → 换算成"其他地图上会显示的位置"（GCJ-02）
    private func displayCoord(_ loc: CLLocation) -> CLLocation {
        guard geoFix else { return loc }
        let c = loc.coordinate
        let g = GeoFix.wgs2gcj(c.latitude, c.longitude)
        return CLLocation(latitude: g.latitude, longitude: g.longitude)
    }

    func setManualMode(_ on: Bool) {
        manualMode = on
        if on {
            if manualCoord == nil { manualCoord = lastLocation?.coordinate }
            append("已切换到手动选点")
        } else {
            append("已切换回跟随手机定位")
        }
        sysSwitch = .unknown
        sysDelta = -1
        refreshCoordText()
        DispatchQueue.main.async { self.evaluateSystemSwitch(immediate: true) }
        sendBurst()
    }

    func pickManual(_ c: CLLocationCoordinate2D) {        manualCoord = c
        manualMode = true
        // 坐标一变就重新验真，否则会显示上一次的结论
        sysSwitch = .unknown
        sysDelta = -1
        refreshCoordText()
        append(String(format: "手选坐标 %.6f, %.6f", c.latitude, c.longitude))
        DispatchQueue.main.async { self.evaluateSystemSwitch(immediate: true) }
        sendBurst()
    }

    func useCurrentAsManual() {
        guard let loc = lastLocation else {
            append("还没拿到手机定位，稍等")
            return
        }
        pickManual(loc.coordinate)
    }

    /// 用地图当前中心点作为发送坐标（拖动地图后点这个，不依赖点击手势）
    func useMapCenter() {
        guard let c = mapCenter else {
            append("地图还没准备好，稍等")
            return
        }
        pickManual(c)
    }

    /// 切换坐标系纠偏后：重新验真 + 立刻重发，免得拿着旧结论骗自己
    func applyCoordSysChange() {
        sysSwitch = .unknown
        sysDelta = -1
        loggedFirstFrame = false
        loggedLegacyFrame = false
        refreshCoordText()
        append(geoFix ? "坐标系：国内纠偏开（下发前转 WGS-84，地图上才对得上）"
                      : "坐标系：原样直发（不做换算）")
        DispatchQueue.main.async { self.evaluateSystemSwitch(immediate: true) }
        sendBurst()
    }

    // MARK: 地图搜索

    /// 支持两种输入：`23.1291,113.2644` 直接解析成坐标；其它当地名搜 Apple 地图 POI
    func search() {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }

        if let c = AppModel.parseCoord(q) {
            let hit = PlaceHit(title: String(format: "%.6f, %.6f", c.latitude, c.longitude),
                               subtitle: "坐标", lat: c.latitude, lon: c.longitude)
            searchResults = [hit]
            searchHint = "已识别为坐标"
            applySearchResult(hit)
            return
        }

        searching = true
        searchHint = "搜索中…"
        searchResults = []
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = q
        // 优先在当前位置附近找，找不到再全国范围
        if let c = lastLocation?.coordinate ?? manualCoord {
            req.region = MKCoordinateRegion(center: c, latitudinalMeters: 60_000, longitudinalMeters: 60_000)
        }
        MKLocalSearch(request: req).start { [weak self] (resp: MKLocalSearch.Response?, err: Error?) in
            guard let self = self else { return }
            DispatchQueue.main.async {
                self.searching = false
                if let err = err {
                    self.searchHint = "搜索失败：\(err.localizedDescription)"
                    return
                }
                let items = (resp?.mapItems ?? []).prefix(12).map { it -> PlaceHit in
                    let c = it.placemark.coordinate
                    let sub = [it.placemark.locality, it.placemark.subLocality, it.placemark.thoroughfare]
                        .compactMap { $0 }.joined(separator: " ")
                    return PlaceHit(title: it.name ?? "未命名", subtitle: sub, lat: c.latitude, lon: c.longitude)
                }
                self.searchResults = Array(items)
                self.searchHint = items.isEmpty ? "没搜到，换个关键词试试" : "\(items.count) 个结果"
            }
        }
    }

    /// 选中搜索结果：飞到该点 + 直接作为发送坐标
    func applySearchResult(_ h: PlaceHit) {
        let c = CLLocationCoordinate2D(latitude: h.lat, longitude: h.lon)
        mapFocus = c
        mapFocusToken += 1
        mapCenter = c
        pickManual(c)
        append("搜索选点 \(h.title) → \(String(format: "%.6f, %.6f", h.lat, h.lon))")
    }

    /// "23.1291,113.2644" / "23.1291 113.2644" / 带方向的写法
    static func parseCoord(_ s: String) -> CLLocationCoordinate2D? {
        let t = s.replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: " ", with: ",")
            .replacingOccurrences(of: "；", with: ",")
        let parts = t.split(separator: ",").map { String($0) }.filter { !$0.isEmpty }
        guard parts.count == 2,
              let a = Double(parts[0]), let b = Double(parts[1]),
              abs(a) <= 90, abs(b) <= 180 else { return nil }
        return CLLocationCoordinate2D(latitude: a, longitude: b)
    }

    /// 用最近一次系统定位采样，判断系统定位有没有被尾插接管
    ///
    /// `immediate = true` 表示「刚改完坐标，手里只有改之前的旧采样」。
    /// 这种旧采样差得远是正常的（新坐标还没生效），不能据此宣告"未接管"，
    /// 否则界面上会出现「未接管 → 已接管」的打脸跳变。
    private func evaluateSystemSwitch(immediate: Bool = false) {
        guard manualMode, let m = manualCoord, let loc = lastLocation else { return }
        // 比的是"其他地图上会显示的位置"：系统给的是 WGS-84，得先转回 GCJ-02
        let shown = displayCoord(loc)
        let target = CLLocation(latitude: m.latitude, longitude: m.longitude)
        let d = target.distance(from: shown)
        sysDelta = d

        let s: SysSwitch
        if d < 25 {
            s = .effective
        } else if immediate {
            // 旧采样不足为凭，等系统真正投递新位置再下结论
            s = sysSwitch.isGreen ? .effective : .checking
        } else if d > 60 {
            s = .notEffective
        } else {
            s = sysSwitch == .unknown ? .checking : sysSwitch
        }

        guard s != sysSwitch else { return }
        let was = sysSwitch
        sysSwitch = s
        if s == .effective {
            // 生效的这一刻给个明显的"挪过去"动画
            landCoord = m
            landToken += 1
        }
        switch s {
        case .effective:
            append("✅ 系统定位已接管，其他地图也会显示新位置")
        case .notEffective:
            if was == .effective || Date().timeIntervalSince(lastSysLogAt) > 10 {
                append("系统定位仍是真实位置（差 \(Int(d)) 米），还没接管")
                lastSysLogAt = Date()
            }
        case .checking:
            if was == .effective { append("等待系统反馈…") }
        case .unknown:
            break
        }
    }

    private func refreshCoordText() {
        guard let loc = effectiveLocation else { return }
        latText = String(format: "%.6f", loc.coordinate.latitude)
        lonText = String(format: "%.6f", loc.coordinate.longitude)
        sendingText = String(format: "%.6f, %.6f", loc.coordinate.latitude, loc.coordinate.longitude)
    }

    // MARK: 日志与剪贴板

    /// 把整段日志写进系统剪贴板，供用户直接粘贴到聊天工具
    func copyLogToClipboard(silent: Bool = false) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.copyLogToClipboard(silent: silent) }
            return
        }
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let head = "LeoGPS v\(ver) | 状态=\(state.rawValue) | 设备=\(deviceName)"
            + " | 已发=\(sentCount) | 坐标=\(latText),\(lonText) | 日志\(logLines.count)行"
        let text = ([head, "--------------------------------"] + logLines).joined(separator: "\n")
        UIPasteboard.general.string = text
        copyTip = "已复制 \(text.count) 字"
        if !silent { append("已复制日志到剪贴板（\(text.count) 字），去聊天窗口粘贴") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) { [weak self] in
            guard let self = self else { return }
            if self.copyTip.hasPrefix("已复制") { self.copyTip = "" }
        }
    }

    /// 有新日志时防抖 3 秒再复制，避免每条都写剪贴板
    private func scheduleAutoCopy() {
        guard autoCopy else { return }
        copyDebounce?.cancel()
        let w = DispatchWorkItem { [weak self] in
            self?.copyLogToClipboard(silent: true)
        }
        copyDebounce = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }

    /// 切到后台（比如去微信）时立刻把最新日志放进剪贴板
    func appDidEnterBackground() {
        copyLogToClipboard(silent: true)
    }

    // MARK: 强制连接

    /// 用户点设备列表某一行 —— 不做名称匹配，直接连
    func connectTo(_ d: SeenDevice) {
        guard let central = central else {
            append("蓝牙还没就绪，稍等")
            return
        }
        blocked.removeValue(forKey: d.id)
        guard let p = central.retrievePeripherals(withIdentifiers: [d.id]).first else {
            append("\(d.name.isEmpty ? "该设备" : d.name) 已不在范围内，重新扫描")
            restart()
            return
        }
        append("手动指定连接：\(d.name.isEmpty ? "(无名)" : d.name)")
        connectNow(central, p, name: d.name, rssi: NSNumber(value: d.rssi))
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
        let now = Date()
        if scanStartedAt == nil { scanStartedAt = now }
        blocked = blocked.filter { now.timeIntervalSince($0.value) < 20 }
        // 不要开 AllowDuplicates：每台设备只上报一次就够用来连接，
        // 开了以后每秒几十次回调 + 全屏重算，会把主队列堵住，连接回调跟着卡。
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        scanCycle += 1
        if scanCycle == 1 {
            append("开始扫描…")
        } else {
            appendDetail("重新扫描（第 \(scanCycle) 轮，已见 \(devices.count) 台）")
        }

        // 扫了 15 秒还没找到尾插，给一次明确提示，别再无限静默重扫
        if let s = scanStartedAt, now.timeIntervalSince(s) > 15, !scanHinted {
            scanHinted = true
            append("⚠️ 15 秒没看到 Leo/LBS：尾插插紧了吗？原版 Nnzs 是否还连着（同一尾插只能被一个 App 占用）？")
        }

        scanWatchdog?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, self.wantRun, self.target == nil else { return }
            self.central?.stopScan()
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
        scheduleAutoCopy()
    }

    /// 只有打开「详细」才写的日志：广播包、逐帧十六进制、设备清单
    func appendDetail(_ line: String) {
        guard verbose else { return }
        append(line)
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
        if let t = blocked[peripheral.identifier], Date().timeIntervalSince(t) < 20 { return }

        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name
            ?? ""
        let upper = name.uppercased()

        let advServices = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let advStr = advServices.map { $0.uuidString.uppercased() }.joined(separator: ",")
        let hasAdvKey = advStr.contains(Leo.advKey) || advStr.contains(Leo.svcGPSKey)

        let rssiInt = RSSI.intValue
        let firstTime = !seenLogged.contains(peripheral.identifier)

        // 设备列表：首次出现才新增，之后最多 1 秒刷一次信号强度。
        // 广播包每秒几十条，每次改数组都会触发整屏重算 —— 刷太快会把主队列堵死，
        // 连接回调跟着延迟，表现就是一直卡在「连接中」。
        if let idx = devices.firstIndex(where: { $0.id == peripheral.identifier }) {
            if Date().timeIntervalSince(lastDevicesRefresh) > 1.0 {
                lastDevicesRefresh = Date()
                var d = devices[idx]
                d.rssi = rssiInt
                d.lastSeen = Date()
                if d.name.isEmpty, !name.isEmpty { d.name = name }
                if d.services.isEmpty, !advStr.isEmpty { d.services = advStr }
                devices[idx] = d
            }
        } else {
            devices.append(SeenDevice(id: peripheral.identifier, name: name, rssi: rssiInt,
                                      services: advStr, lastSeen: Date()))
            lastDevicesRefresh = Date()
            if devices.count > 20 { devices.removeFirst(devices.count - 20) }
        }

        let isLeo = upper.contains("LEO") || hasAdvKey
        let isLBS = upper.contains("LBS") && !isLeo

        // 日志只留有用的：非尾插设备只在「详细」模式下才记
        if firstTime {
            seenLogged.insert(peripheral.identifier)
            if seenLogged.count > 200 { seenLogged.removeAll() }
            var extra = ""
            if let mf = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data, !mf.isEmpty {
                extra = " 厂商=" + mf.prefix(12).map { String(format: "%02X", $0) }.joined()
            }
            let label = name.isEmpty ? "(无名)" : name
            if isLeo || isLBS {
                append("看到尾插 \(label) \(rssiInt)dBm 服务=[\(advStr)]\(extra)")
            } else {
                appendDetail("其他设备 \(label) \(rssiInt)dBm 服务=[\(advStr)]\(extra)")
            }
        }

        if isLeo {
            connectNow(central, peripheral, name: name, rssi: RSSI)
        } else if isLBS {
            if pendingLBS == nil {
                pendingLBS = (peripheral, name, RSSI)
                append("看到旧尾插 \(name.isEmpty ? "(无名)" : name)，等 2.5 秒看有没有 Leo")
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                    guard let self = self, self.wantRun, self.target == nil else { return }
                    if let p = self.pendingLBS {
                        self.pendingLBS = nil
                        self.connectNow(central, p.0, name: p.1, rssi: p.2)
                    }
                }
            }
        }
    }

    private func connectNow(_ central: CBCentralManager, _ peripheral: CBPeripheral,
                            name: String, rssi: NSNumber) {
        scanWatchdog?.cancel()
        pendingLBS = nil
        scanStartedAt = nil
        scanHinted = false
        central.stopScan()
        target = peripheral
        peripheral.delegate = self
        checkedMissing = false
        deviceName = name.isEmpty ? "(未知设备)" : name
        setState(.connecting)
        append("发现 \(deviceName)  \(rssi) dBm，正在连接")
        central.connect(peripheral, options: nil)

        // 连接超时兜底：iOS 的连接请求没有超时，卡住就一直卡在「连接中」
        connectWatchdog?.cancel()
        let cw = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self = self, let p = peripheral, self.target === p else { return }
            guard self.state == .connecting else { return }
            self.append("⚠️ 连接 8 秒没连上，取消重试（尾插是否插好？是否被别的 App 占着？）")
            self.central?.cancelPeripheralConnection(p)
            self.target = nil
            self.clearChannels()
            self.blocked[p.identifier] = Date()
            if self.wantRun {
                self.setState(.waiting)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.beginScan() }
            }
        }
        connectWatchdog = cw
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: cw)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectWatchdog?.cancel()
        append("已连接，开始发现全部服务")
        setState(.authing)
        peripheral.discoverServices(nil)

        discoverWatchdog?.cancel()
        let w = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self = self, let p = peripheral, self.target === p else { return }
            if self.chGPS == nil || self.chAuthWrite == nil {
                self.append("8 秒没找齐特征，断开重试")
                self.blocked[p.identifier] = Date()
                self.central?.cancelPeripheralConnection(p)
            }
        }
        discoverWatchdog = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: w)
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        connectWatchdog?.cancel()
        append("连接失败：\(error?.localizedDescription ?? "未知")")
        blocked[peripheral.identifier] = Date()
        scanWatchdog?.cancel()
        target = nil
        clearChannels()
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
        cancelWatchdogs()
        clearChannels()
        target = nil
        append("连接已断开 \(error?.localizedDescription ?? "")")
        if wantRun {
            setState(.waiting)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.beginScan() }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let e = error {
            append("发现服务失败：\(e.localizedDescription)")
            return
        }
        guard let services = peripheral.services, !services.isEmpty else {
            append("没发现任何服务")
            return
        }
        append("发现服务 \(services.count) 个")
        appendDetail("服务列表：\(services.map { $0.uuid.uuidString }.joined(separator: " | "))")
        pendingServices = services.count
        finishedDiscovery = false
        for s in services {
            peripheral.discoverCharacteristics(nil, for: s)
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        if pendingServices > 0 { pendingServices -= 1 }
        if let e = error {
            append("服务 \(service.uuid.uuidString) 特征失败：\(e.localizedDescription)")
            if pendingServices == 0 { finishDiscovery(peripheral) }
            return
        }
        guard let chars = service.characteristics, !chars.isEmpty else {
            if pendingServices == 0 { finishDiscovery(peripheral) }
            return
        }
        let shortChars = chars.map { String($0.uuid.uuidString.prefix(8)) }.joined(separator: ",")
        appendDetail("特征 \(String(service.uuid.uuidString.prefix(8)))：\(shortChars)")

        for c in chars {
            let u = c.uuid.uuidString.uppercased()
            if u.contains(Leo.chAuthWriteKey) { chAuthWrite = c }
            else if u.contains(Leo.chAuthNotifyKey) { chAuthNotify = c }
            else if u.contains(Leo.chGPSKey) {
                chGPS = c
                // 必须走「有响应写」：原版 Nnzs 就是 Write Request。
                // 无响应写虽然属性上支持，但 138 字节一拆片，中间丢一片整帧就作废，
                // 表现就是「握手成功、每秒都在发、系统定位纹丝不动」。
                gpsWriteType = c.properties.contains(.write) ? .withResponse : .withoutResponse
            }
            // 旧尾插没有 21E1/32E1，先把所有可写/可通知特征收进候选池
            // （Leo 新协议自己的特征要排除，否则会拿握手通道当 GPS 通道写帧）
            let isLeoChar = u.contains(Leo.chAuthWriteKey) || u.contains(Leo.chAuthNotifyKey) || u.contains(Leo.chGPSKey)
            if !isLeoChar {
                let ch = LegacyChannel(uuid: String(u.prefix(8)),
                                       service: String(service.uuid.uuidString.uppercased().prefix(8)),
                                       canWrite: c.properties.contains(.write) || c.properties.contains(.writeWithoutResponse),
                                       canNotify: c.properties.contains(.notify) || c.properties.contains(.indicate),
                                       withResponse: c.properties.contains(.write),
                                       withoutResponse: c.properties.contains(.writeWithoutResponse))
                if ch.canWrite || ch.canNotify, !legacyChannels.contains(where: { $0.uuid == ch.uuid && $0.service == ch.service }) {
                    legacyChannels.append(ch)
                    legacyMap[ch.uuid + "@" + ch.service] = c
                }
            }
        }

        subscribeIfNeeded(peripheral, chAuthNotify)

        // 通知通道订好了再握手，否则 authSuc 会打在订阅之前，白丢一次
        if chAuthWrite != nil && chAuthNotify != nil && !authed {
            handshakeOnce(peripheral)
        }
        if pendingServices == 0 { finishDiscovery(peripheral) }
    }

    private func subscribeIfNeeded(_ peripheral: CBPeripheral, _ c: CBCharacteristic?) {
        guard let c = c, !notifiedOnce.contains(c.uuid) else { return }
        notifiedOnce.insert(c.uuid)
        peripheral.setNotifyValue(true, for: c)
        append("已订阅 \(String(c.uuid.uuidString.prefix(8))) 通知")
    }

    /// 全部服务的特征都到齐后跑一次：判断走新协议（21E1/32E1）还是旧协议（FF00 系）
    private func finishDiscovery(_ peripheral: CBPeripheral) {
        guard !finishedDiscovery else { return }
        finishedDiscovery = true
        checkedMissing = true

        if chGPS != nil && chAuthWrite != nil {
            append("三个通道齐了，协议匹配（新尾插）")
            // 有些固件不带 21E2，这时在特征收齐后再补握手
            if chAuthNotify == nil && !authed { handshakeOnce(peripheral) }
            // authSuc may arrive before the last service's characteristics.
            // Start only once, after discovery has established the full route.
            if authed { startGPS(peripheral) }
            return
        }

        // 走到这里说明不是 Leo 新协议。旧尾插必须把真实 UUID 落到日志里，
        // 否则永远没法适配 —— 这条不受「详细」开关限制。
        let dump = legacyChannels
            .map { "\($0.service)/\($0.uuid)\($0.canWrite ? " W" : "")\($0.canNotify ? " N" : "")" }
            .joined(separator: "  ")
        legacyUuidDump = dump
        append("这台设备不是 Leo 新协议，特征清单：\(dump.isEmpty ? "（无可用特征）" : dump)")

        if (peripheral.name ?? deviceName).localizedCaseInsensitiveContains("LBS") {
            append("MFi 状态检查：已通过 BLE 发现服务；当前 GATT 未提供认证有效期字段，无法判定旧尾插的 MFi 认证是否过期（BLE 连接成功不等于 MFi 认证通过）")
        }

        if chGPS == nil { append("没有 32E1（新协议 GPS 通道）") }
        if chAuthWrite == nil { append("没有 21E1（新协议握手通道）") }

        let picked = LegacyPick.pick(legacyChannels)
        // 可写通道全部排队：透传模块若 FF02 不通，还能一键换 FF03 / AE01
        let sortedChannels = legacyChannels
            .filter { $0.canWrite }
            .sorted { legacyRank($0) < legacyRank($1) }
        legacyWriteCandidates = sortedChannels.flatMap { LegacyPick.writeOptions(for: $0) }
        legacyWriteIndex = 0
        if let w = picked.write {
            legacyWriteIndex = legacyWriteCandidates.firstIndex(where: {
                $0.channel.uuid == w.uuid && $0.channel.service == w.service
            }) ?? 0
            if !legacyWriteCandidates.isEmpty {
                let option = legacyWriteCandidates[legacyWriteIndex]
                legacyWrite = legacyMap[option.channel.uuid + "@" + option.channel.service]
                gpsWriteType = option.writeType
            }
            legacyActive = true
            legacyChannelName = "\(w.service)/\(w.uuid)"
            append("旧尾插模式：用 \(w.service)/\(w.uuid) 发数据")
            append("旧尾插帧格式：标准 NMEA 0183（GGA + RMC，带校验和与 CRLF）")
        } else {
            append("⚠️ 没有找到可写特征，发不了定位")
        }
        if let n = picked.notify {
            legacyNotify = legacyMap[n.uuid + "@" + n.service]
            subscribeIfNeeded(peripheral, legacyNotify)
        }
        if !legacyWriteCandidates.isEmpty {
            let option = legacyWriteCandidates[legacyWriteIndex]
            append("旧尾插写入方式：\(option.modeName)（每句完整写入）")
        }
        if legacyWrite != nil {
            authed = true      // 旧尾插没有握手，直接发
            startGPS(peripheral)
            scheduleLegacyFallback()   // 自动兼容：这条通道不通就静默换下一条
        }
    }

    /// 旧尾插写通道优先级：FF00/FF02（透传下行）→ FF00/FF03（配置/备用）→ AE00/AE01 → 其它
    private func legacyRank(_ c: LegacyChannel) -> Int {
        if c.service.hasSuffix("FF00") && c.uuid.hasSuffix("FF02") { return 0 }
        if c.service.hasSuffix("FF00") && c.uuid.hasSuffix("FF03") { return 1 }
        if c.service.hasSuffix("AE00") && c.uuid.hasSuffix("AE01") { return 2 }
        if c.service.hasSuffix("FF00") { return 3 }
        return 4
    }

    /// 换一个旧尾插写通道。silent = 自动兜底时只写详细日志，不打扰用户
    func cycleLegacyChannel(silent: Bool = false) {
        guard !legacyWriteCandidates.isEmpty else { return }
        legacyWriteIndex = (legacyWriteIndex + 1) % legacyWriteCandidates.count
        let option = legacyWriteCandidates[legacyWriteIndex]
        let c = option.channel
        legacyWrite = legacyMap[c.uuid + "@" + c.service]
        gpsWriteType = option.writeType
        legacyChannelName = "\(c.service)/\(c.uuid)"
        loggedMtu = false
        loggedLegacyFrame = false
        if silent {
            append("旧尾插 20 秒没被采纳，自动改用 \(c.service)/\(c.uuid)（\(option.modeName)写）")
        } else {
            append("旧尾插：改用 \(c.service)/\(c.uuid)（\(option.modeName)写）发送")
        }
        sendOneFrame(forceLog: true)
    }

    /// 旧尾插自动兼容：静默看 20 秒，系统定位还没动就换下一个写通道。
    /// 不能拿「有没有回传」当判据 —— 透传模块常回心跳，会把兜底永久卡死在第一条通道上。
    private func scheduleLegacyFallback() {
        legacyFallback?.cancel()
        guard legacyWriteCandidates.count > 1 else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            guard self.legacyWrite != nil, self.target != nil, self.timer != nil else { return }
            // 真的生效了就停手
            guard !self.sysSwitch.isGreen else { return }
            if self.legacyChannelTries >= self.legacyWriteCandidates.count * 2 { return }
            self.legacyChannelTries += 1
            self.cycleLegacyChannel(silent: true)
            self.scheduleLegacyFallback()
        }
        legacyFallback = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: w)
    }

    private func handshakeOnce(_ peripheral: CBPeripheral) {
        guard !handshakeSent else { return }
        handshakeSent = true
        handshake(peripheral)
    }

    private func handshake(_ peripheral: CBPeripheral) {
        guard let c = chAuthWrite else { return }
        let id = "\(Int(Date().timeIntervalSince1970))_leogps"
        peripheral.writeValue(Data(id.utf8), for: c, type: .withResponse)
        append("发送握手 \(id)")

        authFallback?.cancel()
        let w = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self = self, let p = peripheral, !self.authed, self.chGPS != nil else { return }
            self.append("没等到 authSuc，直接开始发送")
            self.authed = true
            if self.finishedDiscovery { self.startGPS(p) }
        }
        authFallback = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: w)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard let data = characteristic.value else { return }
        let hex = data.map { String(format: "%02X", $0) }.joined()
        let text = String(data: data, encoding: .utf8) ?? ""
        if text.contains("authSuc") {
            append("尾插回执 authSuc")
        } else {
            appendDetail("回执[\(String(characteristic.uuid.uuidString.prefix(8)))] \(text) (\(hex))")
        }

        // 旧尾插：模块有回传才说明下行被它吃进去了；回传内容还能看出它是纯透传还是自己吐 NMEA
        if let ln = legacyNotify, characteristic.uuid == ln.uuid {
            legacyRxCount += 1
            if legacyRxCount <= 3 {
                let asc = String(data: data.prefix(48), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                append("旧尾插回传 \(data.count) 字节：\(asc.isEmpty ? hex.prefix(60).description : asc)")
            }
        }

        if !authed, text.contains("authSuc") {
            authed = true
            authFallback?.cancel()
            if let c = chAuthWrite {
                peripheral.writeValue(Data("authSuc".utf8), for: c, type: .withResponse)
            }
            setState(.running)
            if finishedDiscovery {
                startGPS(peripheral)
            } else {
                append("收到握手回执，等待服务发现完成")
            }
        }
    }

    /// 写回执：帧被蓝牙层拒收会在这里报错，必须记下来（"发了但没生效"就看这个数字）
    func peripheral(_ peripheral: CBPeripheral,
                    didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard let e = error else { return }
        let n = writeFail + 1
        DispatchQueue.main.async { self.writeFail = n }
        if n <= 5 || n % 30 == 0 {
            append("⚠️ 写入失败第 \(n) 次：\(e.localizedDescription)（通道 \(String(characteristic.uuid.uuidString.prefix(8)))）")
        }
    }

    private func startGPS(_ peripheral: CBPeripheral?) {
        guard timer == nil else { return }
        guard chGPS != nil || legacyWrite != nil || mock != nil else {
            append("没有 GPS 数据通道，等下一次")
            return
        }
        discoverWatchdog?.cancel()
        let writeType = gpsWriteType
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.sendOneFrame()
        }
        setState(.running)
        if mock != nil {
            append("开始发送定位（模拟尾插，每秒 1 条）")
        } else if chGPS == nil, legacyWrite != nil {
            append("开始发送定位（旧尾插通道，每秒 1 条，\(writeType == .withoutResponse ? "无响应" : "有响应")写）")
        } else {
            append("开始发送定位（每秒 1 条，\(writeType == .withoutResponse ? "无响应" : "有响应")写）")
        }
        // 握手成功立即补一帧，别让设备干等第一个整秒
        if mock == nil { sendOneFrame() }
    }

    /// 发一帧当前坐标；坐标变化时打日志（限流，避免 GPS 抖动刷屏）
    private func sendOneFrame(forceLog: Bool = false) {
        if let m = mock {
            sendMockFrame(m, forceLog: forceLog)
            return
        }
        guard let p = target, let ch = (chGPS ?? legacyWrite) else { return }
        guard let loc = effectiveLocation else {
            append("还没有定位，先不发")
            return
        }
        let c = loc.coordinate
        var moved = true
        if let prev = lastSentCoord {
            let meters = hypot((c.latitude - prev.latitude) * 111_000,
                               (c.longitude - prev.longitude) * 102_000)
            moved = meters > 5
        }
        let shouldLog = forceLog || lastSentCoord == nil || (moved && Date().timeIntervalSince(lastLogAt) > 4)
        if shouldLog {
            append(String(format: "发送坐标 %.6f, %.6f", c.latitude, c.longitude))
            lastLogAt = Date()
        }
        lastSentCoord = c
        DispatchQueue.main.async {
            self.sendingText = String(format: "%.6f, %.6f", c.latitude, c.longitude)
        }

        // 旧尾插是串口透传：必须一条一条发完整 NMEA 语句（带校验和 + CRLF）。
        // 发 Leo 那种无换行拼接帧，后级 GPS 芯片永远断不了句，全部当噪声丢弃。
        if chGPS == nil, legacyWrite != nil {
            let sentences = NMEA.standardSentences(for: outbound(loc), at: Date())
            if !loggedLegacyFrame {
                loggedLegacyFrame = true
                let first = sentences.first ?? Data()
                appendDetail("旧尾插首句 \(first.count) 字节：\(String(data: first, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")")
            }
            for s in sentences { writeFrame(s, on: p, ch: ch) }
            DispatchQueue.main.async { self.sentCount += 1 }
            return
        }

        let data = NMEA.frame(for: outbound(loc), at: Date())
        if !loggedFirstFrame {
            loggedFirstFrame = true
            let head = data.prefix(24).map { String(format: "%02X", $0) }.joined(separator: " ")
            appendDetail("首帧 \(data.count) 字节，开头：\(head)")
            if geoFix {
                let o = outbound(loc).coordinate
                appendDetail(String(format: "坐标换算：选点 %.6f,%.6f → 下发(WGS84) %.6f,%.6f",
                                    loc.coordinate.latitude, loc.coordinate.longitude, o.latitude, o.longitude))
            }
        }
        writeFrame(data, on: p, ch: ch)
        DispatchQueue.main.async { self.sentCount += 1 }
    }

    /// 按蓝牙单包上限分片写（138 字节 > MTU 时，整包写会被直接拒收 —— 这是"发了没生效"的头号原因）
    private func writeFrame(_ data: Data, on p: CBPeripheral, ch: CBCharacteristic) {
        // 无响应写有发送缓冲，满了继续写会静默丢包 → 丢掉半条语句，芯片就整句作废
        if gpsWriteType == .withoutResponse && !p.canSendWriteWithoutResponse {
            writeDrop += 1
            if writeDrop == 1 || writeDrop % 20 == 0 {
                appendDetail("发送缓冲满，已跳过 \(writeDrop) 帧（无响应写丢包会毁掉整条 NMEA 语句）")
            }
            return
        }
        let maxLen = p.maximumWriteValueLength(for: gpsWriteType)
        if !loggedMtu {
            loggedMtu = true
            // 这条必须留在普通日志里：发了上百条却没生效，第一嫌疑就是帧被拆片丢了
            append("单包上限 \(maxLen) 字节，帧长 \(data.count) 字节 → \(data.count > maxLen ? "分 \(Int(ceil(Double(data.count) / Double(max(maxLen, 1))))) 片" : "一次写完")")
        }
        if maxLen <= 0 || data.count <= maxLen {
            p.writeValue(data, for: ch, type: gpsWriteType)
            return
        }
        let bytes = [UInt8](data)
        var off = 0
        while off < bytes.count {
            let end = min(off + maxLen, bytes.count)
            p.writeValue(Data(bytes[off..<end]), for: ch, type: gpsWriteType)
            off = end
        }
    }

    /// 模拟模式下走同一条组帧/分片逻辑，只是写入目标是内置模拟尾插
    private func sendMockFrame(_ m: MockDongle, forceLog: Bool) {
        let loc = effectiveLocation ?? CLLocation(latitude: 22.543099, longitude: 114.057868)
        let c = loc.coordinate
        let data = NMEA.frame(for: loc, at: Date())
        if !loggedFirstFrame {
            loggedFirstFrame = true
            let head = data.prefix(24).map { String(format: "%02X", $0) }.joined(separator: " ")
            appendDetail("首帧 \(data.count) 字节，开头：\(head)")
        }
        let bytes = [UInt8](data)
        var off = 0
        while off < bytes.count {
            let end = min(off + max(m.maxWrite, 1), bytes.count)
            m.write(Data(bytes[off..<end]))
            off = end
        }
        DispatchQueue.main.async {
            self.sendingText = String(format: "%.6f, %.6f", c.latitude, c.longitude)
            self.sentCount += 1
        }
    }

    /// 坐标改动后连发 3 帧（间隔 0.2 秒），让尾插更快接受新位置，不用等下一秒
    private func sendBurst(_ n: Int = 3) {
        guard timer != nil else { return }
        for i in 0..<n {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.2) { [weak self] in
                guard let self = self, self.timer != nil else { return }
                self.sendOneFrame(forceLog: i == 0)
            }
        }
    }

    /// 选点变化后立刻发一帧，不用等下一秒
    private func sendImmediately() {
        guard timer != nil else { return }
        sendOneFrame(forceLog: true)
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
            append("定位被拒绝")
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        lastLocation = loc
        DispatchQueue.main.async {
            let shown = self.displayCoord(loc).coordinate
            self.actualLocationText = String(format: "%.6f, %.6f", shown.latitude, shown.longitude)
            // 验真：手动模式下，如果系统投递给 App 的定位已经变成手选坐标，
            // 说明尾插已经接管了系统定位 —— 这时别的 App / 地图也会跟着变。
            self.evaluateSystemSwitch()
            guard !self.manualMode else { return }
            self.latText = String(format: "%.6f", loc.coordinate.latitude)
            self.lonText = String(format: "%.6f", loc.coordinate.longitude)
            self.sendingText = String(format: "%.6f, %.6f", loc.coordinate.latitude, loc.coordinate.longitude)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        append("定位失败：\(error.localizedDescription)")
    }
}
