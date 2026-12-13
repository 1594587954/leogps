import SwiftUI

struct DeviceSheet: View {
    @ObservedObject var model: AppModel
    let onSelect: (SeenDevice) -> Void
    @Environment(\.dismiss) private var dismiss

    private let ink = Color(red: 0.10, green: 0.16, blue: 0.27)
    private let muted = Color(red: 0.40, green: 0.47, blue: 0.58)
    private let blue = Color(red: 0.18, green: 0.40, blue: 0.76)

    var body: some View {
        NavigationView {
            List {
                if model.devices.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("正在查找附近设备")
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(ink)
                        Text("确认尾插已上电，且未被其他 App 连接。")
                            .font(.system(size: 12)).foregroundStyle(muted)
                    }
                    .padding(.vertical, 8)
                }
                ForEach(model.devices.sorted { $0.rssi > $1.rssi }) { device in
                    Button { onSelect(device) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.system(size: 17, weight: .semibold)).foregroundStyle(blue).frame(width: 28)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(device.name.isEmpty ? "未命名设备" : device.name)
                                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(ink)
                                Text(device.services.isEmpty ? "服务尚未读取" : device.services)
                                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(muted).lineLimit(1)
                            }
                            Spacer()
                            Text("\(device.rssi) dBm")
                                .font(.system(size: 10, design: .monospaced)).foregroundStyle(muted)
                        }
                    }
                    .listRowBackground(Color.white)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.96, green: 0.97, blue: 0.99))
            .navigationTitle("附近尾插 · \(model.devices.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("完成") { dismiss() } } }
        }
        .preferredColorScheme(.light)
    }
}
