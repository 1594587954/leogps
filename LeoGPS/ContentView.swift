import SwiftUI
import MapKit

/// 极简界面：地图打底 + 顶部搜索 + 右侧文字按钮 + 底部一张卡（状态/坐标/发送）。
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
                      land: model.landCoord,
                      landToken: model.landToken,
                      onPick: { c in model.pickManual(c) },
                      onCenterChange: { c in model.mapCenter = c })
                .ignoresSafeArea()

            MapCrosshair()

            VStack(spacing: 0) {
                searchBar
                if !model.permissionHint.isEmpty {
                    Text(model.permissionHint)
                        .font(.system(size: 11))
                        .foregroundColor(Color(red: 0.75, green: 0.35, blue: 0.1))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                }
                if !model.searchResults.isEmpty || !model.searchHint.isEmpty {
                    searchPanel
                }
                Spacer(minLength: 0)
            }

            VStack(spacing: 10) {
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Spacer()
                    VStack(spacing: 8) {
                        textButton("定位") { locateMe() }
                        textButton("重连") { model.restart() }
                        textButton("设备") { showDevices = true }
                        textButton("日志") { showLog = true }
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
        }
    }

    // MARK: 顶部搜索

    private var searchBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(ink.opacity(0.55))
                TextField("搜地点或坐标", text: $model.searchText)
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
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
    }

    private var searchPanel: some View {
        VStack(spacing: 0) {
            if model.searching {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.8)
                    Text("搜索中").font(.system(size: 13)).foregroundColor(ink.opacity(0.6))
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
                                        Text(String(format: "%.6f, %.6f", h.lat, h.lon))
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
        VStack(spacing: 9) {
            HStack(spacing: 7) {
                Circle().fill(dotColor).frame(width: 8, height: 8)
                Text(model.state.rawValue)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(ink)
                Spacer()
                Text("已发 \(model.sentCount)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(ink.opacity(0.4))
            }

            HStack(spacing: 8) {
                Text(model.sendingText)
                    .font(.system(size: 16, weight: .medium, design: .monospaced))
                    .foregroundColor(ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer()
                Text(model.sysSwitch.rawValue)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(sysColor)
            }

            Button {
                model.useMapCenter()
            } label: {
                Text("发送")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(teal)
                    .cornerRadius(12)
            }
        }
        .padding(13)
        .background(Color.white)
        .cornerRadius(18)
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        .frame(maxWidth: .infinity)
    }

    private func textButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(ink.opacity(0.75))
                .frame(width: 50, height: 32)
                .background(Color.white.opacity(0.96))
                .cornerRadius(9)
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
    }

    // MARK: 日志页

    private var logSheet: some View {
        NavigationView {
            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    Button(model.verbose ? "详细 ✓" : "详细") { model.verbose.toggle() }
                        .font(.system(size: 12, weight: .medium))
                    Button(model.autoCopy ? "自动复制 ✓" : "自动复制") { model.autoCopy.toggle() }
                        .font(.system(size: 12, weight: .medium))
                    Button(model.geoFix ? "纠偏 ✓" : "纠偏") {
                        model.geoFix.toggle()
                        model.applyCoordSysChange()
                    }
                    .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Button("复制") { model.copyLogToClipboard() }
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
