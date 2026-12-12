import SwiftUI
import MapKit

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 10) {
            modeCard
            statusCard
            coordCard
            hintCard
            deviceCard
            logCard
        }
        .padding(16)
        .background(Color(red: 0.07, green: 0.08, blue: 0.10).ignoresSafeArea())
        .onChange(of: scenePhase) { phase in
            // 切走 App（比如去微信）时，剪贴板里就是最新日志
            if phase != .active { model.appDidEnterBackground() }
        }
    }

    // MARK: 定位来源
    private var modeCard: some View {
        VStack(spacing: 10) {
            Picker("", selection: Binding(
                get: { model.manualMode },
                set: { model.setManualMode($0) }
            )) {
                Text("跟随手机定位").tag(false)
                Text("手动选点").tag(true)
            }
            .pickerStyle(.segmented)

            if model.manualMode {
                MapPicker(coord: $model.manualCoord,
                          onPick: { c in model.pickManual(c) },
                          onCenterChange: { c in model.mapCenter = c })
                    .frame(height: 200)
                    .cornerRadius(10)
                    .overlay(MapCrosshair())
                    .overlay(alignment: .bottomLeading) {
                        Text("拖动地图对准位置")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.92))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.55))
                            .cornerRadius(5)
                            .padding(6)
                            .allowsHitTesting(false)
                    }

                HStack(spacing: 8) {
                    Button("用中心点") { model.useMapCenter() }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color(red: 0.15, green: 0.55, blue: 0.95))
                        .cornerRadius(8)
                    Button("用当前定位") { model.useCurrentAsManual() }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.14))
                        .cornerRadius(8)
                    Spacer()
                }
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.06))
        .cornerRadius(12)
    }

    private var statusCard: some View {
        VStack(spacing: 8) {
            HStack {
                Circle()
                    .fill(dotColor)
                    .frame(width: 10, height: 10)
                Text(model.state.rawValue)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white)
                Spacer()
                Text("已发 \(model.sentCount)")
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))
            }
            HStack {
                Text("设备")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.45))
                Text(model.deviceName)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundColor(.white.opacity(0.85))
                Spacer()
                Button(model.state == .idle ? "开始" : "重连") {
                    model.restart()
                }
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.12))
                .cornerRadius(7)
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.06))
        .cornerRadius(12)
    }

    // MARK: 附近设备（点一行强制连接，绕开名称匹配）
    private var deviceCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("附近设备 \(model.devices.count)")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
                Text("点一行即强制连接")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.35))
            }
            if model.devices.isEmpty {
                Text("扫描中…")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.35))
                    .padding(.vertical, 2)
            } else {
                ForEach(Array(model.devices.sorted { $0.rssi > $1.rssi }.prefix(3))) { d in
                    Button {
                        model.connectTo(d)
                    } label: {
                        HStack(spacing: 6) {
                            Text(d.name.isEmpty ? "(无名)" : d.name)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.white.opacity(0.9))
                            Text("\(d.rssi)dBm")
                                .font(.system(size: 10))
                                .foregroundColor(.white.opacity(0.4))
                            Spacer()
                            Text("连接")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Color(red: 0.35, green: 0.68, blue: 1.0))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.05))
                        .cornerRadius(6)
                    }
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.06))
        .cornerRadius(12)
    }

    private var coordCard: some View {
        VStack(spacing: 8) {
            row("纬度", model.latText)
            row("经度", model.lonText)
            Divider().background(Color.white.opacity(0.08))
            HStack {
                Text("正在发送")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.45))
                Spacer()
                Text(model.sendingText)
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundColor(Color(red: 0.3, green: 0.85, blue: 0.5))
            }
            if model.manualMode {
                Divider().background(Color.white.opacity(0.08))
                HStack(spacing: 6) {
                    Text("系统定位")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.45))
                    Spacer()
                    Circle()
                        .fill(sysColor)
                        .frame(width: 7, height: 7)
                    Text(model.sysSwitch.rawValue)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(sysColor)
                }
                if model.sysDelta >= 0 {
                    HStack {
                        Text("系统位置与手选点相差")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.35))
                        Spacer()
                        Text(String(format: "%.0f 米", model.sysDelta))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.white.opacity(0.5))
                    }
                }
            }
            if model.writeFail > 0 {
                HStack {
                    Text("蓝牙写入失败")
                        .font(.system(size: 11))
                        .foregroundColor(.orange.opacity(0.9))
                    Spacer()
                    Text("\(model.writeFail) 次")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.orange.opacity(0.9))
                }
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.06))
        .cornerRadius(12)
    }

    @ViewBuilder
    private var hintCard: some View {
        if !model.permissionHint.isEmpty {
            Text(model.permissionHint)
                .font(.system(size: 12))
                .foregroundColor(.orange.opacity(0.9))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.orange.opacity(0.12))
                .cornerRadius(10)
        }
    }

    private var logCard: some View {
        VStack(spacing: 6) {
            HStack(spacing: 7) {
                Text("日志")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.5))
                if !model.copyTip.isEmpty {
                    Text(model.copyTip)
                        .font(.system(size: 10))
                        .foregroundColor(Color(red: 0.3, green: 0.85, blue: 0.5))
                }
                Spacer()
                Button(model.verbose ? "详细 ✓" : "详细") {
                    model.verbose.toggle()
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.white.opacity(0.85))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(model.verbose ? 0.16 : 0.06))
                .cornerRadius(6)
                Button(model.autoCopy ? "自动 ✓" : "自动") {
                    model.autoCopy.toggle()
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.white.opacity(0.85))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.white.opacity(model.autoCopy ? 0.16 : 0.06))
                .cornerRadius(6)
                Button("复制日志") { model.copyLogToClipboard() }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color(red: 0.15, green: 0.55, blue: 0.95))
                    .cornerRadius(6)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(model.logLines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.white.opacity(0.6))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(10)
                }
                .frame(maxHeight: .infinity)
                .background(Color.black.opacity(0.35))
                .cornerRadius(12)
                .onChange(of: model.logLines.count) { count in
                    if count > 0 {
                        proxy.scrollTo(count - 1, anchor: .bottom)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(maxHeight: .infinity)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.45))
            Spacer()
            Text(value)
                .font(.system(size: 15, design: .monospaced))
                .foregroundColor(.white.opacity(0.92))
        }
    }

    private var sysColor: Color {
        switch model.sysSwitch {
        case .effective: return Color(red: 0.2, green: 0.85, blue: 0.45)
        case .notEffective: return Color(red: 0.95, green: 0.55, blue: 0.2)
        case .unknown: return Color.white.opacity(0.4)
        }
    }

    private var dotColor: Color {
        switch model.state {
        case .running: return Color(red: 0.2, green: 0.85, blue: 0.45)
        case .scanning, .connecting, .authing: return Color(red: 0.95, green: 0.75, blue: 0.2)
        case .waiting: return Color(red: 0.95, green: 0.45, blue: 0.2)
        case .idle: return Color.white.opacity(0.3)
        }
    }
}
