import Foundation
import CoreHaptics

/// iPhone 15 Pro üzerinde Core Haptics ile düşük gecikmeli ve ana iş parçacığını
/// bloke etmeyen isabet / ıskalama titreşim geri bildirimi yöneticisi (v0.4.1).
///
/// v0.4.0 -> v0.4.1 Performans Düzeltmesi:
/// - `CHHapticEngine()` ve `engine.start()` açılışta arka plan kuyruğunda başlatılır (ana thread 0 ms).
/// - `hitPlayer` ve `missPlayer` 1 kez ön-oluşturulur; her atışta `CHHapticPattern` / `makePlayer` /
///   `engine.start()` tekrar çağrılmaz -> ateşleme anındaki mikro-takılmalar ortadan kalkar.
final class HapticFeedbackManager {
    private let queue = DispatchQueue(label: "com.duckshot.ios.haptics", qos: .userInitiated)
    private let supportsHaptics: Bool

    private var engine: CHHapticEngine?
    private var hitPlayer: CHHapticPatternPlayer?
    private var missPlayer: CHHapticPatternPlayer?
    private var isEngineRunning: Bool = false

    init() {
        supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
        if supportsHaptics {
            queue.async { [weak self] in
                self?.prepareEngineOnQueue()
            }
        }
    }

    private func prepareEngineOnQueue() {
        guard supportsHaptics else { return }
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
        guard supportsHaptics else { return }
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
        guard supportsHaptics else { return }
        queue.async { [weak self] in
            guard let self else { return }
            if !self.isEngineRunning {
                self.startEngineAndBuildPlayersOnQueue()
            }
            try? self.missPlayer?.start(atTime: CHHapticTimeImmediate)
        }
    }
}
