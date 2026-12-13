import SwiftUI
import UIKit

struct DiagnosticsSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showShare = false

    private let ink = Color(red: 0.10, green: 0.16, blue: 0.27)
    private let muted = Color(red: 0.40, green: 0.47, blue: 0.58)

    var body: some View {
        NavigationView {
            VStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        toggle(model.verbose ? "蓝牙细节 ✓" : "蓝牙细节") { model.verbose.toggle() }
                        toggle(model.autoCopy ? "自动复制 ✓" : "自动复制") { model.autoCopy.toggle() }
                        toggle(model.geoFix ? "纠偏 ✓" : "纠偏") {
                            model.geoFix.toggle()
                            model.applyCoordSysChange()
                        }
                        toggle("复制") { model.copyLogToClipboard() }
                        toggle("分享") { showShare = true }
                    }
                }
                if !model.copyTip.isEmpty {
                    Text(model.copyTip).font(.system(size: 11, weight: .medium)).foregroundStyle(.green)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 7) {
                            ForEach(Array(model.logLines.enumerated()), id: \.offset) { index, line in
                                Text(line).font(.system(size: 11, design: .monospaced)).foregroundStyle(ink)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled).id(index)
                            }
                        }.padding(.vertical, 6)
                    }
                    .onChange(of: model.logLines.count) { count in
                        if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
                    }
                }
            }
            .padding(14)
            .background(Color(red: 0.96, green: 0.97, blue: 0.99).ignoresSafeArea())
            .navigationTitle("诊断日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("完成") { dismiss() } } }
        }
        .preferredColorScheme(.light)
        .sheet(isPresented: $showShare) {
            ActivitySheet(items: [model.logLines.joined(separator: "\n")])
        }
    }

    private func toggle(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.white, in: Capsule())
            .buttonStyle(.plain)
    }
}

struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
