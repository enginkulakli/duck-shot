import SwiftUI
import DuckShotCore

struct WatchContentView: View {
    @ObservedObject var controller: MotionController
    @ObservedObject var sender: WatchSessionSender

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                // Bağlantı ve sensör frekansı üst bilgisi
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                    Text(sender.connectionStatus.displayNameTR)
                        .font(.caption2)
                        .lineLimit(1)
                    Spacer()
                    Text(String(format: "%.0f Hz", controller.sensorFrequencyHz))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                // Yedek / Doğrudan Dokunarak Ateş Etme düğmesi
                Button {
                    controller.manualTapFire()
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "scope")
                            .font(.title3)
                        Text("ATEŞ ET")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)

                // Kalibrasyon (merkezleme) düğmesi
                Button {
                    controller.calibrate()
                } label: {
                    Label("Kalibre Et", systemImage: "dot.scope")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.blue)

                // Parmak birleştirme algılama ayarı
                Toggle("Parmak Ateşi", isOn: $controller.pinchEnabled)
                    .font(.caption)

                if controller.pinchEnabled {
                    Picker("Eşik", selection: $controller.pinchThresholdLevel) {
                        ForEach(MotionController.PinchThresholdLevel.allCases) { level in
                            Text(level.rawValue).tag(level)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    .font(.caption)
                }

                // Son ateş ve gecikme özeti
                VStack(alignment: .leading, spacing: 2) {
                    Text(controller.lastFireLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if sender.lastRTTMs > 0 {
                        Text(String(format: "Gecikme: %.0f ms", sender.lastRTTMs))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
            }
            .padding(.horizontal, 6)
        }
        .onAppear {
            controller.start()
        }
        .onDisappear {
            controller.stop()
        }
    }

    private var statusColor: Color {
        switch sender.connectionStatus {
        case .connected: return .green
        case .reconnecting: return .orange
        default: return .red
        }
    }
}
