import SwiftUI
import MapKit
import UIKit

/// 落点：以地图为主，搜索、目标点和尾插控制集中在轻量浮层中。
struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    @State private var showLog = false
    @State private var showDevices = false
    @State private var showShareLogs = false
    @FocusState private var searchFocused: Bool

    private let accent = Color(red: 0.96, green: 0.36, blue: 0.25)
    private let ink = Color(red: 0.12, green: 0.16, blue: 0.15)
    private let muted = Color(red: 0.43, green: 0.48, blue: 0.46)
    private let line = Color(red: 0.90, green: 0.92, blue: 0.91)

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

            MapCrosshair()
                .offset(y: -28)

            VStack(spacing: 0) {
                searchBar
                if !model.permissionHint.isEmpty {
                    Text(model.permissionHint)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.orange)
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
                    Button { locateMe() } label: {
                        Image(systemName: "location.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(width: 48, height: 48)
                            .background(.white, in: Circle())
                            .overlay(Circle().stroke(line, lineWidth: 1))
                            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 12)

                targetPanel
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
        }
        .background(Color(red: 0.96, green: 0.97, blue: 0.96))
        .preferredColorScheme(.light)
        .sheet(isPresented: $showLog) { logSheet }
        .sheet(isPresented: $showDevices) { deviceSheet }
        .onChange(of: scenePhase) { phase in
            if phase != .active { model.appDidEnterBackground() }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 11) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(muted)
            TextField("搜索地点或坐标", text: $model.searchText)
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
                    Image(systemName: "xmark.circle.fill").foregroundStyle(muted.opacity(0.65))
                }
                .buttonStyle(.plain)
            }

            Button {
                searchFocused = false
                model.search()
            } label: {
                Text("搜索")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
        .background(.white, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).stroke(line, lineWidth: 1))
        .shadow(color: .black.opacity(0.09), radius: 14, y: 5)
        .padding(.horizontal, 14)
        .padding(.top, 8)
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
                                    Image(systemName: "mappin.circle.fill")
                                        .font(.system(size: 18))
                                        .foregroundStyle(accent)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(hit.title)
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundStyle(ink)
                                            .lineLimit(1)
                                        Text(String(format: "%.6f, %.6f", hit.lat, hit.lon))
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(muted)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.left")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(muted)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Rectangle().fill(line).frame(height: 1).padding(.leading, 44)
                        }
                    }
                }
                .frame(maxHeight: 250)
            }
        }
        .background(.white, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(line, lineWidth: 1))
        .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    private var targetPanel: some View {
        VStack(spacing: 13) {
            Capsule()
                .fill(Color(red: 0.82, green: 0.84, blue: 0.83))
                .frame(width: 34, height: 4)
                .padding(.top, 2)

            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle().fill(stateColor).frame(width: 7, height: 7)
                        Text(model.state.rawValue)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(ink)
                        if !model.deviceName.isEmpty && model.deviceName != "—" {
                            Text("· \(model.deviceName)")
                                .font(.system(size: 11))
                                .foregroundStyle(muted)
                                .lineLimit(1)
                        }
                    }
                    Text(model.sendingText)
                        .font(.system(size: 18, weight: .medium, design: .monospaced))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(model.sysSwitch.rawValue)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(systemColor)
                    Text("已发 \(model.sentCount)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(muted)
                }
            }

            HStack(spacing: 6) {
                Text("手机当前")
                    .foregroundStyle(muted)
                Text(model.actualLocationText)
                    .foregroundStyle(ink.opacity(0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 2)
                Text(model.sysDelta >= 0 ? String(format: "距目标 %.0f m", model.sysDelta) : "距目标 —")
                    .foregroundStyle(muted)
                    .fixedSize()
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))

            Button { model.useMapCenter() } label: {
                HStack(spacing: 9) {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 14, weight: .semibold))
                    Text("发送到此位置")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Image(systemName: "arrow.right")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(height: 48)
                .background(accent, in: RoundedRectangle(cornerRadius: 13))
            }
            .buttonStyle(.plain)

            HStack(spacing: 0) {
                panelAction("重连", symbol: "arrow.clockwise") { model.restart() }
                actionDivider
                panelAction("设备", symbol: "dot.radiowaves.left.and.right") { showDevices = true }
                actionDivider
                panelAction("日志", symbol: "text.alignleft") { showLog = true }
            }
            .frame(height: 34)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .background(.white, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(line, lineWidth: 1))
        .shadow(color: .black.opacity(0.14), radius: 18, y: 6)
    }

    private var actionDivider: some View {
        Rectangle().fill(line).frame(width: 1, height: 20)
    }

    private func panelAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(muted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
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
                        .foregroundStyle(Color.green)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(model.logLines.enumerated()), id: \.offset) { index, item in
                                Text(item)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(ink.opacity(0.88))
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
            .background(Color(red: 0.97, green: 0.98, blue: 0.97).ignoresSafeArea())
            .navigationTitle("运行日志")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.light)
        .sheet(isPresented: $showShareLogs) {
            ActivitySheet(items: [model.logLines.joined(separator: "\n")])
        }
    }

    private var deviceSheet: some View {
        NavigationView {
            List {
                if model.devices.isEmpty {
                    Text("正在搜索附近设备…")
                        .foregroundStyle(muted)
                }
                ForEach(model.devices.sorted { $0.rssi > $1.rssi }) { device in
                    Button {
                        showDevices = false
                        model.connectTo(device)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .foregroundStyle(accent)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(device.name.isEmpty ? "(无名)" : device.name)
                                    .font(.system(size: 14, weight: .medium))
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
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("附近设备 · \(model.devices.count)")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.light)
    }

    private func logToggle(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.05), in: Capsule())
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
        case .running: return Color(red: 0.15, green: 0.62, blue: 0.35)
        case .scanning, .connecting, .authing: return Color.orange
        case .waiting: return accent
        case .idle: return muted
        }
    }

    private var systemColor: Color {
        switch model.sysSwitch {
        case .effective: return Color(red: 0.15, green: 0.62, blue: 0.35)
        case .notEffective: return accent
        case .checking: return Color(red: 0.25, green: 0.55, blue: 0.74)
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
