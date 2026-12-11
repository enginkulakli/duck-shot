import Foundation

/// Apple Watch Series 8 uyumlu, sistem jest API'lerine bağımlı olmayan
/// jiroskop + ivmeölçer tabanlı parmak birleştirme (pinch-tap) ateş algılayıcısı (v0.3.0).
///
/// v0.2.0 -> v0.3.0 İyileştirmeleri:
/// - 3-örnek kayan pencere yükselme (windowRise) kontrolü: 100 Hz'de 20–30 ms'ye yayılan
///   parmak birleştirme darbelerinin tek adımlık jerk yüzünden kaçırılmasını önler.
/// - Taptic Engine titreşim bastırma penceresi (`notifyHapticTriggered`):
///   Ateş titreşiminin sensöre yansıyıp tekrar ateşlemeye yol açmasını engeller.
/// - Yeniden kurulum (re-arm hysteresis) + optimize kısa cooldown (0.22 sn):
///   Çift ateşlemeyi önlerken hızlı ardışık ateşlemelere izin verir.
public struct PinchFireDetector: Sendable {
    public struct Configuration: Codable, Equatable, Sendable {
        /// High-pass ivme darbesi eşiği (G).
        public var impulseThresholdG: Double
        /// Kısa penceredeki (son 3 örnek) minimumdan tepeye çıkış eşiği (G).
        public var jerkThresholdG: Double
        /// Bu açısal hızın (rad/s) üzerindeki hızlı bilek savurmaları ateş sayılmaz.
        public var maxGyroMagnitudeRadPerSec: Double
        /// Darbe şiddetinin (G) eşzamanlı jiroskop büyüklüğüne (+0.35 taban) minimum oranı.
        public var minImpulseToGyroRatio: Double
        /// İki ateş arasında minimum bekleme süresi (saniye).
        public var cooldownSeconds: Double
        /// High-pass taban filtresi katsayısı (düşük değer darbe enerjisini korur).
        public var baselineAlpha: Double
        /// Apple Watch titreşim geri bildirimi sonrası sensör bastırma penceresi (saniye).
        public var hapticBlankingSeconds: Double

        public static let `default` = Configuration(
            impulseThresholdG: 0.058,
            jerkThresholdG: 0.036,
            maxGyroMagnitudeRadPerSec: 2.7,
            minImpulseToGyroRatio: 0.040,
            cooldownSeconds: 0.22,
            baselineAlpha: 0.08,
            hapticBlankingSeconds: 0.14
        )

