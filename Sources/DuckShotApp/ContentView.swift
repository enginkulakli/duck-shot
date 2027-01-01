import SwiftUI
import SpriteKit
import UIKit
import DuckShotCore

/// Tek sahne sahibi. HUD ve alıcı değişiklikleri kök görünümü geçersiz kılmaz.
@MainActor
final class GameSceneHolder: ObservableObject {
    let scene: GameScene
    let receiver: WatchSessionReceiver
    let hudState = GameHUDState()

    init() {
        let profiler = PerformanceProfiler.shared
        scene = profiler.measureStartup("SceneInit") {
            GameScene(size: CGSize(width: 852, height: 393))
        }
        scene.scaleMode = .resizeFill
        receiver = profiler.measureStartup("ReceiverInit") { WatchSessionReceiver() }
        wire()
        receiver.start()
    }

    private func wire() {
        scene.onHUDUpdate = { [weak hudState] newScore, newHits, newMisses in
            DispatchQueue.main.async {
                hudState?.setScore(newScore, hits: newHits, misses: newMisses)
            }
        }

        scene.onPhoneTapFire = { [weak receiver] point in
            receiver?.recordLocalPhoneFire(at: point)
        }

        scene.onFrameMetrics = { [weak receiver] frames in
            receiver?.recordFrameMetrics(frames)
        }

        scene.onStartupCompleted = { [weak receiver] startupMs, fromAtlas in
            receiver?.recordStartup(durationMs: startupMs, fromAtlas: fromAtlas)
        }

        receiver.onAimUpdated = { [weak scene] aim in
            scene?.updateAim(aim)
        }

        receiver.onFireReceived = { [weak scene] _, aim in
            scene?.handleFire(at: aim)
        }

        receiver.onCalibrateReceived = { [weak hudState] in
            hudState?.showCalibrationToast()
        }

        scene.updateAimAssist(
            enabled: receiver.aimSettings.aimAssistEnabled,
            strength: receiver.aimSettings.aimAssistStrength
        )
    }
}

/// Skor ve toast durumunu `SpriteView`'dan tamamen izole eden HUD durumu.
final class GameHUDState: ObservableObject {
    @Published private var totals = (score: 0, hits: 0, misses: 0)
    var score: Int { totals.score }
    var hits: Int { totals.hits }
    var misses: Int { totals.misses }

    func setScore(_ score: Int, hits: Int, misses: Int) {
        if totals != (score, hits, misses) { totals = (score, hits, misses) }
    }

    @Published var calibrationToast: Bool = false

    var accuracyText: String {
        let total = hits + misses
        guard total > 0 else { return "—" }
        let pct = Int((Double(hits) / Double(total)) * 100.0)
        return "%\(pct)"
    }

    func showCalibrationToast() {
        DispatchQueue.main.async { [weak self] in
            withAnimation(PerformanceOptions.current.effects ? .default : nil) {
                self?.calibrationToast = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                withAnimation(PerformanceOptions.current.effects ? .default : nil) {
                    self?.calibrationToast = false
                }
            }
        }
    }
}

/// SpriteKit tuvali yalnızca sahne kimliği değiştiğinde yenilenir.
private struct GameCanvasView: View, Equatable {
    let scene: GameScene

    static func == (lhs: GameCanvasView, rhs: GameCanvasView) -> Bool {
        lhs.scene === rhs.scene
    }

    var body: some View {
        SpriteView(scene: scene, preferredFramesPerSecond: 60)
            .ignoresSafeArea()
    }
}

@MainActor
struct ContentView: View {
    @StateObject private var sceneHolder = GameSceneHolder()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showDiagnostics = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            GameCanvasView(scene: sceneHolder.scene)
                .equatable()

            if PerformanceOptions.current.ui {
                HUDOverlayView(
                    receiver: sceneHolder.receiver,
                    hudState: sceneHolder.hudState,
                    onResetGame: { sceneHolder.scene.resetGame() },
                    onSettingsChanged: { newSettings in
                        sceneHolder.scene.updateAimAssist(
                            enabled: newSettings.aimAssistEnabled,
                            strength: newSettings.aimAssistStrength
                        )
                    }
                )
            } else {
                // Yayın dinlemeden dışa aktarma ve sonraki koşunun ayarlarına erişim.
                Button("Performans testi") { showDiagnostics = true }
                    .buttonStyle(.borderedProminent)
                    .padding()
                    .sheet(isPresented: $showDiagnostics) {
                        DiagnosticsView(receiver: sceneHolder.receiver)
                    }
            }
        }
        .statusBarHidden(true)
        .onAppear {
            PerformanceProfiler.shared.markStartup("ContentAppear")
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onChange(of: scenePhase) { _, _ in sceneHolder.scene.resetFrameClock() }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}

private struct HUDOverlayView: View {
    @ObservedObject var receiver: WatchSessionReceiver
    @ObservedObject var hudState: GameHUDState
    let onResetGame: () -> Void
    let onSettingsChanged: (AimSettings) -> Void

    @State private var showDiagnostics = false
    @State private var showSettings = false

    var body: some View {
        VStack {
            HStack(spacing: 10) {
                HStack(spacing: 14) {
                    hudBadge(title: "PUAN", value: "\(hudState.score)", accent: Color(red: 1.0, green: 0.88, blue: 0.25))
                    hudBadge(title: "İSABET", value: "\(hudState.hits)", accent: Color(red: 0.32, green: 0.94, blue: 0.48))
                    hudBadge(title: "ISKA", value: "\(hudState.misses)", accent: Color(red: 1.0, green: 0.44, blue: 0.44))
                    hudBadge(title: "ORAN", value: hudState.accuracyText, accent: Color(red: 0.56, green: 0.84, blue: 1.0))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(hudPillBackground)

                HStack(spacing: 6) {
                    Circle()
                        .fill(connectionColor)
                        .frame(width: 9, height: 9)
                    Text(PerformanceOptions.current.watch ? receiver.diagnostics.connectionStatus.displayNameTR : "Saat kapalı")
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
                        Label(PerformanceOptions.current.diagnostics ? "Tanılama" : "Test", systemImage: "waveform.path.ecg")
                            .font(.caption.weight(.bold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)

                    Button {
                        onResetGame()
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
            .lineLimit(1)
            .minimumScaleFactor(0.8)

            if hudState.calibrationToast {
                Text("Nişangâh Merkezlendi")
                    .font(.caption.weight(.heavy))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color.teal.opacity(0.92), in: Capsule())
                    .foregroundStyle(.white)
                    .transition(.opacity)
            }

            Spacer()

            if PerformanceOptions.current.diagnostics {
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
                            format: "%.1f FPS (%.1f ms) • Saat %.0f Hz • Alım %.0f Hz",
                            receiver.diagnostics.fps,
                            receiver.diagnostics.frameTimeMs,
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
        .onChange(of: receiver.aimSettings) { _, newSettings in
            onSettingsChanged(newSettings)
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
/// hafif hedef yardımı ayar ekranı.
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
