import Foundation
import CoreHaptics

/// Donanım sorgusu, motor ve oynatıcılar aynı seri kuyrukta hazırlanır.
final class HapticFeedbackManager {
    private let queue = DispatchQueue(label: "com.duckshot.ios.haptics", qos: .userInitiated)

    private var engine: CHHapticEngine?
    private var hitPlayer: CHHapticPatternPlayer?
    private var missPlayer: CHHapticPatternPlayer?
    private var isEngineRunning: Bool = false

    init() {
        queue.async { [weak self] in
            PerformanceProfiler.shared.measureStartup("HapticsSetup") {
                guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
                self?.prepareEngineOnQueue()
            }
        }
    }

    private func prepareEngineOnQueue() {
        do {
            let newEngine = try CHHapticEngine()
            newEngine.isAutoShutdownEnabled = false
            newEngine.stoppedHandler = { [weak self] _ in
                self?.queue.async {
                    self?.isEngineRunning = false
                }
            }
            newEngine.resetHandler = { [weak self] in
                self?.queue.async {
                    self?.isEngineRunning = false
                    self?.startEngineAndBuildPlayersOnQueue()
                }
            }
            engine = newEngine
            startEngineAndBuildPlayersOnQueue()
        } catch {
            engine = nil
            isEngineRunning = false
        }
    }

    private func startEngineAndBuildPlayersOnQueue() {
        guard let engine else { return }
        do {
            try engine.start()
            isEngineRunning = true
            hitPlayer = try makeTransientPlayer(engine: engine, intensity: 0.95, sharpness: 0.85)
            missPlayer = try makeTransientPlayer(engine: engine, intensity: 0.45, sharpness: 0.25)
        } catch {
            isEngineRunning = false
        }
    }

    private func makeTransientPlayer(
        engine: CHHapticEngine,
        intensity: Float,
        sharpness: Float
    ) throws -> CHHapticPatternPlayer {
        let event = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
            ],
            relativeTime: 0
        )
        let pattern = try CHHapticPattern(events: [event], parameters: [])
        return try engine.makePlayer(with: pattern)
    }

    /// Ördek vurulduğunda önceden hazırlanmış player ile anında darbe geri bildirimi verir.
    func playHit() {
        queue.async { [weak self] in
            guard let self else { return }
            if !self.isEngineRunning {
                self.startEngineAndBuildPlayersOnQueue()
            }
            try? self.hitPlayer?.start(atTime: CHHapticTimeImmediate)
        }
    }

    /// Iskalandığında önceden hazırlanmış player ile yumuşak geri bildirim verir.
    func playMiss() {
        queue.async { [weak self] in
            guard let self else { return }
            if !self.isEngineRunning {
                self.startEngineAndBuildPlayersOnQueue()
            }
            try? self.missPlayer?.start(atTime: CHHapticTimeImmediate)
        }
    }
}
