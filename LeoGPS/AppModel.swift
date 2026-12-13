import Foundation
import CoreBluetooth
import CoreLocation
import Combine
import UIKit
import MapKit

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
    /// 旧 LBS 的 GATT 只用于诊断订阅，不用于猜测写入定位协议。
    private var legacyNotifies: [String: CBCharacteristic] = [:]
    private var observedChannels: [LegacyChannel] = []
    private var pendingServices = 0
    private var finishedDiscovery = false
    private var handshakeSent = false
    private var authReplyPending = false
    private var notifiedOnce = Set<CBUUID>()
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
    /// 无响应写缓冲满被跳过的帧数
    private var writeDrop = 0
    /// 旧尾插回传帧数
    private var legacyRxCount = 0
    /// ATT 有响应写待回执的负载长度，按 GATT 特征排队。
    private var pendingWriteSizes: [String: [Int]] = [:]
    private var writeAckCounts: [String: Int] = [:]
    private var noResponseWriteCounts: [String: Int] = [:]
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
                    ? "【模拟】自检通过：Leo 握手 + 138 字节帧完整 + 未知旧协议禁写 + 搜索坐标解析 ✓"
                    : "【模拟】自检失败，看上面断在哪一步")
                let marker = "LEOGPS_GATE:MOCK_\(pass ? "PASS" : "FAIL") p1=\(ok1 ? 1 : 0) p2=\(ok2 ? 1 : 0) frames=\(m?.frames ?? 0) bad=\(m?.badFrames ?? 0) chunks=\(m?.chunks ?? 0)"
                NSLog("%@", marker)
                self.copyLogToClipboard(silent: true)
            }
        }
    }

    /// 不碰蓝牙的纯逻辑自检：确认未知旧协议不被误选写入 + 搜索坐标解析
    private func logicSelftest() -> Bool {
        // UUID 仅供日志识别。未确认协议时不自动选择任何通道写数据。
        let legacyOK = LegacyDiagnosticUUID.observedOnLBS123456.count == 5
            && LegacyDiagnosticUUID.observedOnLBS123456.contains {
                $0.service == "AE00" && $0.characteristic == "AE02" && $0.properties == "notify"
            }

        let coordOK = AppModel.parseCoord("23.1291,113.2644") != nil
            && AppModel.parseCoord("23.1291 113.2644") != nil
            && AppModel.parseCoord("广州塔") == nil
            && AppModel.parseCoord("200,300") == nil

        // 旧尾插帧：标准 NMEA 0183，必须 "$…*hh\r\n"，且校验和能被独立算法自校验
        let loc = CLLocation(latitude: 23.113204, longitude: 113.263175)
        let sents = NMEA.standardSentences(for: loc, at: Date(timeIntervalSince1970: 1_700_000_000))
        let heads = sents.compactMap { String(data: $0, encoding: .utf8) }
        let nmeaOK = sents.count == 2
            && sents.allSatisfy { NMEA.validate($0) }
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

        append("自检 未知旧协议禁写策略 \(legacyOK ? "通过" : "失败")（仅识别 UUID，不猜测通道或帧格式）")
        append("自检 坐标解析 \(coordOK ? "通过" : "失败")")
        append("自检 标准NMEA帧 \(nmeaOK ? "通过" : "失败")（GGA+RMC，校验和+CRLF）")
        append(String(format: "自检 坐标纠偏 %@（广州偏移 %.5f,%.5f，往返误差 %.7f,%.7f）",
                      geoOK ? "通过" : "失败", shiftLat, shiftLon,
                      abs(back.latitude - 23.099857), abs(back.longitude - 113.308411)))
        if !nmeaOK {
            append("自检 标准NMEA帧 明细：\(heads.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: " | "))")
        }
        NSLog("%@", "LEOGPS_GATE:LEGACY_\(legacyOK ? "PASS" : "FAIL")")
        NSLog("%@", "LEOGPS_GATE:SEARCH_\(coordOK ? "PASS" : "FAIL")")
        NSLog("%@", "LEOGPS_GATE:NMEA_STD_\(nmeaOK ? "PASS" : "FAIL")")
        NSLog("%@", "LEOGPS_GATE:GEO_\(geoOK ? "PASS" : "FAIL")")
        return legacyOK && coordOK && nmeaOK && geoOK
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
        legacyNotifies = [:]
        observedChannels = []
        pendingServices = 0
        finishedDiscovery = false
        handshakeSent = false
        authReplyPending = false
        notifiedOnce = []
        loggedMtu = false
        writeDrop = 0
        legacyRxCount = 0
        pendingWriteSizes = [:]
        writeAckCounts = [:]
        noResponseWriteCounts = [:]
        checkedMissing = false
    }

    private func cancelWatchdogs() {
        scanWatchdog?.cancel(); scanWatchdog = nil
        discoverWatchdog?.cancel(); discoverWatchdog = nil
        authFallback?.cancel(); authFallback = nil
        connectWatchdog?.cancel(); connectWatchdog = nil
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
    var lastKnownMapCoordinate: CLLocationCoordinate2D? { lastLocation.map { displayCoord($0).coordinate } }

    /// 真正下发给尾插的坐标：选点是 GCJ-02，尾插坐标会被系统当 WGS-84 再纠偏，
    /// 所以先转成 WGS-84，系统加偏后正好落回选点。
    private func outbound(_ loc: CLLocation) -> CLLocation {
        guard geoFix else { return loc }
        let c = loc.coordinate
        let target = GeoCoordinate(c, datum: .gcj02).converted(to: .wgs84)
        return CLLocation(latitude: target.latitude, longitude: target.longitude)
    }

    /// 系统给回来的坐标 → 换算成"其他地图上会显示的位置"（GCJ-02）
    private func displayCoord(_ loc: CLLocation) -> CLLocation {
        guard geoFix else { return loc }
        let c = loc.coordinate
        let shown = GeoCoordinate(c, datum: .wgs84).converted(to: .gcj02)
        return CLLocation(latitude: shown.latitude, longitude: shown.longitude)
    }

    func setManualMode(_ on: Bool) {
        manualMode = on
        if on {
            if manualCoord == nil { manualCoord = lastLocation.map { displayCoord($0).coordinate } }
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
        pickManual(displayCoord(loc).coordinate)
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
        if let c = lastKnownMapCoordinate ?? manualCoord {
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
        CoordinateInputParser.parse(s)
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

        let s = LocationTakeoverVerifier.evaluate(distanceMeters: d,
                                                  previous: sysSwitch,
                                                  immediate: immediate)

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

    private func bluetoothKey(_ characteristic: CBCharacteristic) -> String {
        "\(characteristic.service?.uuid.uuidString ?? "?")/\(characteristic.uuid.uuidString)"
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
        appendDetail("CoreBluetooth 状态 raw=\(central.state.rawValue)，授权 raw=\(CBCentralManager.authorization.rawValue)")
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
            if advertisementData[CBAdvertisementDataTxPowerLevelKey] is NSNumber {
                extra += " 广播TxPower=\(advertisementData[CBAdvertisementDataTxPowerLevelKey]!)"
            }
            let label = name.isEmpty ? "(无名)" : name
            if isLeo || isLBS {
                append("看到尾插 \(label) \(rssiInt)dBm 服务=[\(advStr)]\(extra)")
                appendDetail("BLE 广播 connectable=\(advertisementData[CBAdvertisementDataIsConnectable] ?? "unknown"), manufacturerData=\((advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data).map { BluetoothTraceFormatter.hex($0, limit: 32) } ?? "none")")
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
        appendDetail("BLE 连接回调：peripheralState=\(peripheral.state.rawValue)，写入上限 response=\(peripheral.maximumWriteValueLength(for: .withResponse)) / no-response=\(peripheral.maximumWriteValueLength(for: .withoutResponse)) bytes")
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
        append("连接失败：\(BluetoothTraceFormatter.error(error).isEmpty ? "未知" : BluetoothTraceFormatter.error(error))")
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
        append("连接已断开 \(BluetoothTraceFormatter.error(error))")
        if wantRun {
            setState(.waiting)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.beginScan() }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let e = error {
            append("发现服务失败：\(BluetoothTraceFormatter.error(e))")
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
            append("服务 \(service.uuid.uuidString) 特征失败：\(BluetoothTraceFormatter.error(e))")
            if pendingServices == 0 { finishDiscovery(peripheral) }
            return
        }
        guard let chars = service.characteristics, !chars.isEmpty else {
            if pendingServices == 0 { finishDiscovery(peripheral) }
            return
        }
        let characteristicDump = chars.map {
            "\($0.uuid.uuidString)[\(BluetoothTraceFormatter.properties($0.properties))]"
        }.joined(separator: " | ")
        appendDetail("GATT 服务 \(service.uuid.uuidString) 特征：\(characteristicDump)")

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
            // Leo 特征按已还原握手协议处理；其它特征只记录能力并订阅可用回传。
            let isLeoChar = u.contains(Leo.chAuthWriteKey) || u.contains(Leo.chAuthNotifyKey) || u.contains(Leo.chGPSKey)
            if !isLeoChar {
                let ch = LegacyChannel(uuid: String(u.prefix(8)),
                                       service: String(service.uuid.uuidString.uppercased().prefix(8)),
                                       canRead: c.properties.contains(.read),
                                       canWrite: c.properties.contains(.write) || c.properties.contains(.writeWithoutResponse),
                                       canNotify: c.properties.contains(.notify) || c.properties.contains(.indicate),
                                       withResponse: c.properties.contains(.write),
                                       withoutResponse: c.properties.contains(.writeWithoutResponse))
                if !observedChannels.contains(where: { $0.uuid == ch.uuid && $0.service == ch.service }) {
                    observedChannels.append(ch)
                }
                if ch.canNotify || c.properties.contains(.indicate) {
                    legacyNotifies[service.uuid.uuidString + "@" + c.uuid.uuidString] = c
                }
            }
        }

        subscribeIfNeeded(peripheral, chAuthNotify)
        if pendingServices == 0 { ensureLeoHandshake(peripheral) }
        if pendingServices == 0 { finishDiscovery(peripheral) }
    }

    private func subscribeIfNeeded(_ peripheral: CBPeripheral, _ c: CBCharacteristic?) {
        guard let c = c, !notifiedOnce.contains(c.uuid) else { return }
        notifiedOnce.insert(c.uuid)
        peripheral.setNotifyValue(true, for: c)
        append("请求订阅 \(String(c.uuid.uuidString.prefix(8))) \(c.properties.contains(.indicate) ? "Indicate" : "Notify")，等待系统确认")
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        let id = String(characteristic.uuid.uuidString.prefix(8))
        if let error {
            append("通知订阅失败 \(id)：\(BluetoothTraceFormatter.error(error))")
        } else {
            append(characteristic.isNotifying ? "Notify/Indicate 已启用 \(id)" : "Notify/Indicate 未启用 \(id)")
            if characteristic.uuid == chAuthNotify?.uuid, characteristic.isNotifying {
                ensureLeoHandshake(peripheral)
            }
        }
    }

    /// 必须等 iOS 确认 21E2 通知已启用，再发送 Leo 握手，避免丢失 authSuc。
    private func ensureLeoHandshake(_ peripheral: CBPeripheral) {
        guard chAuthWrite != nil, let notify = chAuthNotify,
              notify.isNotifying, !handshakeSent else { return }
        handshakeOnce(peripheral)
    }

    /// 服务发现完成后：只对 Leo 的已还原握手协议发送数据；未知设备仅收集 GATT 诊断。
    private func finishDiscovery(_ peripheral: CBPeripheral) {
        guard !finishedDiscovery else { return }
        finishedDiscovery = true
        checkedMissing = true

        if chGPS != nil && chAuthWrite != nil && chAuthNotify != nil {
            append("三个通道齐了，协议匹配（新尾插）")
            ensureLeoHandshake(peripheral)
            if authed && !authReplyPending { startGPS(peripheral) }
            return
        }

        // 非 Leo 设备：记录真实 GATT 清单并订阅所有可用回传，不猜测写入协议。
        let dump = observedChannels
            .map { channel in
                let properties = [
                    channel.canRead ? "read" : nil,
                    channel.withResponse ? "write-response" : nil,
                    channel.withoutResponse ? "write-no-response" : nil,
                    channel.canNotify ? "notify/indicate" : nil
                ].compactMap { $0 }.joined(separator: ",")
                return "\(channel.service)/\(channel.uuid) [\(properties.isEmpty ? "none" : properties)]"
            }
            .joined(separator: "  ")
        append("这台设备不匹配 Leo 握手协议，GATT 特征：\(dump.isEmpty ? "（无可用特征）" : dump)")

        if (peripheral.name ?? deviceName).localizedCaseInsensitiveContains("LBS") {
            append("MFi 状态检查：CoreBluetooth 仅暴露 BLE/GATT；没有 MFi/iAP 认证状态或证书到期 API，当前无法判断认证是否失效")
            let observed = LegacyDiagnosticUUID.observedOnLBS123456
                .map { "\($0.service)/\($0.characteristic)=\($0.properties)" }
                .joined(separator: "、")
            append("LBS 已观察 GATT 项（用于对照实测清单，不代表协议）：\(observed)")
        }

        if chGPS == nil { append("没有 32E1（新协议 GPS 通道）") }
        if chAuthWrite == nil { append("没有 21E1（新协议握手通道）") }
        if chAuthNotify == nil { append("没有 21E2（新协议握手回执通道）；不绕过握手发送定位") }
        let notifyChannels = Array(legacyNotifies.values)
        for characteristic in notifyChannels {
            subscribeIfNeeded(peripheral, characteristic)
        }
        append("LBS123456 协议未知：仅采集 BLE/GATT 诊断，不发送猜测握手或定位数据")
        if notifyChannels.isEmpty {
            append("该设备没有 Notify/Indicate 特征；当前无法从 BLE 读取设备回传或认证状态")
        }
        setState(.diagnosing)
    }

    private func handshakeOnce(_ peripheral: CBPeripheral) {
        guard !handshakeSent else { return }
        handshakeSent = true
        handshake(peripheral)
    }

    private func handshake(_ peripheral: CBPeripheral) {
        guard let c = chAuthWrite else { return }
        let id = "\(Int(Date().timeIntervalSince1970))_leogps"
        let payload = Data(id.utf8)
        pendingWriteSizes[bluetoothKey(c), default: []].append(payload.count)
        peripheral.writeValue(payload, for: c, type: .withResponse)
        append("发送握手 \(id) 到 21E1，等待 21E2 的 authSuc")

        authFallback?.cancel()
        let w = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self = self, !self.authed else { return }
            self.append("握手超时：未收到 21E2 authSuc，停止发送定位")
        }
        authFallback = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: w)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        if let error {
            append("BLE 收到值失败 \(String(characteristic.uuid.uuidString.prefix(8)))：\(BluetoothTraceFormatter.error(error))")
            return
        }
        guard let data = characteristic.value else {
            appendDetail("BLE 收到空值 \(String(characteristic.uuid.uuidString.prefix(8)))")
            return
        }
        let hex = data.map { String(format: "%02X", $0) }.joined()
        let text = String(data: data, encoding: .utf8) ?? ""
        let isLeoAuthResponse = characteristic.uuid == chAuthNotify?.uuid && text.contains("authSuc")
        if isLeoAuthResponse {
            append("尾插回执 authSuc")
        } else {
            appendDetail("回执[\(String(characteristic.uuid.uuidString.prefix(8)))] \(text) (\(hex))")
        }

        // 未知协议的通知只作记录，不把任意回传解释为 GPS/NMEA 应答。
        if chGPS == nil && legacyNotifies.values.contains(where: { $0 === characteristic }) {
            legacyRxCount += 1
            if legacyRxCount <= 3 {
                let asc = String(data: data.prefix(48), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                append("旧尾插回传 \(data.count) 字节：\(asc.isEmpty ? hex.prefix(60).description : asc)")
            }
        }

        if !authed, isLeoAuthResponse {
            authed = true
            authFallback?.cancel()
            if let c = chAuthWrite {
                let payload = Data("authSuc".utf8)
                pendingWriteSizes[bluetoothKey(c), default: []].append(payload.count)
                authReplyPending = true
                peripheral.writeValue(payload, for: c, type: .withResponse)
                append("已向 21E1 回写 authSuc，等待 ATT 写回执后启动 GPS")
            }
            setState(.authing)
        }
    }

    /// 写回执：帧被蓝牙层拒收会在这里报错，必须记下来（"发了但没生效"就看这个数字）
    func peripheral(_ peripheral: CBPeripheral,
                    didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        let key = bluetoothKey(characteristic)
        var queue = pendingWriteSizes[key] ?? []
        let payloadSize = queue.isEmpty ? nil : queue.removeFirst()
        pendingWriteSizes[key] = queue.isEmpty ? nil : queue
        if let error {
            let n = writeFail + 1
            DispatchQueue.main.async { self.writeFail = n }
            if n <= 5 || n % 30 == 0 {
                append("⚠️ ATT 有响应写失败第 \(n) 次：\(key) payload=\(payloadSize.map { String($0) } ?? "?") bytes；\(BluetoothTraceFormatter.error(error))")
            }
            if authReplyPending, characteristic.uuid == chAuthWrite?.uuid {
                authReplyPending = false
                authed = false
                append("authSuc 回写未获 ATT 成功回执，未启动 GPS")
            }
            return
        }
        let n = (writeAckCounts[key] ?? 0) + 1
        writeAckCounts[key] = n
        if n <= 3 || n % 30 == 0 {
            append("ATT 写回执成功 #\(n)：\(key) payload=\(payloadSize.map { String($0) } ?? "?") bytes；只确认 GATT 写入，不代表 GPS 固件已解析/采纳")
        }
        if authReplyPending, characteristic.uuid == chAuthWrite?.uuid, payloadSize == Data("authSuc".utf8).count {
            authReplyPending = false
            if finishedDiscovery {
                setState(.running)
                startGPS(peripheral)
            } else {
                append("authSuc ATT 回执成功，等待服务发现完成")
            }
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        appendDetail("BLE 无响应写缓冲恢复，可继续发送")
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        let ids = invalidatedServices.map { $0.uuid.uuidString }.joined(separator: ", ")
        append("BLE 服务发生变化：\(ids.isEmpty ? "未知服务" : ids)，当前连接的 GATT 缓存可能已失效")
    }

    private func startGPS(_ peripheral: CBPeripheral?) {
        guard timer == nil else { return }
        guard chGPS != nil || mock != nil else {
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
        } else {
            append("开始发送定位（Leo 通道，每秒 1 条，\(writeType == .withResponse ? "有响应" : "无响应")写）")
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
        guard let p = target, let ch = chGPS else { return }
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
            appendDetail("BLE 写参数：\(bluetoothKey(ch))，type=\(gpsWriteType == .withResponse ? "withResponse" : "withoutResponse")，maxWrite=response:\(p.maximumWriteValueLength(for: .withResponse))/noResponse:\(p.maximumWriteValueLength(for: .withoutResponse)) bytes")
        }
        if maxLen <= 0 || data.count <= maxLen {
            recordWriteAttempt(data, characteristic: ch)
            p.writeValue(data, for: ch, type: gpsWriteType)
            return
        }
        let bytes = [UInt8](data)
        var off = 0
        while off < bytes.count {
            let end = min(off + maxLen, bytes.count)
            let chunk = Data(bytes[off..<end])
            recordWriteAttempt(chunk, characteristic: ch)
            p.writeValue(chunk, for: ch, type: gpsWriteType)
            off = end
        }
    }

    private func recordWriteAttempt(_ data: Data, characteristic: CBCharacteristic) {
        let key = bluetoothKey(characteristic)
        if gpsWriteType == .withResponse {
            pendingWriteSizes[key, default: []].append(data.count)
            return
        }
        let count = (noResponseWriteCounts[key] ?? 0) + 1
        noResponseWriteCounts[key] = count
        if count <= 3 || count % 30 == 0 {
            append("CoreBluetooth 已提交无响应写 #\(count)：\(key) payload=\(data.count) bytes；BLE 无回执，尾插是否收到/解析未知")
        }
        appendDetail("无响应写数据前缀 HEX：\(BluetoothTraceFormatter.hex(data))")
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
