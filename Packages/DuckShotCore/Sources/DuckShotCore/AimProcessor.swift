import Foundation

/// Apple Watch bilek açılarını ve açısal hızlarını yumuşatılmış,
/// titreme filtreli ve kalibre edilebilir ekran nişangâh konumuna dönüştürür.
public struct AimProcessor: Sendable {
    public var settings: AimSettings

    /// Kalibrasyon referans açıları (radyan).
    private var referenceYaw: Double = 0
    private var referencePitch: Double = 0
    private var isCalibrated: Bool = false

    /// Titreme filtresi (deadzone) için önceki ham açı farkları.
    private var lastFilteredDeltaYaw: Double = 0
    private var lastFilteredDeltaPitch: Double = 0

    /// Yumuşatılmış mevcut nişangâh konumu.
    public private(set) var currentPoint: NormalizedPoint = .center

    /// Tam ekran yatay/dikey tarama için referans bilek hareket aralığı (radyan).
    /// Yaklaşık ±32° yatay, ±24° dikey doğal bilek hareketi tam ekranı kapsar.
    private let baseHorizontalRangeRad: Double = 0.56
    private let baseVerticalRangeRad: Double = 0.42

    public init(settings: AimSettings = .default) {
        self.settings = settings
    }

    /// Mevcut sensör örneğini merkez (0.5, 0.5) olarak kalibre eder.
    public mutating func calibrate(with sample: MotionSample) {
        referenceYaw = sample.yaw
        referencePitch = sample.pitch
        isCalibrated = true
        lastFilteredDeltaYaw = 0
        lastFilteredDeltaPitch = 0
        currentPoint = .center
    }

    /// Kalibrasyonu sıfırlar; bir sonraki sensör örneği otomatik merkez kabul edilir.
    public mutating func resetCalibration() {
        isCalibrated = false
        lastFilteredDeltaYaw = 0
        lastFilteredDeltaPitch = 0
        currentPoint = .center
    }

    /// Yeni bir sensör örneğini işler ve güncel normalize nişangâh konumunu döndürür.
    @discardableResult
    public mutating func process(_ sample: MotionSample) -> NormalizedPoint {
        if !isCalibrated {
            calibrate(with: sample)
            return currentPoint
        }

        let rawDeltaYaw = Self.wrapAngle(sample.yaw - referenceYaw)
        let rawDeltaPitch = Self.wrapAngle(sample.pitch - referencePitch)

        // Titreme filtresi (deadzone): çok küçük bilek titreşimlerini yoksay.
        let deadzone = max(0.0, settings.jitterDeadzone)
        if abs(rawDeltaYaw - lastFilteredDeltaYaw) > deadzone {
            lastFilteredDeltaYaw = rawDeltaYaw
        }
        if abs(rawDeltaPitch - lastFilteredDeltaPitch) > deadzone {
            lastFilteredDeltaPitch = rawDeltaPitch
        }

        let sensitivity = min(max(settings.sensitivity, 0.3), 3.5)

        // Sağa bilek dönüşü (negatif yaw değişimi) ekranda sağa (+x) gider.
        let horizontalSign: Double = settings.invertHorizontal ? 1.0 : -1.0
        let verticalSign: Double = settings.invertVertical ? -1.0 : 1.0

        let targetX = 0.5 + horizontalSign * (lastFilteredDeltaYaw / baseHorizontalRangeRad) * 0.5 * sensitivity
        let targetY = 0.5 + verticalSign * (lastFilteredDeltaPitch / baseVerticalRangeRad) * 0.5 * sensitivity

        let clampedTarget = NormalizedPoint(x: targetX, y: targetY).clamped()

        // Üstel hareketli ortalama (EMA) yumuşatma.
        let alpha = min(max(settings.smoothing, 0.05), 1.0)
        let smoothed = NormalizedPoint(
            x: currentPoint.x + alpha * (clampedTarget.x - currentPoint.x),
            y: currentPoint.y + alpha * (clampedTarget.y - currentPoint.y)
        ).clamped()

        currentPoint = smoothed
        return currentPoint
    }

    /// Açı farkını [-π, π] aralığına sarar (yaw sarmalanma sıçramasını önler).
    public static func wrapAngle(_ angle: Double) -> Double {
        var wrapped = angle
        while wrapped > .pi { wrapped -= 2.0 * .pi }
        while wrapped < -.pi { wrapped += 2.0 * .pi }
        return wrapped
    }
}
