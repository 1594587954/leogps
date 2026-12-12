import Foundation

/// 模拟尾插（只在启动参数 -mockDongle 时启用）
///
/// 作用：没有实物尾插时，在模拟器里把「握手 → 回 authSuc → 1Hz 收 138 字节 NMEA 帧」
/// 这条真实协议链路完整跑一遍，用来验证：
///   1) 握手字符串与 authSuc 回执的处理顺序对不对
///   2) 帧长是否正好 138 字节、GGA/RMC 是否成对
///   3) 当蓝牙单包上限小于 138 字节时，分片发送能否被完整重组
final class MockDongle {

    /// 故意可配置：185 模拟真机（一包写完），20 模拟最坏情况（必须分片）
    let maxWrite: Int
    private(set) var frames = 0
    private(set) var badFrames = 0
    private(set) var chunks = 0
    private(set) var authed = false
    private(set) var lastFrame = ""

    var onAuth: (() -> Void)?

    private var buf = Data()
    private static let sof = Data("$GPGGA,".utf8)
    private static let frameLen = 138

    init(maxWrite: Int) {
        self.maxWrite = maxWrite
    }

    func reset() {
        buf.removeAll()
        frames = 0
        badFrames = 0
        chunks = 0
        authed = false
        lastFrame = ""
        onAuth = nil
    }

    /// App 侧一次「写入」调用（真机上等于一次 writeValue；分片时会被调用多次）
    func write(_ d: Data) {
        if !authed {
            let s = String(decoding: d, as: UTF8.self)
            if s == "authSuc" {
                authed = true
                return
            }
            if !s.isEmpty {
                // 收到握手 id，0.3 秒后回 authSuc（模拟真机通知）
                let cb = onAuth
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { cb?() }
            }
            return
        }

        chunks += 1
        buf.append(d)

        while true {
            guard let r = buf.range(of: MockDongle.sof) else {
                if buf.count > 512 { buf.removeAll() }
                return
            }
            if r.lowerBound > 0 { buf.removeSubrange(0..<r.lowerBound) }
            if buf.count < MockDongle.frameLen { return }

            let frame = buf.prefix(MockDongle.frameLen)
            buf.removeSubrange(0..<MockDongle.frameLen)
            frames += 1

            let txt = String(decoding: frame, as: UTF8.self)
            lastFrame = txt
            let ok = txt.hasPrefix("$GPGGA,")
                && txt.contains("$GPRMC,")
                && txt.contains(",N,")
                && txt.contains(",E,")
            if !ok { badFrames += 1 }
        }
    }
}
