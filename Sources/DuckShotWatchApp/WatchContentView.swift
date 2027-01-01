import SwiftUI
import DuckShotCore

struct WatchContentView: View {
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @ObservedObject var controller: MotionController
    @ObservedObject var sender: WatchSessionSender
    @State private var showCalibrationSheet = false
    @State private var showPerformanceSheet = false
    private let options = PerformanceOptions.current

    var body: some View {
        Group {
            if isLuminanceReduced {
                // Always On (kararmış ekran): minimum güç tüketimli sade durum ekranı.
                VStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 12, height: 12)
                    Text("Duck Shot Aktif")
                        .font(.headline)
                    Text(connectionLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Bileği kaldırın veya ekrana dokunun")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding()
            } else {
                activeControlsView
            }
        }
        .sheet(isPresented: $showCalibrationSheet) {
            PinchCalibrationWatchView(controller: controller)
        }
        .sheet(isPresented: $showPerformanceSheet) {
            PerformanceSettingsView()
        }
        .onAppear {
            controller.start()
        }
        .onChange(of: isLuminanceReduced) { _, reduced in
            controller.updateScreenDimmed(reduced)
        }
    }

    private var activeControlsView: some View {
        ScrollView {
            VStack(spacing: 8) {
                // Bağlantı ve sensör frekansı üst bilgisi
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                    Text(connectionLabel)
                        .font(.caption2)
                        .lineLimit(1)
                    Spacer()
                    if options.ui, options.diagnostics, options.sensors {
                        Text(String(format: "%.0f Hz", controller.sensorFrequencyHz))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                // Dokunarak Ateş Etme düğmesi (korunan manuel seçenek + AssistiveTouch uyumlu)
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
                .disabled(!options.sensors)

                // Parmak birleştirme ve ateş titreşimi ayarları
                Toggle("Parmak Ateşi", isOn: $controller.pinchEnabled)
                    .font(.caption)
                    .disabled(!options.sensors)

                Toggle("Ateş Titreşimi", isOn: $controller.hapticOnFireEnabled)
                    .font(.caption)
                    .disabled(!options.haptics)

                if options.sensors, controller.pinchEnabled {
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
                .disabled(!options.sensors)

                // Otomatik 20-tekrarlı Parmak Kalibrasyon Modu
                Button {
                    showCalibrationSheet = true
                } label: {
                    Label("Otomatik Kalibrasyon", systemImage: "hand.pinch")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.purple)
                .disabled(!options.sensors)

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
                .disabled(!options.sensors || !options.diagnostics)

                // Son ateş, kayıt ve gecikme özeti
                VStack(alignment: .leading, spacing: 2) {
                    if options.ui {
                        Text(controller.lastFireLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if controller.activeCalibrationProfile != nil {
                        Text("Kalibrasyon profili kayıtlı")
                            .font(.caption2)
                            .foregroundStyle(.purple)
                    }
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

                Button("Performans testi") { showPerformanceSheet = true }
                    .font(.caption)
            }
            .padding(.horizontal, 6)
        }
    }

    private var connectionLabel: String {
        if !options.watch { return "Bağlantı kapalı" }
        if !options.ui { return "Canlı arayüz kapalı" }
        return sender.connectionStatus.displayNameTR
    }

    private var statusColor: Color {
        guard options.ui, options.watch else { return .gray }
        switch sender.connectionStatus {
        case .connected: return .green
        case .reconnecting: return .orange
        default: return .red
        }
    }
}

/// Elle düğmeye basma zorunluluğu olmayan tam otomatik 20-tekrarlı parmak kalibrasyonu ekranı.
private struct PinchCalibrationWatchView: View {
    @ObservedObject var controller: MotionController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                switch controller.calibrationPhase {
                case .idle:
                    Text("Otomatik Kalibrasyon")
                        .font(.headline)
                    Text("1) 5 sn normal bilek hareketi\n2) 20 parmak birleştirme otomatik algılanır\nDüğmeye basmanız gerekmez.")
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
                    Text("Nişan alır gibi hareket edin, parmak birleştirmeyin.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("İptal", role: .destructive) {
                        controller.cancelPinchCalibration()
                    }
                    .font(.caption2)

                case .recordingPinchTrials(let completed, let target):
                    Text("Otomatik • \(completed)/\(target)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.purple)
                    ProgressView(value: Double(completed), total: Double(target))
                        .tint(.green)
                    Text(controller.calibrationGuidanceText.isEmpty ? "Parmağınızı birleştirin" : controller.calibrationGuidanceText)
                        .font(.caption2.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.green)
                    Text("Algılanan: \(controller.calibrationAutoDetectedCount) • Zayıf: \(controller.calibrationMissedCount)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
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
                            format: "Algılanan: %d/20\nNormal P95: %.3fG\nParmak P25: %.3fG\nYeni Eşik: %.3fG",
                            profile.autoDetectedCount,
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
