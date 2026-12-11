import SwiftUI
import SpriteKit
import UIKit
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

    private var accuracyText: String {
        let total = hits + misses
        guard total > 0 else { return "—" }
        let pct = Int((Double(hits) / Double(total)) * 100.0)
        return "%\(pct)"
    }

    var body: some View {
        ZStack {
            SpriteView(scene: scene, preferredFramesPerSecond: 60)
                .ignoresSafeArea()

            // Modern, düşük GPU yükü olan çizgi film HUD (ağır canlı blur kullanılmaz)
            VStack {
                HStack(spacing: 10) {
                    // Puan / İsabet / İska / Yüzde göstergesi
                    HStack(spacing: 14) {
                        hudBadge(title: "PUAN", value: "\(score)", accent: Color(red: 1.0, green: 0.88, blue: 0.25))
                        hudBadge(title: "İSABET", value: "\(hits)", accent: Color(red: 0.32, green: 0.94, blue: 0.48))
                        hudBadge(title: "ISKA", value: "\(misses)", accent: Color(red: 1.0, green: 0.44, blue: 0.44))
                        hudBadge(title: "ORAN", value: accuracyText, accent: Color(red: 0.56, green: 0.84, blue: 1.0))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(hudPillBackground)

                    // Canlı bağlantı + gecikme özeti
                    HStack(spacing: 6) {
                        Circle()
                            .fill(connectionColor)
                            .frame(width: 9, height: 9)
                        Text(receiver.diagnostics.connectionStatus.displayNameTR)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                        if receiver.diagnostics.latencyMs > 0 {
                            Text(String(format: "• %.0f ms", receiver.diagnostics.latencyMs))
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(hudPillBackground)

                    Spacer()

                    // Hızlı işlem düğmeleri
                    HStack(spacing: 8) {
                        Button {
                            receiver.requestRemoteCalibration()
                        } label: {
                            Label("Merkezle", systemImage: "dot.scope")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.teal)

                        Button {
                            showSettings = true
                        } label: {
                            Label("Ayarlar", systemImage: "slider.horizontal.3")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)

                        Button {
                            showDiagnostics = true
                        } label: {
                            Label("Tanılama", systemImage: "waveform.path.ecg")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)

                        Button {
                            scene.resetGame()
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.black.opacity(0.55))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)

                if calibrationToast {
                    Text("Nişangâh Merkezlendi")
                        .font(.caption.weight(.heavy))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Color.teal.opacity(0.92), in: Capsule())
                        .foregroundStyle(.white)
                        .transition(.opacity)
                }

                Spacer()

                // Alt çubuk: hızlı Yanlış Ateşleme işaretleme ve canlı FPS/Hz şeridi
                HStack {
                    Button {
                        receiver.markFalseFire()
                    } label: {
                        Label(
                            "Yanlış Ateşleme (\(receiver.diagnostics.falseFireCount))",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.orange.opacity(0.82), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Text(
                        String(
                            format: "%.0f FPS • Saat: %.0f Hz • Aktarım: %.0f Hz",
                            receiver.diagnostics.fps,
                            receiver.diagnostics.sensorFrequencyHz,
                            receiver.diagnostics.transmissionFrequencyHz
                        )
                    )
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(hudPillBackground)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
        }
        .statusBarHidden(true)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            wireCallbacks()
            scene.updateAimAssist(
                enabled: receiver.aimSettings.aimAssistEnabled,
                strength: receiver.aimSettings.aimAssistStrength
            )
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: receiver.aimSettings) { _, newSettings in
            scene.updateAimAssist(
                enabled: newSettings.aimAssistEnabled,
                strength: newSettings.aimAssistStrength
            )
        }
        .sheet(isPresented: $showDiagnostics) {
            DiagnosticsView(receiver: receiver)
        }
        .sheet(isPresented: $showSettings) {
            AimSettingsView(settings: $receiver.aimSettings)
        }
    }

    private var hudPillBackground: some View {
        Capsule()
            .fill(Color(red: 0.08, green: 0.12, blue: 0.18).opacity(0.76))
            .overlay(
                Capsule()
                    .stroke(Color.white.opacity(0.24), lineWidth: 1.2)
            )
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
                .foregroundStyle(.white.opacity(0.72))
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

/// Ayrı yatay/dikey hassasiyet, ince nişan eğrisi, yumuşatma, titreme filtresi ve
/// hafif hedef yardımı ayar ekranı (v0.4.0).
private struct AimSettingsView: View {
    @Binding var settings: AimSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Nişangâh Hassasiyeti (Ayrı Eksenler)") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Yatay Hassasiyet (Sağ / Sol)")
                            Spacer()
                            Text(String(format: "%.2fx", settings.horizontalSensitivity))
                                .monospacedDigit()
                        }
                        Slider(value: $settings.horizontalSensitivity, in: 0.4...3.5, step: 0.05)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("Dikey Hassasiyet (Yukarı / Aşağı)")
                            Spacer()
                            Text(String(format: "%.2fx", settings.verticalSensitivity))
                                .monospacedDigit()
                        }
                        Slider(value: $settings.verticalSensitivity, in: 0.4...3.5, step: 0.05)
                    }

                    VStack(alignment: .leading) {
                        HStack {
                            Text("İnce Nişan Eğrisi")
                            Spacer()
                            Text(String(format: "%.2f", settings.precisionCurve))
                                .monospacedDigit()
                        }
                        Slider(value: $settings.precisionCurve, in: 1.0...1.8, step: 0.05)
                        Text("1.00 = doğrusal. Yüksek değer küçük hareketlerde daha hassas nişan sağlar.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Yumuşatma ve Titreme Filtresi") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Hareket Yumuşatma (Taban Alpha)")
                            Spacer()
                            Text(String(format: "%.2f", settings.smoothing))
                                .monospacedDigit()
                        }
                        Slider(value: $settings.smoothing, in: 0.08...1.0, step: 0.02)
                        Text("Hızlı bilek hareketlerinde gecikme oluşmaması için filtre dinamik hızlanır.")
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
                        Slider(value: $settings.jitterDeadzone, in: 0.0...0.04, step: 0.002)
                    }
                }

                Section("Hafif Hedef Yardımı") {
                    Toggle("Hedef Yardımı (Aim Assist)", isOn: $settings.aimAssistEnabled)
                    if settings.aimAssistEnabled {
                        VStack(alignment: .leading) {
                            HStack {
                                Text("Yardım Şiddeti")
                                Spacer()
                                Text(String(format: "%%%d", Int(settings.aimAssistStrength * 100)))
                                    .monospacedDigit()
                            }
                            Slider(value: $settings.aimAssistStrength, in: 0.10...0.60, step: 0.05)
                        }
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
