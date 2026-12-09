import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            statusCard
            coordCard
            hintCard
            logCard
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Color(red: 0.07, green: 0.08, blue: 0.10).ignoresSafeArea())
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

    private var coordCard: some View {
        VStack(spacing: 10) {
            row("纬度", model.latText)
            row("经度", model.lonText)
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
            .frame(maxHeight: 260)
            .background(Color.black.opacity(0.35))
            .cornerRadius(12)
            .onChange(of: model.logLines.count) { count in
                if count > 0 {
                    proxy.scrollTo(count - 1, anchor: .bottom)
                }
            }
        }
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

    private var dotColor: Color {
        switch model.state {
        case .running: return Color(red: 0.2, green: 0.85, blue: 0.45)
        case .scanning, .connecting, .authing: return Color(red: 0.95, green: 0.75, blue: 0.2)
        case .waiting: return Color(red: 0.95, green: 0.45, blue: 0.2)
        case .idle: return Color.white.opacity(0.3)
        }
    }
}
