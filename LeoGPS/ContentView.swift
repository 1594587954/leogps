import SwiftUI
import MapKit

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var searchFocused: Bool
    @State private var showDevices = false
    @State private var showLogs = false
    @State private var showFavAlert = false
    @State private var favName = ""
    private let ink = Color(red: 0.10, green: 0.16, blue: 0.27)
    private let muted = Color(red: 0.40, green: 0.47, blue: 0.58)
    private let blue = Color(red: 0.18, green: 0.40, blue: 0.76)
    private let teal = Color(red: 0.12, green: 0.57, blue: 0.55)
    private let surface = Color(red: 0.97, green: 0.98, blue: 1.0)

    var body: some View {
        ZStack {
            MapPicker(coord: $model.manualCoord, actual: model.lastKnownMapCoordinate,
                      focus: model.mapFocus, focusToken: model.mapFocusToken,
                      land: model.landCoord, landToken: model.landToken,
                      onPick: { model.pickManual($0) },
                      onCenterChange: { model.mapCenter = $0 }).ignoresSafeArea()
            MapCrosshair()
            VStack(spacing: 0) {
                topBar
                searchBar
                if !model.permissionHint.isEmpty { permissionNote }
                if !model.searchResults.isEmpty || !model.searchHint.isEmpty { searchPanel }
                Spacer(minLength: 18)
                jumpRow
                controlDock.padding(.top, 10)
            }
            .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 8)
        }
        .background(surface).preferredColorScheme(.light)
        .alert("收藏当前定位", isPresented: $showFavAlert) {
            if #available(iOS 16.0, *) {
                TextField("名称，例如 公司 / 家", text: $favName)
            }
            Button("取消", role: .cancel) { favName = "" }
            Button("保存") {
                model.addFavorite(name: favName)
                favName = ""
            }
        } message: {
            Text(model.targetCoordText ?? "还没有选点")
        }
        .sheet(isPresented: $showLogs) { DiagnosticsSheet(model: model) }
        .sheet(isPresented: $showDevices) {
            DeviceSheet(model: model) { device in showDevices = false; model.connectTo(device) }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active { model.appDidEnterBackground() }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(blue)
                Image(systemName: "scope").font(.system(size: 19, weight: .semibold)).foregroundStyle(.white)
            }.frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text("落点").font(.system(size: 19, weight: .bold, design: .rounded)).foregroundStyle(ink)
                Text("位置控制台").font(.system(size: 10, weight: .medium)).foregroundStyle(muted)
            }
            Spacer()
            Button { showDevices = true } label: {
                HStack(spacing: 6) {
                    Circle().fill(stateColor).frame(width: 7, height: 7)
                    Text(model.deviceName == "—" ? model.state.rawValue : model.deviceName)
                        .font(.system(size: 11, weight: .semibold)).lineLimit(1).frame(maxWidth: 94)
                }
                .foregroundStyle(ink).padding(.horizontal, 10).frame(height: 34)
                .background(.white.opacity(0.94), in: Capsule())
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(surface.opacity(0.92), in: RoundedRectangle(cornerRadius: 17)).padding(.bottom, 9)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold)).foregroundStyle(blue)
            TextField("地点名称或经纬度", text: $model.searchText)
                .font(.system(size: 14, weight: .medium)).foregroundStyle(ink).submitLabel(.search)
                .focused($searchFocused).onSubmit { searchFocused = false; model.search() }
            if !model.searchText.isEmpty {
                Button {
                    model.searchText = ""; model.searchResults = []; model.searchHint = ""
                } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(muted.opacity(0.65)) }
                    .buttonStyle(.plain)
            }
            Rectangle().fill(Color(red: 0.88, green: 0.90, blue: 0.94)).frame(width: 1, height: 20)
            Button { searchFocused = false; model.search() } label: {
                Text(model.searching ? "查找中" : "查找").font(.system(size: 13, weight: .bold)).foregroundStyle(blue)
            }.disabled(model.searching).buttonStyle(.plain)
        }
        .padding(.horizontal, 14).frame(height: 48)
        .background(.white.opacity(0.96), in: RoundedRectangle(cornerRadius: 13)).padding(.horizontal, 3)
    }

    private var permissionNote: some View {
        Text(model.permissionHint).font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color(red: 0.56, green: 0.38, blue: 0.08))
            .padding(.horizontal, 11).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(red: 1.0, green: 0.96, blue: 0.83), in: RoundedRectangle(cornerRadius: 10)).padding(.top, 7)
    }

    private var searchPanel: some View {
        VStack(spacing: 0) {
            if model.searching {
                HStack(spacing: 8) { ProgressView().tint(blue); Text("正在查找位置").foregroundStyle(muted); Spacer() }
                    .font(.system(size: 12, weight: .medium)).padding(12)
            } else if model.searchResults.isEmpty {
                Text(model.searchHint).font(.system(size: 12, weight: .medium)).foregroundStyle(muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(model.searchResults) { hit in
                            Button {
                                searchFocused = false; model.applySearchResult(hit)
                                model.searchResults = []; model.searchHint = ""
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "mappin.and.ellipse").foregroundStyle(blue)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(hit.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink).lineLimit(1)
                                        Text(hit.subtitle.isEmpty ? String(format: "%.6f, %.6f", hit.lat, hit.lon) : hit.subtitle)
                                            .font(.system(size: 10)).foregroundStyle(muted).lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.left").font(.system(size: 10, weight: .semibold)).foregroundStyle(muted)
                                }.padding(.horizontal, 13).padding(.vertical, 10).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            if hit.id != model.searchResults.last?.id { Divider().padding(.leading, 38) }
                        }
                    }
                }.frame(maxHeight: 210)
            }
        }
        .background(.white.opacity(0.98), in: RoundedRectangle(cornerRadius: 13)).padding(.horizontal, 3).padding(.top, 6)
    }

    private var jumpRow: some View {
        HStack(spacing: 8) {
            Spacer()
            pill("目前定位", symbol: "scope") { model.focusTarget() }
            pill("手机位置", symbol: "location.fill") { model.focusActual() }
        }.padding(.bottom, 3)
    }

    private func pill(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) { Image(systemName: symbol); Text(title) }
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(ink)
                .padding(.horizontal, 12).frame(height: 36).background(.white.opacity(0.96), in: Capsule())
        }.buttonStyle(.plain)
    }

    private var controlDock: some View {
        VStack(spacing: 10) {
            favoritesStrip
            statusLine
            Button { model.useMapCenter() } label: {
                HStack(spacing: 9) {
                    Image(systemName: "scope"); Text("设为目标并发送"); Spacer(); Image(systemName: "arrow.right")
                }
                .font(.system(size: 14, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 15)
                .frame(height: 45).background(ink, in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain)
            HStack(spacing: 8) {
                dockAction("连接", symbol: "dot.radiowaves.left.and.right") { showDevices = true }
                dockAction("重新连接", symbol: "arrow.clockwise") { model.restart() }
                dockAction("诊断日志", symbol: "waveform.path") { showLogs = true }
            }
        }
        .padding(13).background(Color.white.opacity(0.97), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white, lineWidth: 1))
        .shadow(color: ink.opacity(0.10), radius: 18, y: 6)
    }

    /// 收藏夹：点一条直接跳过去并发送；长按删除
    private var favoritesStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(model.favorites) { place in
                    Button { model.goToFavorite(place) } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "mappin").font(.system(size: 9, weight: .bold))
                            Text(place.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                        }
                        .foregroundStyle(ink).padding(.horizontal, 10).frame(height: 30)
                        .background(surface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) { model.removeFavorite(place) } label: {
                            Label("删除「\(place.name)」", systemImage: "trash")
                        }
                    }
                }
                Button {
                    favName = ""
                    showFavAlert = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                        Text("收藏").font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(blue).padding(.horizontal, 10).frame(height: 30)
                    .background(blue.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 只留实际位置和它与目标点的相差
    private var statusLine: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("实际位置").font(.system(size: 10, weight: .semibold)).foregroundStyle(muted)
                Text(model.actualLocationText)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.62)
                Spacer(minLength: 2)
            }
            HStack(spacing: 7) {
                Image(systemName: model.sysSwitch == .effective ? "checkmark.circle.fill" : "circle.dotted")
                    .foregroundStyle(model.sysSwitch == .effective ? teal : muted)
                Text(model.sysSwitch.rawValue).foregroundStyle(ink)
                Spacer()
                Text(model.sysDelta >= 0 ? String(format: "相差 %.0f m", model.sysDelta) : "相差 —").foregroundStyle(muted)
                Text("· 已发 \(model.sentCount)").foregroundStyle(muted)
            }.font(.system(size: 10, weight: .semibold, design: .rounded))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dockAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)); Text(title).font(.system(size: 10, weight: .semibold)) }
                .foregroundStyle(ink).frame(maxWidth: .infinity).frame(height: 31).background(surface, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain)
    }

    private var stateColor: Color {
        switch model.state {
        case .running: teal
        case .connecting, .authing, .scanning, .waiting: Color(red: 0.85, green: 0.56, blue: 0.12)
        case .diagnosing: blue
        case .idle: muted.opacity(0.65)
        }
    }
}
