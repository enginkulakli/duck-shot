import SwiftUI
import DuckShotCore

/// Gerçek zamanlı bağlantı, sensör, performans (açılış, FPS, kare süresi, CPU, bellek),
/// jiroskop, ateş hareketi ve yanlış ateşleme tanılama ekranı (v0.4.1).
struct DiagnosticsView: View {
    @ObservedObject var receiver: WatchSessionReceiver
    @Environment(\.dismiss) private var dismiss

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    var body: some View {
        NavigationStack {
            List {
                Section("Performans ve Bellek (v0.4.1)") {
                    metricRow(
                        title: "Derleme Modu",
                        value: receiver.diagnostics.buildConfiguration.isEmpty
                            ? PerformanceProfiler.buildConfigurationName
                            : receiver.diagnostics.buildConfiguration,
                        color: isDebugBuild ? .orange : .green
                    )
                    if isDebugBuild {
                        Text("Debug (-Onone) derlemesi Swift optimizasyonlarını kapatır ve gerçek cihazda FPS'yi düşürebilir. Kesin 60 FPS ölçümü için Xcode'da Release veya Product → Profile (⌘I) kullanın.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    metricRow(
                        title: "Açılış Süresi",
                        value: receiver.diagnostics.startupDurationMs > 0
                            ? String(format: "%.0f ms", receiver.diagnostics.startupDurationMs)
                            : "Ölçülüyor..."
                    )
                    metricRow(
                        title: "Görsel Kaynağı",
                        value: receiver.diagnostics.assetsLoadedFromAtlas ? "Texture Atlas (Ön Yüklemeli)" : "Yedek Önbellek",
                        color: receiver.diagnostics.assetsLoadedFromAtlas ? .green : .orange
                    )
                    metricRow(
                        title: "Oyun FPS",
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
                    metricRow(
                        title: "Uygulama CPU Kullanımı",
                        value: String(format: "%.1f%%", receiver.diagnostics.cpuUsagePercent)
                    )
                    metricRow(
                        title: "Fiziksel Bellek (phys_footprint)",
                        value: String(format: "%.1f MB", receiver.diagnostics.memoryUsageMB)
                    )
                }

                Section("Bağlantı ve Frekans") {
                    metricRow(
                        title: "Bağlantı Durumu",
                        value: receiver.diagnostics.connectionStatus.displayNameTR,
                        color: statusColor
                    )
                    metricRow(
                        title: "Sensör Frekansı (Watch)",
                        value: String(format: "%.1f Hz", receiver.diagnostics.sensorFrequencyHz)
                    )
                    metricRow(
                        title: "Veri Aktarım Frekansı",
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
            .navigationTitle("Tanılama")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Kapat") {
                        dismiss()
                    }
                }
            }
            .onAppear {
                receiver.setSystemMetricsMonitoringEnabled(true)
            }
            .onDisappear {
                receiver.setSystemMetricsMonitoringEnabled(false)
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
