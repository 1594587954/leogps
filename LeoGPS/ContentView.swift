import SwiftUI
import MapKit
import UIKit

/// 落点：地图选点与蓝牙发送的主界面。
struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    @State private var showLog = false
    @State private var showDevices = false
    @State private var showShareLogs = false
    @FocusState private var searchFocused: Bool

    private let accent = Color(red: 0.73, green: 0.94, blue: 0.43)
    private let ink = Color(red: 0.92, green: 0.96, blue: 0.93)
    private let muted = Color(red: 0.60, green: 0.68, blue: 0.65)
    private let panel = Color(red: 0.055, green: 0.095, blue: 0.09)
    private let border = Color.white.opacity(0.10)

    var body: some View {
        ZStack {
            MapPicker(coord: $model.manualCoord,
                      focus: model.mapFocus,
                      focusToken: model.mapFocusToken,
                      land: model.landCoord,
                      landToken: model.landToken,
                      onPick: { model.pickManual($0) },
                      onCenterChange: { model.mapCenter = $0 })
                .ignoresSafeArea()

            LinearGradient(colors: [.black.opacity(0.30), .clear, .black.opacity(0.10)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            MapCrosshair()
                .offset(y: -34)

            VStack(spacing: 0) {
                header
                searchBar
                if !model.permissionHint.isEmpty {
                    Text(model.permissionHint)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.orange.opacity(0.95))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                }
                if !model.searchResults.isEmpty || !model.searchHint.isEmpty {
                    searchPanel
                }

                Spacer(minLength: 16)

                HStack {
                    Spacer()
                    VStack(spacing: 9) {
                        mapAction("定位", symbol: "location.fill") { locateMe() }
                        mapAction("重连", symbol: "arrow.clockwise") { model.restart() }
                        mapAction("设备", symbol: "dot.radiowaves.left.and.right") { showDevices = true }
                        mapAction("日志", symbol: "text.alignleft") { showLog = true }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)

                targetCard
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
        }
        .background(Color(red: 0.025, green: 0.045, blue: 0.043))
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showLog) { logSheet }
        .sheet(isPresented: $showDevices) { deviceSheet }
        .onChange(of: scenePhase) { phase in
            if phase != .active { model.appDidEnterBackground() }
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(accent)
                Image(systemName: "scope")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(panel)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 1) {
                Text("落点")
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .foregroundStyle(ink)
                Text("LOCATION")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(2.2)
                    .foregroundStyle(muted)
            }

            Spacer()

            Button { showDevices = true } label: {
                HStack(spacing: 7) {
                    Circle().fill(stateColor).frame(width: 7, height: 7)
                    Text(model.state.rawValue)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ink)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(muted)
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(border, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(accent)
            TextField("搜索地点或输入坐标", text: $model.searchText)
                .font(.system(size: 15))
                .foregroundStyle(ink)
                .submitLabel(.search)
                .focused($searchFocused)
                .onSubmit { searchFocused = false; model.search() }
            if !model.searchText.isEmpty {
                Button {
                    model.searchText = ""
                    model.searchResults = []
                    model.searchHint = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(muted)
                }
                .buttonStyle(.plain)
            }
            Button {
                searchFocused = false
                model.search()
            } label: {
                Text("搜索")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(panel)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 15)
        .padding(.trailing, 7)
        .frame(height: 52)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(border, lineWidth: 1))
        .padding(.horizontal, 14)
    }

    private var searchPanel: some View {
        VStack(spacing: 0) {
            if model.searching {
                HStack(spacing: 9) {
                    ProgressView().tint(accent)
                    Text("正在搜索").foregroundStyle(muted)
                    Spacer()
                }
                .font(.system(size: 13))
                .padding(14)
            } else if model.searchResults.isEmpty {
                Text(model.searchHint)
                    .font(.system(size: 13))
                    .foregroundStyle(muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(model.searchResults) { hit in
                            Button {
                                searchFocused = false
                                model.applySearchResult(hit)
                                model.searchResults = []
                                model.searchHint = ""
                            } label: {
                                HStack(spacing: 11) {
                                    Image(systemName: "mappin.and.ellipse")
                                        .foregroundStyle(accent)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(hit.title).foregroundStyle(ink).lineLimit(1)
                                        Text(String(format: "%.6f, %.6f", hit.lat, hit.lon))
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(muted)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.left")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(muted)
                                }
                                .font(.system(size: 14, weight: .medium))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Rectangle().fill(border).frame(height: 1).padding(.leading, 42)
                        }
                    }
                }
                .frame(maxHeight: 250)
            }
        }
        .background(panel.opacity(0.96), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(border, lineWidth: 1))
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    private var targetCard: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Label("目标位置", systemImage: "scope")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(muted)
                Spacer()
                HStack(spacing: 6) {
                    Circle().fill(systemColor).frame(width: 6, height: 6)
                    Text(model.sysSwitch.rawValue)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(systemColor)
                }
            }

            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text(model.sendingText)
                    .font(.system(size: 19, weight: .medium, design: .monospaced))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                Text("已发 \(model.sentCount)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(muted)
            }

            Button { model.useMapCenter() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "location.circle.fill")
                        .font(.system(size: 19, weight: .semibold))
                    Text("设为目标")
                        .font(.system(size: 16, weight: .bold))
                    Spacer()
                    Text("发送位置")
                        .font(.system(size: 12, weight: .semibold))
                        .opacity(0.78)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(panel)
                .padding(.horizontal, 16)
                .frame(height: 52)
                .background(
                    LinearGradient(colors: [accent, Color(red: 0.58, green: 0.86, blue: 0.34)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 15))
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Circle().fill(stateColor).frame(width: 6, height: 6)
                Text(model.state.rawValue)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(muted)
                Spacer()
                Text("拖动地图移动准星 · 点地图直接选点")
                    .font(.system(size: 10))
                    .foregroundStyle(muted.opacity(0.85))
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(border, lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 22, y: 8)
    }

    private func mapAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .frame(width: 82, height: 38)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var logSheet: some View {
        NavigationView {
            VStack(spacing: 12) {
                HStack(spacing: 7) {
                    logToggle(model.verbose ? "详细 ✓" : "详细") { model.verbose.toggle() }
                    logToggle(model.autoCopy ? "自动复制 ✓" : "自动复制") { model.autoCopy.toggle() }
                    logToggle(model.geoFix ? "纠偏 ✓" : "纠偏") {
                        model.geoFix.toggle()
                        model.applyCoordSysChange()
                    }
                    Spacer(minLength: 0)
                    logToggle("复制") { model.copyLogToClipboard() }
                    logToggle("分享") { showShareLogs = true }
                }

                if !model.copyTip.isEmpty {
                    Text(model.copyTip)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(model.logLines.enumerated()), id: \.offset) { index, line in
                                Text(line)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(ink.opacity(0.84))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                                    .id(index)
                            }
                        }
                        .padding(.vertical, 5)
                    }
                    .onChange(of: model.logLines.count) { count in
                        if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
                    }
                }
            }
            .padding(14)
            .background(panel.ignoresSafeArea())
            .navigationTitle("运行日志")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showShareLogs) {
            ActivitySheet(items: [model.logLines.joined(separator: "\n")])
        }
    }

    private var deviceSheet: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 9) {
                    ForEach(model.devices.sorted { $0.rssi > $1.rssi }) { device in
                        Button {
                            showDevices = false
                            model.connectTo(device)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "dot.radiowaves.left.and.right")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(accent)
                                    .frame(width: 38, height: 38)
                                    .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(device.name.isEmpty ? "(无名)" : device.name)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(ink)
                                    Text(device.services)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(muted)
                                }
                                Spacer()
                                Text("\(device.rssi) dBm")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(muted)
                            }
                            .padding(12)
                            .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 15))
                            .overlay(RoundedRectangle(cornerRadius: 15).stroke(border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
            }
            .background(panel.ignoresSafeArea())
            .navigationTitle("附近设备 · \(model.devices.count)")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }

    private func logToggle(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .background(.white.opacity(0.07), in: Capsule())
            .buttonStyle(.plain)
    }

    private func locateMe() {
        if let coordinate = model.manualMode ? model.manualCoord : nil {
            model.mapFocus = coordinate
            model.mapFocusToken += 1
        } else if let coordinate = model.lastKnownCoord {
            model.mapFocus = coordinate
            model.mapFocusToken += 1
        }
    }

    private var stateColor: Color {
        switch model.state {
        case .running: return accent
        case .scanning, .connecting, .authing: return Color.orange
        case .waiting: return Color(red: 1.0, green: 0.42, blue: 0.35)
        case .idle: return muted
        }
    }

    private var systemColor: Color {
        switch model.sysSwitch {
        case .effective: return accent
        case .notEffective: return Color(red: 1.0, green: 0.55, blue: 0.40)
        case .checking: return Color(red: 0.45, green: 0.80, blue: 0.94)
        case .unknown: return muted
        }
    }
}

private struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
