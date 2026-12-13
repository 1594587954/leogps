import Foundation
import CoreBluetooth
import CoreLocation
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
    case diagnosing = "蓝牙诊断"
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
/// 旧 LBS 当前只记录实际发现的 GATT 属性，不据此推断未知协议。
struct LegacyChannel: Equatable {
    let uuid: String      // 8 位短 UUID，大写
    let service: String
    let canRead: Bool
    let canWrite: Bool
    let canNotify: Bool
    let withResponse: Bool
    let withoutResponse: Bool
}
struct LegacyObservedCharacteristic: Equatable {
    let service: String
    let characteristic: String
    let properties: String
}

enum LegacyDiagnosticUUID {
    // Exact GATT pairs seen in the supplied LBS123456 trace; these are observations, not a protocol map.
    static let observedOnLBS123456 = [
        LegacyObservedCharacteristic(service: "FF00", characteristic: "FF02", properties: "write-no-response"),
        LegacyObservedCharacteristic(service: "FF00", characteristic: "FF03", properties: "write-no-response"),
        LegacyObservedCharacteristic(service: "AE00", characteristic: "AE01", properties: "write-no-response"),
        LegacyObservedCharacteristic(service: "FF00", characteristic: "FF01", properties: "notify"),
        LegacyObservedCharacteristic(service: "AE00", characteristic: "AE02", properties: "notify")
    ]
}
