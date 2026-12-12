import SwiftUI
import MapKit

/// 界面按 Nnzs 的路子来：浅色、地图打底、顶部搜索框、右侧竖排圆钮、底部白色卡片。
struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    @State private var showLog = false
    @State private var showDevices = false
    @FocusState private var searchFocused: Bool

    private let teal = Color(red: 0.33, green: 0.75, blue: 0.81)
    private let ink = Color(red: 0.11, green: 0.13, blue: 0.15)

    var body: some View {
        ZStack {
            MapPicker(coord: $model.manualCoord,
                      focus: model.mapFocus,
                      focusToken: model.mapFocusToken,
                      onPick: { c in model.pickManual(c) },
                      onCenterChange: { c in model.mapCenter = c })
                .ignoresSafeArea()

            MapCrosshair()

            VStack(spacing: 0) {
                searchBar
                if !model.searchResults.isEmpty || !model.searchHint.isEmpty {
                    searchPanel
                }
                Spacer(minLength: 0)
            }

            VStack(spacing: 10) {
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    Spacer()
                    VStack(spacing: 10) {
                        circleButton("scope", "定位") { locateMe() }
                        circleButton("antenna.radiowaves.left.and.right", "重连") { model.restart() }
                        circleButton("list.bullet.rectangle", "附近设备") { showDevices = true }
                        circleButton("doc.text", "日志") { showLog = true }
                    }
                }
                bottomCard
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .background(Color(red: 0.95, green: 0.96, blue: 0.97))
        .sheet(isPresented: $showLog) { logSheet }
        .sheet(isPresented: $showDevices) { deviceSheet }
        .onChange(of: scenePhase) { phase in
            if phase != .active { model.appDidEnterBackground() }
        }
    }

    private func locateMe() {
        if let c = model.manualMode ? model.manualCoord : nil {
            model.mapFocus = c
            model.mapFocusToken += 1
        } else if let c = model.lastKnownCoord {
            model.mapFocus = c
            model.mapFocusToken += 1
        } else {
            model.setManualMode(false)
        }
    }

    // MARK: 顶部搜索

    private var searchBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(ink.opacity(0.55))
                TextField("搜索地点，或直接输入 23.1291,113.2644", text: $model.searchText)
                    .font(.system(size: 14))
                    .foregroundColor(ink)
                    .submitLabel(.search)
                    .focused($searchFocused)
                    .onSubmit { model.search() }
                if !model.searchText.isEmpty {
                    Button {
                        model.searchText = ""
                        model.searchResults = []
                        model.searchHint = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundColor(ink.opacity(0.3))
                    }
                }
                Button {
                    searchFocused = false
                    model.search()
                } label: {
                    Text("搜索")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(teal)
                        .cornerRadius(13)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.white)
            .cornerRadius(22)
            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)

            if !model.permissionHint.isEmpty {
                Text(model.permissionHint)
                    .font(.system(size: 12))
                    .foregroundColor(Color(red: 0.75, green: 0.35, blue: 0.1))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color(red: 1.0, green: 0.95, blue: 0.88))
                    .cornerRadius(12)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    private var searchPanel: some View {
        VStack(spacing: 0) {
            if model.searching {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.8)
                    Text("搜索中…").font(.system(size: 13)).foregroundColor(ink.opacity(0.6))
                    Spacer()
                }
                .padding(12)
            } else if model.searchResults.isEmpty {
                Text(model.searchHint)
                    .font(.system(size: 13))
                    .foregroundColor(ink.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(model.searchResults) { h in
                            Button {
                                searchFocused = false
                                model.applySearchResult(h)
                                model.searchResults = []
                                model.searchHint = ""
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "mappin.circle.fill")
                                        .font(.system(size: 17))
                                        .foregroundColor(teal)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(h.title)
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundColor(ink)
                                            .lineLimit(1)
                                        Text(String(format: "%.6f, %.6f", h.lat, h.lon) + "  " + h.subtitle)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(ink.opacity(0.45))
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .contentShape(Rectangle())
                            }
                            Divider().padding(.leading, 40)
                        }
                    }
                }
                .frame(maxHeight: 250)
            }
        }
        .background(Color.white)
        .cornerRadius(16)
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    // MARK: 底部卡片

    private var bottomCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                Circle().fill(dotColor).frame(width: 9, height: 9)
                Text(model.state.rawValue)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(ink)
                Spacer()
                Text("已发 \(model.sentCount)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(ink.opacity(0.45))
            }

            HStack(spacing: 6) {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 11))
                    .foregroundColor(teal)
                Text(model.sendingText)
                    .font(.system(size: 15, weight: .medium, design: .monospaced))
                    .foregroundColor(ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer()
            }

            if model.manualMode {
                HStack(spacing: 6) {
                    Circle().fill(sysColor).frame(width: 7, height: 7)
                    Text(model.sysSwitch.rawValue)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(sysColor)
                    Spacer()
                    if model.sysDelta >= 0 {
                        Text(String(format: "差 %.0f 米", model.sysDelta))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(ink.opacity(0.4))
                    }
                }
            }

            Button {
                model.geoFix.toggle()
                model.applyCoordSysChange()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "globe.asia.australia")
                        .font(.system(size: 10))
                    Text(model.geoFix ? "国内坐标系已纠偏 · 点此改为原样直发"
                                      : "坐标系原样直发 · 点此开启国内纠偏")
                        .font(.system(size: 10))
                    Spacer()
                }
                .foregroundColor(ink.opacity(0.4))
            }
            .buttonStyle(.plain)

            // 旧尾插（串口透传）才会出现：通道不通时一键换下一个写通道
            if model.legacyActive {                HStack(spacing: 6) {
                    Image(systemName: "cable.connector")
                        .font(.system(size: 11))
                        .foregroundColor(ink.opacity(0.45))
                    Text("旧尾插 \(model.legacyChannelName)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(ink.opacity(0.5))
                    Spacer()
                    Button {
                        model.cycleLegacyChannel()
                    } label: {
                        Text("换通道")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(teal)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(teal.opacity(0.12))
                            .cornerRadius(8)
                    }
                }
            }

            Button {
                model.useMapCenter()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "location.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text("用中心点发送")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(teal)
                .cornerRadius(12)
            }
        }
        .padding(14)
        .background(Color.white)
        .cornerRadius(18)
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        .frame(maxWidth: .infinity)
    }

    private func circleButton(_ icon: String, _ hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(ink.opacity(0.8))
                .frame(width: 44, height: 44)
                .background(Color.white)
                .clipShape(Circle())
                .shadow(color: .black.opacity(0.14), radius: 7, y: 2)
        }
        .accessibilityLabel(hint)
    }

    // MARK: 日志页

    private var logSheet: some View {
        NavigationView {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Button(model.verbose ? "详细 ✓" : "详细") { model.verbose.toggle() }
                        .font(.system(size: 12, weight: .medium))
                    Button(model.autoCopy ? "自动复制 ✓" : "自动复制") { model.autoCopy.toggle() }
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Button("复制日志") { model.copyLogToClipboard() }
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundColor(ink)
                .padding(.horizontal, 14)

                if !model.copyTip.isEmpty {
                    Text(model.copyTip)
                        .font(.system(size: 11))
                        .foregroundColor(Color(red: 0.2, green: 0.6, blue: 0.35))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(model.logLines.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(ink.opacity(0.75))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(14)
                    }
                    .onChange(of: model.logLines.count) { count in
                        if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
                    }
                }
            }
            .background(Color(red: 0.96, green: 0.97, blue: 0.98))
            .navigationTitle("日志")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: 附近设备

    private var deviceSheet: some View {
        NavigationView {
            List {
                Section {
                    ForEach(model.devices.sorted { $0.rssi > $1.rssi }) { d in
                        Button {
                            showDevices = false
                            model.connectTo(d)
                        } label: {
                            HStack {
                                Text(d.name.isEmpty ? "(无名)" : d.name)
                                    .font(.system(size: 14, design: .monospaced))
                                    .foregroundColor(ink)
                                Spacer()
                                Text("\(d.rssi) dBm")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundColor(ink.opacity(0.45))
                            }
                        }
                    }
                } footer: {
                    Text("点一行即强制连接。Leo 走 21E1/32E1；LBS 旧尾插自动改用 FF00 系通道。")
                }
            }
            .navigationTitle("附近设备 \(model.devices.count)")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var sysColor: Color {
        switch model.sysSwitch {
        case .effective: return Color(red: 0.13, green: 0.62, blue: 0.36)
        case .notEffective: return Color(red: 0.87, green: 0.45, blue: 0.13)
        case .checking: return Color(red: 0.45, green: 0.55, blue: 0.62)
        case .unknown: return Color(red: 0.6, green: 0.63, blue: 0.66)
        }
    }

    private var dotColor: Color {
        switch model.state {
        case .running: return Color(red: 0.13, green: 0.62, blue: 0.36)
        case .scanning, .connecting, .authing: return Color(red: 0.93, green: 0.68, blue: 0.15)
        case .waiting: return Color(red: 0.87, green: 0.45, blue: 0.13)
        case .idle: return Color(red: 0.7, green: 0.72, blue: 0.75)
        }
    }
}
