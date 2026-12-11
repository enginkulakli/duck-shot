import SwiftUI
import DuckShotCore

struct WatchContentView: View {
    @ObservedObject var controller: MotionController
    @ObservedObject var sender: WatchSessionSender
    @State private var showCalibrationSheet = false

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

                // Dokunarak Ateş Etme düğmesi (korunur + AssistiveTouch odak/dokunma uyumlu)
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
                .accessibilityLabel("Ateş Et")
                .accessibilityHint("Ekrana dokunarak veya AssistiveTouch ile ateş eder")

                // Nişangâh kalibrasyon (merkezleme) düğmesi
                Button {
                    controller.calibrate()
                } label: {
                    Label("Kalibre Et", systemImage: "dot.scope")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.blue)

                // Parmak birleştirme algılama ayarları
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

                // 60 Hz / 100 Hz örnekleme hızı seçimi
                Picker("Sensör Hızı", selection: $controller.samplingRate) {
                    ForEach(SensorSamplingRate.allCases) { rate in
                        Text(rate.displayNameTR).tag(rate)
                    }
                }
                .pickerStyle(.navigationLink)
                .font(.caption)

                // 20-tekrarlı Parmak Kalibrasyon Modu
                Button {
                    showCalibrationSheet = true
                } label: {
                    Label("20x Parmak Kalibrasyonu", systemImage: "hand.pinch")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.purple)

                // Ham sensör CSV kayıt düğmesi
                Button {
                    controller.toggleRawCSVRecording()
                } label: {
                    Label(
                        controller.isRecordingCSV ? "Kaydı Bitir & Gönder" : "Ham CSV Kaydet",
                        systemImage: controller.isRecordingCSV ? "stop.circle.fill" : "record.circle"
                    )
                    .font(.caption2.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(controller.isRecordingCSV ? .orange : .green)

                // Son ateş, kayıt ve gecikme özeti
                VStack(alignment: .leading, spacing: 2) {
                    Text(controller.lastFireLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if controller.isRecordingCSV {
                        Text("Kayıt: \(controller.recordedSampleCount) örnek")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.orange)
                    } else if !controller.lastCSVTransferStatus.isEmpty {
                        Text(controller.lastCSVTransferStatus)
                            .font(.caption2)
                            .foregroundStyle(.green)
                    }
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
        .sheet(isPresented: $showCalibrationSheet) {
            PinchCalibrationWatchView(controller: controller)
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

/// 20 tekrarlı parmak birleştirme + normal bilek hareketi karşılaştırmalı kalibrasyon ekranı.
private struct PinchCalibrationWatchView: View {
    @ObservedObject var controller: MotionController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                switch controller.calibrationPhase {
                case .idle:
                    Text("Parmak Kalibrasyonu")
                        .font(.headline)
                    Text("1) 5 sn normal bilek hareketi\n2) 20 kez parmak birleştirme\nCSV otomatik iPhone'a gönderilir.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Başlat") {
                        controller.startPinchCalibration()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)

                case .recordingNormalWrist:
                    Text("Aşama 1/2")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.orange)
                    Text("Normal Bilek Hareketi")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Text("\(controller.calibrationNormalSecondsLeft) sn")
                        .font(.title2.monospacedDigit().weight(.bold))
                    Text("Nişan alır gibi bileğinizi hareket ettirin, parmak birleştirmeyin.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("İptal", role: .destructive) {
                        controller.cancelPinchCalibration()
                    }
                    .font(.caption2)

                case .recordingPinchTrials(let completed, let target):
                    Text("Aşama 2/2 • \(completed)/\(target)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.purple)
                    Text("1 kez parmak birleştirip basın")
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                    Button {
                        controller.recordNextPinchTrial()
                    } label: {
                        Text("Deneme \(completed + 1)/\(target) Kaydet")
                            .font(.footnote.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    Button("İptal", role: .destructive) {
                        controller.cancelPinchCalibration()
                    }
                    .font(.caption2)

                case .completed(let profile):
                    Text("Kalibrasyon Tamam")
                        .font(.headline)
                        .foregroundStyle(.green)
                    Text(profile.summaryTR)
                        .font(.caption2)
                        .multilineTextAlignment(.center)
                    Text(
                        String(
                            format: "Normal P95: %.3fG\nParmak P25: %.3fG\nYeni Eşik: %.3fG",
                            profile.normalWristP95ImpulseG,
                            profile.pinchP25ImpulseG,
                            profile.recommendedConfig.impulseThresholdG
                        )
                    )
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    Button("Kapat") {
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(.horizontal, 6)
        }
    }
}
