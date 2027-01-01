import SwiftUI
import DuckShotCore

struct DiagnosticsView: View {
    @ObservedObject var receiver: WatchSessionReceiver
    @Environment(\.dismiss) private var dismiss

    private let options = PerformanceOptions.current
    @State private var showOptions = false
    @State private var preparing = false
    @State private var reportURL: URL?
    @State private var exportError: String?

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Performans testi") { showOptions = true }
                    if options.diagnostics {
                        Button(preparing ? "Hazırlanıyor…" : "JSON raporu hazırla") {
                            preparing = true
                            reportURL = nil
                            exportError = nil
                            receiver.exportReport { result in
                                preparing = false
                                switch result {
                                case .success(let url): reportURL = url
                                case .failure(let error): exportError = error.localizedDescription
                                }
                            }
                        }
                        .disabled(preparing)
                        if let reportURL {
                            ShareLink(item: reportURL) {
                                Label("Raporu paylaş", systemImage: "square.and.arrow.up")
                            }
                        }
                        if let exportError { Text(exportError).foregroundStyle(.red) }
                        if !options.ui { Text("Canlı güncellemeler kapalı. Ölçümler rapora kaydediliyor.") }
                    } else {
                        Text("Tanılama kapalı. Bu çalıştırmada ölçüm ve rapor yok.")
                    }
                }
                if options.diagnostics && options.ui {
                    liveSections
                }
            }
            .navigationTitle("Tanılama")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Kapat") {
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showOptions) { PerformanceSettingsView() }
            .onAppear {
                guard options.diagnostics, options.ui else { return }
                let source = receiver
                DispatchQueue.global(qos: .utility).async { source.loadSavedCSVFiles() }
            }
        }
    }

    @ViewBuilder private var liveSections: some View {
        Section("Performans ve Bellek (v0.4.2)") {
            metricRow(
                title: "Derleme Modu",
                value: receiver.diagnostics.buildConfiguration.isEmpty
                    ? PerformanceProfiler.buildConfigurationName
                    : receiver.diagnostics.buildConfiguration,
                color: isDebugBuild ? .orange : .green
            )
            if isDebugBuild {
                Text("Debug (-Onone) derlemesi Swift optimizasyonlarını kapatır ve gerçek cihazda FPS'yi düşürebilir. Karşılaştırmalı ölçüm için Xcode'da Release veya Product → Profile (⌘I) kullanın.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            metricRow(
                title: "Uygulama başlatma → ilk sahne güncellemesi",
                value: receiver.diagnostics.startupDurationMs > 0
                    ? String(format: "%.0f ms", receiver.diagnostics.startupDurationMs)
                    : "Ölçülüyor..."
            )
            metricRow(
                title: "Görsel Kaynağı",
                value: !options.graphics ? "Basit grafikler (atlas atlandı)" :
                    (receiver.diagnostics.assetsLoadedFromAtlas ? "Texture Atlas" : "Yedek görseller"),
                color: receiver.diagnostics.assetsLoadedFromAtlas ? .green : .orange
            )
            metricRow(
                title: "Son pencere (SpriteKit update)",
                value: String(format: "%.1f fps", receiver.diagnostics.fps),
                color: receiver.diagnostics.fps >= 55 ? .green : (receiver.diagnostics.fps >= 30 ? .orange : .red)
            )
            metricRow(
                title: "Kare Süresi (Ort / En Kötü)",
                value: String(
                    format: "%.1f ms / %.1f ms",
                    receiver.diagnostics.frameTimeMs,
                    receiver.diagnostics.worstFrameTimeMs
                ),
                color: receiver.diagnostics.worstFrameTimeMs > 20 ? .orange : .primary
            )
            if receiver.diagnostics.measuredIntervals > 0 {
                metricRow(
                    title: "Ortalama / minimum FPS",
                    value: String(format: "%.2f / %.2f", receiver.diagnostics.averageFPS, receiver.diagnostics.minimumFPS)
                )
                metricRow(
                    title: "Oturum kare süresi (ort. / en uzun)",
                    value: String(format: "%.2f / %.2f ms", receiver.diagnostics.averageFrameMs, receiver.diagnostics.longestFrameMs)
                )
            }
            let sample = PerformanceProfiler.shared.latestSample
            metricRow(
                title: "Uygulama CPU kullanımı",
                value: sample?.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "—"
            )
            metricRow(
                title: "Fiziksel bellek (phys_footprint)",
                value: sample?.memoryMB.map { String(format: "%.1f MiB", $0) } ?? "—"
            )
            let profile = PerformanceProfiler.shared.snapshot()
            metricRow(
                title: "Ana kuyruk gecikmesi ≥100 ms (adet / en uzun)",
                value: String(format: "%d / %.1f ms", profile.mainQueueDelayCount, profile.worstMainQueueDelayMs)
            )
            metricRow(title: "Sahne güncellemesi ≥50 ms", value: "\(profile.slowSceneUpdateCount)")
        }

        Section("Bağlantı ve Frekans") {
            metricRow(
                title: "Bağlantı Durumu",
                value: options.watch ? receiver.diagnostics.connectionStatus.displayNameTR : "Test için kapalı",
                color: statusColor
            )
            metricRow(
                title: "Sensör Frekansı (Watch)",
                value: String(format: "%.1f Hz", receiver.diagnostics.sensorFrequencyHz)
            )
            metricRow(
                title: "Watch gönderimi",
                value: receiver.diagnostics.watchSendHz.map { String(format: "%.1f Hz", $0) } ?? "—"
            )
            metricRow(
                title: "iPhone alımı",
                value: String(format: "%.1f Hz", receiver.diagnostics.transmissionFrequencyHz)
            )
            metricRow(
                title: "İletişim Gecikmesi (Tek Yön Tahmini)",
                value: String(
                    format: "%.1f ms (Ort: %.1f ms)",
                    receiver.diagnostics.latencyMs,
                    receiver.diagnostics.averageLatencyMs
                )
            )
            metricRow(
                title: "Elenen Eski Paket Sayısı",
                value: "\(receiver.diagnostics.droppedStalePackets)"
            )
            metricRow(
                title: "Sensör İşleme Süresi (Watch)",
                value: String(format: "%.2f ms", receiver.diagnostics.sensorProcessingMs)
            )
        }

        Section("Canlı Jiroskop Değerleri (rad/s)") {
            let g = receiver.diagnostics.latestGyro
            HStack {
                gyroCell(axis: "X", value: g.x)
                Spacer()
                gyroCell(axis: "Y", value: g.y)
                Spacer()
                gyroCell(axis: "Z", value: g.z)
            }
            .padding(.vertical, 4)
        }

        Section("Algılanan Ateş Hareketi") {
            if let fire = receiver.diagnostics.lastFireEvent {
                metricRow(title: "Son Ateş Kaynağı", value: fire.source.displayNameTR)
                if fire.source == .pinchGesture {
                    metricRow(
                        title: "Darbe Şiddeti",
                        value: String(format: "%.3f G", fire.impulseStrength)
                    )
                }
                metricRow(
                    title: "Zaman",
                    value: formattedTime(fire.timestamp)
                )
            } else {
                Text("Henüz ateş hareketi algılanmadı")
                    .foregroundStyle(.secondary)
            }
            metricRow(
                title: "Toplam Ateş Sayısı",
                value: "\(receiver.diagnostics.totalFireCount)"
            )
        }

        Section("Yanlış Ateşleme Takibi") {
            metricRow(
                title: "Yanlış Ateşleme Sayısı",
                value: "\(receiver.diagnostics.falseFireCount)",
                color: receiver.diagnostics.falseFireCount > 0 ? .red : .primary
            )

            HStack(spacing: 12) {
                Button {
                    receiver.markFalseFire()
                } label: {
                    Label("Yanlış Ateşleme (+1)", systemImage: "exclamationmark.triangle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)

                Button(role: .destructive) {
                    receiver.resetDiagnosticsCounters()
                } label: {
                    Text("Sayaçları Sıfırla")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }

        Section("Parmak Kalibrasyon Özeti (20x)") {
            if let profile = receiver.latestCalibrationProfile {
                Text(profile.summaryTR)
                    .font(.footnote)
                metricRow(
                    title: "Otomatik Algılanan / Zayıf",
                    value: "\(profile.autoDetectedCount) / \(profile.missedCount)"
                )
                metricRow(
                    title: "Normal Bilek P95 Darbe",
                    value: String(format: "%.3f G", profile.normalWristP95ImpulseG)
                )
                metricRow(
                    title: "Parmak Birleştirme P25 / Medyan",
                    value: String(
                        format: "%.3f / %.3f G",
                        profile.pinchP25ImpulseG,
                        profile.pinchMedianImpulseG
                    )
                )
                metricRow(
                    title: "Ayrım Oranı (SNR)",
                    value: String(format: "%.2fx", profile.separationRatio)
                )
                metricRow(
                    title: "Önerilen Eşik (Darbe / Jerk)",
                    value: String(
                        format: "%.3f G / %.3f G",
                        profile.recommendedConfig.impulseThresholdG,
                        profile.recommendedConfig.jerkThresholdG
                    )
                )
            } else {
                Text("Apple Watch üzerinden \"Otomatik Kalibrasyon\" tamamlandığında özet burada görünür.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }

        Section("Ham Sensör CSV Kayıtları") {
            if receiver.receivedCSVFiles.isEmpty {
                Text("Watch'tan aktarılan CSV kaydı henüz yok. Watch uygulamasından \"Ham CSV Kaydet\" veya \"Otomatik Kalibrasyon\" kullanın.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(receiver.receivedCSVFiles, id: \.self) { url in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(url.lastPathComponent)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                        }
                        Spacer()
                        ShareLink(item: url) {
                            Label("Paylaş", systemImage: "square.and.arrow.up")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .onDelete { offsets in
                    for index in offsets {
                        receiver.deleteCSVFile(receiver.receivedCSVFiles[index])
                    }
                }
            }
        }
    }

    private var isDebugBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    private func metricRow(title: String, value: String, color: Color = .primary) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .font(.body.monospacedDigit().weight(.semibold))
                .foregroundStyle(color)
        }
    }

    private func gyroCell(axis: String, value: Double) -> some View {
        VStack(spacing: 4) {
            Text(axis)
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            Text(String(format: "%+.2f", value))
                .font(.headline.monospacedDigit())
        }
        .frame(minWidth: 72)
    }

    private func formattedTime(_ epoch: Double) -> String {
        let date = Date(timeIntervalSince1970: epoch)
        return Self.timeFormatter.string(from: date)
    }

    private var statusColor: Color {
        switch receiver.diagnostics.connectionStatus {
        case .connected: return .green
        case .reconnecting: return .orange
        default: return .red
        }
    }
}
