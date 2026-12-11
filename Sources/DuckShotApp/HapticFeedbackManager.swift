import Foundation
import CoreHaptics

/// iPhone 15 Pro üzerinde Core Haptics ile isabet ve ıskalama titreşim geri bildirimi üretir.
final class HapticFeedbackManager {
    private var engine: CHHapticEngine?
    private let supportsHaptics: Bool

    init() {
        supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
        prepareEngine()
    }

    private func prepareEngine() {
        guard supportsHaptics else { return }
        do {
            let newEngine = try CHHapticEngine()
            newEngine.resetHandler = { [weak self] in
                try? self?.engine?.start()
            }
            try newEngine.start()
            engine = newEngine
        } catch {
            engine = nil
        }
    }

    /// Ördek vurulduğunda keskin, tatmin edici bir darbe geri bildirimi verir.
    func playHit() {
        playTransient(intensity: 0.95, sharpness: 0.85)
    }

    /// Iskalandığında daha yumuşak ve düşük keskinlikte geri bildirim verir.
    func playMiss() {
        playTransient(intensity: 0.45, sharpness: 0.25)
    }

    private func playTransient(intensity: Float, sharpness: Float) {
        guard supportsHaptics else { return }
        if engine == nil {
            prepareEngine()
        }
        guard let engine else { return }

        let event = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
            ],
            relativeTime: 0
        )

        do {
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            let player = try engine.makePlayer(withPattern: pattern)
            try engine.start()
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            // Haptik hatası oyun akışını kesmemeli.
        }
    }
}