        public init(
            impulseThresholdG: Double = 0.058,
            jerkThresholdG: Double = 0.036,
            maxGyroMagnitudeRadPerSec: Double = 2.7,
            minImpulseToGyroRatio: Double = 0.040,
            cooldownSeconds: Double = 0.22,
            baselineAlpha: Double = 0.08,
            hapticBlankingSeconds: Double = 0.14
        ) {
            self.impulseThresholdG = impulseThresholdG
            self.jerkThresholdG = jerkThresholdG
            self.maxGyroMagnitudeRadPerSec = maxGyroMagnitudeRadPerSec
            self.minImpulseToGyroRatio = minImpulseToGyroRatio
            self.cooldownSeconds = cooldownSeconds
            self.baselineAlpha = baselineAlpha
            self.hapticBlankingSeconds = hapticBlankingSeconds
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
    private var recentHPMagnitudes: [Double] = []
    private var hasInitialized: Bool = false
    private var lastFireTimestamp: Double = -.greatestFiniteMagnitude
    private var hapticBlankUntilTimestamp: Double = -.greatestFiniteMagnitude
    private var needsRearm: Bool = false

    public init(config: Configuration = .default, isEnabled: Bool = true) {
        self.config = config
        self.isEnabled = isEnabled
    }

    public mutating func reset() {
        baselineAccel = .zero
        recentHPMagnitudes.removeAll(keepingCapacity: true)
        hasInitialized = false
        lastFireTimestamp = -.greatestFiniteMagnitude
        hapticBlankUntilTimestamp = -.greatestFiniteMagnitude
        needsRearm = false
    }

    /// Saat üzerinde titreşim çalındığında çağrılır; Taptic Engine darbesinin
    /// sensörü tekrar tetiklemesini kısa bir bastırma penceresiyle önler.
    public mutating func notifyHapticTriggered(at timestamp: Double, duration: Double? = nil) {
        let blank = duration ?? config.hapticBlankingSeconds
        hapticBlankUntilTimestamp = max(hapticBlankUntilTimestamp, timestamp + max(0.0, blank))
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
            recentHPMagnitudes = [0]
            hasInitialized = true
            return SampleMetrics(
                highPassMagnitudeG: 0,
                jerkG: 0,
                gyroMagnitudeRadPerSec: gyroMag,
                impulseToGyroRatio: 0,
                fireEvent: nil
            )
        }

        // Titreşim bastırma penceresi içindeysek taban çizgisini bozmadan ve tetiklemeden geç.
        if sample.timestamp < hapticBlankUntilTimestamp {
            let hp = Vector3(
                x: accel.x - baselineAccel.x,
                y: accel.y - baselineAccel.y,
                z: accel.z - baselineAccel.z
            ).magnitude
            return SampleMetrics(
                highPassMagnitudeG: hp,
                jerkG: 0,
                gyroMagnitudeRadPerSec: gyroMag,
                impulseToGyroRatio: hp / (gyroMag + 0.35),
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
        let minRecent = recentHPMagnitudes.min() ?? 0
        let windowRise = hpMag - minRecent

        recentHPMagnitudes.append(hpMag)
        if recentHPMagnitudes.count > 3 {
            recentHPMagnitudes.removeFirst(recentHPMagnitudes.count - 3)
        }

        // Yeniden kurulum (hysteresis): darbe eşik değerinin %55'inin altına inince yeniden ateşlenebilir.
        if needsRearm && hpMag < (config.impulseThresholdG * 0.55) {
            needsRearm = false
        }

        let ratio = hpMag / (gyroMag + 0.35)

        guard isEnabled else {
            return SampleMetrics(
                highPassMagnitudeG: hpMag,
                jerkG: windowRise,
                gyroMagnitudeRadPerSec: gyroMag,
                impulseToGyroRatio: ratio,
                fireEvent: nil
            )
        }

        // 1) Cooldown ve re-arm kontrolü (çift ateşlemeyi önler, hızlı ardışık ateşlemeye izin verir).
        if needsRearm || (sample.timestamp - lastFireTimestamp) < config.cooldownSeconds {
            return SampleMetrics(
                highPassMagnitudeG: hpMag,
                jerkG: windowRise,
                gyroMagnitudeRadPerSec: gyroMag,
                impulseToGyroRatio: ratio,
                fireEvent: nil
            )
        }

        // 2) Büyük bilek savurmalarını reddet.
        if gyroMag > config.maxGyroMagnitudeRadPerSec {
            return SampleMetrics(
                highPassMagnitudeG: hpMag,
                jerkG: windowRise,
                gyroMagnitudeRadPerSec: gyroMag,
                impulseToGyroRatio: ratio,
                fireEvent: nil
            )
        }

        // 3) Darbe / jiroskop oranı + 3-örnek pencere yükselişi + eşik kontrolü.
        if hpMag >= config.impulseThresholdG
            && windowRise >= config.jerkThresholdG
            && ratio >= config.minImpulseToGyroRatio
        {
            lastFireTimestamp = sample.timestamp
            needsRearm = true
            let event = FireEvent(
                source: .pinchGesture,
                timestamp: sample.timestamp,
                impulseStrength: hpMag
            )
            return SampleMetrics(
                highPassMagnitudeG: hpMag,
                jerkG: windowRise,
                gyroMagnitudeRadPerSec: gyroMag,
                impulseToGyroRatio: ratio,
                fireEvent: event
            )
        }

        return SampleMetrics(
            highPassMagnitudeG: hpMag,
            jerkG: windowRise,
            gyroMagnitudeRadPerSec: gyroMag,
            impulseToGyroRatio: ratio,
            fireEvent: nil
        )
    }
}
