import SwiftUI
import DuckShotCore

/// Gerçek zamanlı bağlantı, sensör, gecikme, jiroskop, ateş hareketi ve
/// yanlış ateşleme tanılama ekranı.
struct DiagnosticsView: View {
    @ObservedObject var receiver: WatchSessionReceiver
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Bağlantı ve Frekans") {
                    metricRow(
                        title: "Bağlantı Durumu",
                        value: receiver.diagnostics.connectionStatus.displayNameTR,
                        color: statusColor
                    )
                    metricRow(
                        title: "Sensör Frekansı (Watch)",
                        value: String(format: "%.1f Hz (Hedef: 60 Hz)", receiver.diagnostics.sensorFrequencyHz)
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
                                value: String(format: "%.2f G", fire.impulseStrength)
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
            }
            .navigationTitle("Tanılama")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Kapat") {
                        dismiss()
                    }
                }
            }
        }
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
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter.string(from: date)
    }

    private var statusColor: Color {
        switch receiver.diagnostics.connectionStatus {
        case .connected: return .green
        case .reconnecting: return .orange
        default: return .red
        }
    }
}
