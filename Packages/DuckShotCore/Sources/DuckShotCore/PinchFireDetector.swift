import Foundation

/// Apple Watch Series 8 uyumlu, sistem jest API'lerine bağımlı olmayan
/// jiroskop + ivmeölçer tabanlı hızlı parmak birleştirme (pinch-tap) ateş algılayıcısı (v0.4.0).
///
/// v0.3.0 -> v0.4.0 Hızlı Ateşleme İyileştirmeleri (4–5 atış/sn hedefi):
/// - v0.3.0'da 220 ms cooldown + 140 ms titreşim bastırma + katı %55 re-arm kombinasyonu,
///   saniyede 4–5 kez yapılan hızlı parmak hareketlerinin bir kısmını kaçırıyordu.
/// - v0.4.0'da:
///   1) `cooldownSeconds` 220 ms -> **150 ms** (teorik 6.6 atış/sn, gerçekte rahat 4–5 atış/sn),
///   2) `hapticBlankingSeconds` 140 ms -> **75 ms** (`WKHapticType.click` kısa mekanik tık süresi),
///   3) Bastırma sonrası ilk 45 ms'lik **adaptif sönümleme penceresi** (yankı bastırma: eşik x1.45)
///      ile titreşim yankısı engellenirken güçlü ikinci parmak darbesi engellenmez,
///   4) Bastırma penceresi sırasında taban çizgisi hafifçe takip edilir ve `recentHPMagnitudes`
///      temizlenir; re-arm eşiği `%72` olarak gevşetilip hızlı darbe düşüşünde anında yeniden kurulur.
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
        /// İki ateş arasında minimum bekleme süresi (saniye). 0.15 sn = saniyede 4–5 seri atışa uygun.
        public var cooldownSeconds: Double
        /// High-pass taban filtresi katsayısı.
        public var baselineAlpha: Double
        /// Apple Watch titreşim geri bildirimi sonrası mutlak sensör bastırma penceresi (saniye).
        public var hapticBlankingSeconds: Double

        public static let `default` = Configuration(
            impulseThresholdG: 0.056,
            jerkThresholdG: 0.034,
            maxGyroMagnitudeRadPerSec: 2.8,
            minImpulseToGyroRatio: 0.038,
            cooldownSeconds: 0.15,
            baselineAlpha: 0.09,
            hapticBlankingSeconds: 0.075
        )

        public init(
            impulseThresholdG: Double = 0.056,
            jerkThresholdG: Double = 0.034,
            maxGyroMagnitudeRadPerSec: Double = 2.8,
            minImpulseToGyroRatio: Double = 0.038,
            cooldownSeconds: Double = 0.15,
            baselineAlpha: Double = 0.09,
            hapticBlankingSeconds: Double = 0.075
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
    private var hapticTailGuardUntilTimestamp: Double = -.greatestFiniteMagnitude
    private var needsRearm: Bool = false
    private var lastPeakImpulseG: Double = 0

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
        hapticTailGuardUntilTimestamp = -.greatestFiniteMagnitude
        needsRearm = false
        lastPeakImpulseG = 0
    }

    /// Saat üzerinde titreşim çalındığında çağrılır; Taptic Engine ana darbesini (75 ms)
    /// bastırır ve ardından 45 ms boyunca yükseltilmiş yankı koruması uygular.
    public mutating func notifyHapticTriggered(at timestamp: Double, duration: Double? = nil) {
        let blank = duration ?? config.hapticBlankingSeconds
        hapticBlankUntilTimestamp = max(hapticBlankUntilTimestamp, timestamp + max(0.0, blank))
        hapticTailGuardUntilTimestamp = max(hapticTailGuardUntilTimestamp, hapticBlankUntilTimestamp + 0.045)
        recentHPMagnitudes.removeAll(keepingCapacity: true)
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

        // Mutlak titreşim bastırma penceresi (varsayılan 75 ms):
        // Taptic Engine darbesi taban çizgisini bozmamalı ve pencere bitiminde yapay yükseliş üretmemeli.
        if sample.timestamp < hapticBlankUntilTimestamp {
            let hp = Vector3(
                x: accel.x - baselineAccel.x,
                y: accel.y - baselineAccel.y,
                z: accel.z - baselineAccel.z
            ).magnitude
            recentHPMagnitudes = [0]
            return SampleMetrics(
                highPassMagnitudeG: hp,
                jerkG: 0,
                gyroMagnitudeRadPerSec: gyroMag,
                impulseToGyroRatio: hp / (gyroMag + 0.35),
                fireEvent: nil
            )
        }

        // Yüksek geçiren (high-pass) darbe bileşenini mevcut kararlı taban çizgisinden hesapla.
        let highPass = Vector3(
            x: accel.x - baselineAccel.x,
            y: accel.y - baselineAccel.y,
            z: accel.z - baselineAccel.z
        )
        let hpMag = highPass.magnitude

        // Taban çizgisini yalnızca darbe-dışı örneklerde (veya çok küçük ağırlıkla) güncelle ki
        // saniyede 4–5 seri parmak vuruşunda baseline yukarı sürüklenip sonraki vuruşları yutmasın.
        let baseAlpha = min(max(config.baselineAlpha, 0.01), 0.5)
        let effectiveBaselineAlpha = (hpMag < config.impulseThresholdG) ? baseAlpha : (baseAlpha * 0.08)
        baselineAccel = Vector3(
            x: baselineAccel.x + effectiveBaselineAlpha * (accel.x - baselineAccel.x),
            y: baselineAccel.y + effectiveBaselineAlpha * (accel.y - baselineAccel.y),
            z: baselineAccel.z + effectiveBaselineAlpha * (accel.z - baselineAccel.z)
        )

        let minRecent = recentHPMagnitudes.min() ?? 0
        let windowRise = hpMag - minRecent

        recentHPMagnitudes.append(hpMag)
        if recentHPMagnitudes.count > 3 {
            recentHPMagnitudes.removeFirst(recentHPMagnitudes.count - 3)
        }

        // Hızlı yeniden kurulum (re-arm):
        // Sinyal eşik değerinin %72'sinin altına veya önceki tepenin %62'sinin altına düştüğünde
        // (ya da cooldown süresi dolduğunda) hemen sonraki hızlı vuruşa hazır olur.
        let elapsedSinceFire = sample.timestamp - lastFireTimestamp
        if needsRearm {
            if hpMag < (config.impulseThresholdG * 0.72)
                || hpMag < (lastPeakImpulseG * 0.62)
                || elapsedSinceFire >= config.cooldownSeconds
            {
                needsRearm = false
            }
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

        // 1) Cooldown ve re-arm kontrolü (çift ateşlemeyi önler, saniyede 4–5 seri atışa izin verir).
        if needsRearm || elapsedSinceFire < config.cooldownSeconds {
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

        // 3) Titreşim yankı kuyruğunda (75–120 ms arası) eşik %35 yükseltilir.
        let tailMultiplier = (sample.timestamp < hapticTailGuardUntilTimestamp) ? 1.35 : 1.0
        let effectiveImpulseThreshold = config.impulseThresholdG * tailMultiplier
        let effectiveJerkThreshold = config.jerkThresholdG * tailMultiplier

        if hpMag >= effectiveImpulseThreshold
            && windowRise >= effectiveJerkThreshold
            && ratio >= config.minImpulseToGyroRatio
        {
            lastFireTimestamp = sample.timestamp
            lastPeakImpulseG = hpMag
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
