import SwiftUI
import SpriteKit
import DuckShotCore

struct ContentView: View {
    @StateObject private var receiver = WatchSessionReceiver()
    @State private var scene: GameScene = {
        let s = GameScene(size: CGSize(width: 844, height: 390))
        s.scaleMode = .resizeFill
        return s
    }()

    @State private var score: Int = 0
    @State private var hits: Int = 0
    @State private var misses: Int = 0
    @State private var showDiagnostics = false
    @State private var showSettings = false
    @State private var calibrationToast = false

    var body: some View {
        ZStack {
            SpriteView(scene: scene)
                .ignoresSafeArea()

            // Üst HUD ve kontrol düğmeleri
            VStack {
                HStack(spacing: 12) {
                    // Puan / İsabet / Iskalama göstergesi
                    HStack(spacing: 14) {
                        hudBadge(title: "PUAN", value: "\(score)", accent: .yellow)
                        hudBadge(title: "İSABET", value: "\(hits)", accent: .green)
                        hudBadge(title: "ISKA", value: "\(misses)", accent: .red)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())

                    // Canlı bağlantı + gecikme özeti
                    HStack(spacing: 6) {
                        Circle()
                            .fill(connectionColor)
                            .frame(width: 9, height: 9)
                        Text(receiver.diagnostics.connectionStatus.displayNameTR)
                            .font(.caption.weight(.semibold))
                        if receiver.diagnostics.latencyMs > 0 {
                            Text(String(format: "• %.0f ms", receiver.diagnostics.latencyMs))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())

                    Spacer()

                    // Hızlı işlem düğmeleri
                    HStack(spacing: 8) {
                        Button {
                            showSettings = true
                        } label: {
                            Label("Ayarlar", systemImage: "slider.horizontal.3")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue.opacity(0.85))

                        Button {
                            showDiagnostics = true
                        } label: {
                            Label("Tanılama", systemImage: "waveform.path.ecg")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo.opacity(0.85))

                        Button {
                            scene.resetGame()
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.bordered)
                        .tint(.white)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)

                if calibrationToast {
                    Text("Nişangâh Merkezlendi")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.7), in: Capsule())
                        .foregroundStyle(.white)
                        .transition(.opacity)
                }

                Spacer()

                // Alt köşe: Oynarken hızlı Yanlış Ateşleme işaretleme düğmesi
                HStack {
                    Button {
                        receiver.markFalseFire()
                    } label: {
                        Label(
                            "Yanlış Ateşleme (\(receiver.diagnostics.falseFireCount))",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                    .background(.ultraThinMaterial, in: Capsule())

                    Spacer()

                    Text("Saat: \(String(format: "%.0f Hz", receiver.diagnostics.sensorFrequencyHz)) • Aktarım: \(String(format: "%.0f Hz", receiver.diagnostics.transmissionFrequencyHz))")
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
        }
        .statusBarHidden(true)
        .onAppear {
            wireCallbacks()
        }
        .sheet(isPresented: $showDiagnostics) {
            DiagnosticsView(receiver: receiver)
        }
        .sheet(isPresented: $showSettings) {
            AimSettingsView(settings: $receiver.aimSettings)
        }
    }

    private func wireCallbacks() {
        scene.onHUDUpdate = { newScore, newHits, newMisses in
            DispatchQueue.main.async {
                score = newScore
                hits = newHits
                misses = newMisses
            }
        }

        scene.onPhoneTapFire = { point in
            receiver.recordLocalPhoneFire(at: point)
        }

        scene.onFPSUpdate = { fps in
            receiver.recordFPS(fps)
        }

        receiver.onAimUpdated = { aim in
            scene.updateAim(aim)
        }

        receiver.onFireReceived = { _, aim in
            scene.handleFire(at: aim)
        }

        receiver.onCalibrateReceived = {
            withAnimation {
                calibrationToast = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                withAnimation {
                    calibrationToast = false
                }
            }
        }
    }

    private func hudBadge(title: String, value: String, accent: Color) -> some View {
        VStack(spacing: 1) {
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.monospacedDigit().weight(.heavy))
                .foregroundStyle(accent)
        }
    }

    private var connectionColor: Color {
        switch receiver.diagnostics.connectionStatus {
        case .connected: return .green
        case .reconnecting: return .orange
        default: return .red
        }
    }
}

/// Hassasiyet, hareket yumuşatma ve titreme filtresi ayar ekranı.
private struct AimSettingsView: View {
    @Binding var settings: AimSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Nişangâh Kontrolü") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Hassasiyet")
                            Spacer()
                            Text(String(format: "%.2fx", settings.sensitivity))
                                .monospacedDigit()
                        }
                        Slider(value: $settings.sensitivity, in: 0.4...3.0, step: 0.05)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Hareket Yumuşatma (EMA)")
                            Spacer()
                            Text(String(format: "%.2f", settings.smoothing))
                                .monospacedDigit()
                        }
                        Slider(value: $settings.smoothing, in: 0.08...1.0, step: 0.02)
                        Text("Düşük değer daha yumuşak, yüksek değer daha anlık tepki verir.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Titreme Filtresi (Deadzone)")
                            Spacer()
                            Text(String(format: "%.3f rad", settings.jitterDeadzone))
                                .monospacedDigit()
                        }
                        Slider(value: $settings.jitterDeadzone, in: 0.0...0.05, step: 0.002)
                    }
                }

                Section("Eksen Yönü") {
                    Toggle("Yatay Ekseni Ters Çevir", isOn: $settings.invertHorizontal)
                    Toggle("Dikey Ekseni Ters Çevir", isOn: $settings.invertVertical)
                }

                Section {
                    Button("Varsayılan Ayarlara Dön") {
                        settings = .default
                    }
                }
            }
            .navigationTitle("Kontrol Ayarları")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Tamam") {
                        dismiss()
                    }
                }
            }
        }
    }
}
