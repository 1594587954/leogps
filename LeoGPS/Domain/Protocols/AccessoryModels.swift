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
