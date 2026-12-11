import Foundation

/// Apple Watch Series 8 uyumlu, sistem jest API'lerine bağımlı olmayan
/// jiroskop + ivmeölçer tabanlı parmak birleştirme (pinch-tap) ateş algılayıcısı.
///
/// Çalışma prensibi:
/// - Başparmak ve işaret parmağı birbirine dokundurulduğunda bilekte kısa süreli,
///   keskin bir yüksek frekanslı ivme darbesi (jerk / high-pass spike) oluşur.
/// - Aynı anda bilek büyük bir açısal hızla savrulmuyorsa (rotationRate sınırlıysa)
///   bu darbe ateş hareketi olarak kabul edilir.
/// - Cooldown süresi art arda çift tetiklemeyi engeller.
public struct PinchFireDetector: Sendable {
    public struct Configuration: Codable, Equatable, Sendable {
        /// High-pass ivme darbesi eşiği (G). Düşük değer daha hassas, yüksek değer daha seçicidir.
        public var impulseThresholdG: Double
        /// İvme değişim hızı (jerk) minimum eşiği (G/örnek).
        public var jerkThresholdG: Double
        /// Bu açısal hızın (rad/s) üzerindeki büyük bilek savurmaları ateş sayılmaz.
        public var maxGyroMagnitudeRadPerSec: Double
        /// İki ateş arasında minimum bekleme süresi (saniye).
        public var cooldownSeconds: Double
        /// High-pass temel taban filtresi katsayısı.
        public var baselineAlpha: Double

        public static let `default` = Configuration(
            impulseThresholdG: 0.34,
            jerkThresholdG: 0.24,
            maxGyroMagnitudeRadPerSec: 3.4,
            cooldownSeconds: 0.32,
            baselineAlpha: 0.22
        )

        public init(
            impulseThresholdG: Double = 0.34,
            jerkThresholdG: Double = 0.24,
            maxGyroMagnitudeRadPerSec: Double = 3.4,
            cooldownSeconds: Double = 0.32,
            baselineAlpha: Double = 0.22
        ) {
            self.impulseThresholdG = impulseThresholdG
            self.jerkThresholdG = jerkThresholdG
            self.maxGyroMagnitudeRadPerSec = maxGyroMagnitudeRadPerSec
            self.cooldownSeconds = cooldownSeconds
            self.baselineAlpha = baselineAlpha
        }
    }

    public var config: Configuration
    public var isEnabled: Bool = true

    private var baselineAccel: Vector3 = .zero
    private var previousHighPassMagnitude: Double = 0
    private var hasInitialized: Bool = false
    private var lastFireTimestamp: Double = -.greatestFiniteMagnitude

    public init(config: Configuration = .default, isEnabled: Bool = true) {
        self.config = config
        self.isEnabled = isEnabled
    }

    public mutating func reset() {
        baselineAccel = .zero
        previousHighPassMagnitude = 0
        hasInitialized = false
        lastFireTimestamp = -.greatestFiniteMagnitude
    }

    /// Sensör örneğini analiz eder; parmak birleştirme darbesi algılanırsa `FireEvent` döndürür.
    public mutating func process(_ sample: MotionSample) -> FireEvent? {
        let accel = sample.userAcceleration

        if !hasInitialized {
            baselineAccel = accel
            previousHighPassMagnitude = 0
            hasInitialized = true
            return nil
        }

        // Düşük geçiren taban çizgisi + yüksek geçiren (high-pass) darbe bileşeni.
        let a = config.baselineAlpha
        baselineAccel = Vector3(
            x: baselineAccel.x + a * (accel.x - baselineAccel.x),
            y: baselineAccel.y + a * (accel.y - baselineAccel.y),
            z: baselineAccel.z + a * (accel.z - baselineAccel.z)
        )

        let highPass = Vector3(
            x: accel.x - baselineAccel.x,
            y: accel.y - baselineAccel.y,
            z: accel.z - baselineAccel.z
        )

        let hpMag = highPass.magnitude
        let jerk = hpMag - previousHighPassMagnitude
        previousHighPassMagnitude = hpMag

        guard isEnabled else { return nil }

        // Cooldown kontrolü.
        if (sample.timestamp - lastFireTimestamp) < config.cooldownSeconds {
            return nil
        }

        // Büyük bilek savurmalarını (nişan alırken hızlı dönüş) reddet.
        let gyroMag = sample.rotationRate.magnitude
        if gyroMag > config.maxGyroMagnitudeRadPerSec {
            return nil
        }

        // Keskin parmak darbesi kontrolü.
        if hpMag >= config.impulseThresholdG && jerk >= config.jerkThresholdG {
            lastFireTimestamp = sample.timestamp
            return FireEvent(
                source: .pinchGesture,
                timestamp: sample.timestamp,
                impulseStrength: hpMag
            )
        }

        return nil
    }
}
