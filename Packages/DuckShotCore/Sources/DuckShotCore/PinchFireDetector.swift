import Foundation

/// Apple Watch Series 8 uyumlu, sistem jest API'lerine bağımlı olmayan
/// jiroskop + ivmeölçer tabanlı parmak birleştirme (pinch-tap) ateş algılayıcısı (v0.2.0).
///
/// v0.1.0 -> v0.2.0 İyileştirmeleri:
/// - v0.1.0'daki 0.34 G eşiği gerçek parmak birleştirme darbesi (~0.04–0.14 G) için çok yüksekti.
/// - Yavaş DC-engelleyici taban filtresi (baselineAlpha = 0.08) ile mikro-darbe enerjisi korunur.
/// - Yanlış ateşlemeyi önlemek için:
///   1) Maksimum bilek dönüş hızı (maxGyroMagnitudeRadPerSec) sınırı,
///   2) Darbe / jiroskop oranı (minImpulseToGyroRatio) filtresi (hızlı nişan çevirmeyi eler),
///   3) Kısa darbe süresi / art arda çift tetikleme önleyici cooldown,
///   4) 20-tekrarlı kullanıcı kalibrasyon profili desteği eklendi.
public struct PinchFireDetector: Sendable {
    public struct Configuration: Codable, Equatable, Sendable {
        /// High-pass ivme darbesi eşiği (G).
        public var impulseThresholdG: Double
        /// Ardışık örnekler arası ivme sıçraması (jerk) minimum eşiği (G/örnek).
        public var jerkThresholdG: Double
        /// Bu açısal hızın (rad/s) üzerindeki hızlı bilek savurmaları ateş sayılmaz.
        public var maxGyroMagnitudeRadPerSec: Double
        /// Darbe şiddetinin (G) eşzamanlı jiroskop büyüklüğüne (+0.35 taban) minimum oranı.
        /// Normal bilek dönüşlerinde yüksek gyro + düşük darbe olduğundan yanlış tetiklemeyi bastırır.
        public var minImpulseToGyroRatio: Double
        /// İki ateş arasında minimum bekleme süresi (saniye).
        public var cooldownSeconds: Double
        /// High-pass taban filtresi katsayısı (düşük değer darbe enerjisini daha iyi korur).
        public var baselineAlpha: Double

        public static let `default` = Configuration(
            impulseThresholdG: 0.068,
            jerkThresholdG: 0.042,
            maxGyroMagnitudeRadPerSec: 2.6,
            minImpulseToGyroRatio: 0.045,
            cooldownSeconds: 0.30,
            baselineAlpha: 0.08
        )

        public init(
            impulseThresholdG: Double = 0.068,
            jerkThresholdG: Double = 0.042,
            maxGyroMagnitudeRadPerSec: Double = 2.6,
            minImpulseToGyroRatio: Double = 0.045,
            cooldownSeconds: Double = 0.30,
            baselineAlpha: Double = 0.08
        ) {
            self.impulseThresholdG = impulseThresholdG
            self.jerkThresholdG = jerkThresholdG
            self.maxGyroMagnitudeRadPerSec = maxGyroMagnitudeRadPerSec
            self.minImpulseToGyroRatio = minImpulseToGyroRatio
            self.cooldownSeconds = cooldownSeconds
            self.baselineAlpha = baselineAlpha
        }
    }

    /// Her sensör örneği için tanılama/kayıt amaçlı hesaplanan ara değerler.
    public struct SampleMetrics: Equatable, Sendable {
        public var highPassMagnitudeG: Double
        public var jerkG: Double
        public var gyroMagnitudeRadPerSec: Double
        public var impulseToGyroRatio: Double
        public var fireEvent: FireEvent?

        public init(
            highPassMagnitudeG: Double,
            jerkG: Double,
            gyroMagnitudeRadPerSec: Double,
            impulseToGyroRatio: Double,
            fireEvent: FireEvent?
        ) {
            self.highPassMagnitudeG = highPassMagnitudeG
            self.jerkG = jerkG
            self.gyroMagnitudeRadPerSec = gyroMagnitudeRadPerSec
            self.impulseToGyroRatio = impulseToGyroRatio
            self.fireEvent = fireEvent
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

    /// Sensör örneğini işler ve yalnızca tetiklenen `FireEvent` sonucunu döndürür.
    public mutating func process(_ sample: MotionSample) -> FireEvent? {
        processWithMetrics(sample).fireEvent
    }

    /// Sensör örneğini analiz eder; ham sinyal metriklerini ve (varsa) `FireEvent` sonucunu döndürür.
    public mutating func processWithMetrics(_ sample: MotionSample) -> SampleMetrics {
        let accel = sample.userAcceleration
        let gyroMag = sample.rotationRate.magnitude

        if !hasInitialized {
            baselineAccel = accel
            previousHighPassMagnitude = 0
            hasInitialized = true
            return SampleMetrics(
                highPassMagnitudeG: 0,
                jerkG: 0,
                gyroMagnitudeRadPerSec: gyroMag,
                impulseToGyroRatio: 0,
                fireEvent: nil
            )
        }

        // Yavaş taban filtresi + yüksek geçiren (high-pass) darbe bileşeni.
        let a = min(max(config.baselineAlpha, 0.01), 0.5)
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

        let ratio = hpMag / (gyroMag + 0.35)

        guard isEnabled else {
            return SampleMetrics(
                highPassMagnitudeG: hpMag,
                jerkG: jerk,
                gyroMagnitudeRadPerSec: gyroMag,
                impulseToGyroRatio: ratio,
                fireEvent: nil
            )
        }

        // 1) Cooldown kontrolü (çift tetiklemeyi önler).
        if (sample.timestamp - lastFireTimestamp) < config.cooldownSeconds {
            return SampleMetrics(
                highPassMagnitudeG: hpMag,
                jerkG: jerk,
                gyroMagnitudeRadPerSec: gyroMag,
                impulseToGyroRatio: ratio,
                fireEvent: nil
            )
        }

        // 2) Büyük bilek savurmalarını reddet.
        if gyroMag > config.maxGyroMagnitudeRadPerSec {
            return SampleMetrics(
                highPassMagnitudeG: hpMag,
                jerkG: jerk,
                gyroMagnitudeRadPerSec: gyroMag,
                impulseToGyroRatio: ratio,
                fireEvent: nil
            )
        }

        // 3) Darbe / jiroskop oranı + keskin parmak darbesi kontrolü.
        if hpMag >= config.impulseThresholdG
            && jerk >= config.jerkThresholdG
            && ratio >= config.minImpulseToGyroRatio
        {
            lastFireTimestamp = sample.timestamp
            let event = FireEvent(
                source: .pinchGesture,
                timestamp: sample.timestamp,
                impulseStrength: hpMag
            )
            return SampleMetrics(
                highPassMagnitudeG: hpMag,
                jerkG: jerk,
                gyroMagnitudeRadPerSec: gyroMag,
                impulseToGyroRatio: ratio,
                fireEvent: event
            )
        }

        return SampleMetrics(
            highPassMagnitudeG: hpMag,
            jerkG: jerk,
            gyroMagnitudeRadPerSec: gyroMag,
            impulseToGyroRatio: ratio,
            fireEvent: nil
        )
    }
}
