import Foundation

/// Apple Watch bilek açılarını ve kuaterniyon yönelimini çapraz kayma olmadan,
/// hıza duyarlı adaptif yumuşatma ve titreme filtresiyle ekran nişangâh konumuna dönüştürür.
public struct AimProcessor: Sendable {
    public var settings: AimSettings

    /// Kalibrasyon referans yönelimleri.
    private var referenceYaw: Double = 0
    private var referencePitch: Double = 0
    private var referenceRoll: Double = 0
    private var referenceQuaternion: Quaternion?
    private var isCalibrated: Bool = false

    /// Titreme filtresi (deadzone) için önceki ham yerel açı farkları.
    private var lastFilteredLocalYaw: Double = 0
    private var lastFilteredLocalPitch: Double = 0

    /// Yumuşatılmış mevcut nişangâh konumu.
    public private(set) var currentPoint: NormalizedPoint = .center

    /// Tam ekran yatay/dikey tarama için referans bilek hareket aralığı (radyan).
    private let baseHorizontalRangeRad: Double = 0.56
    private let baseVerticalRangeRad: Double = 0.42

    public init(settings: AimSettings = .default) {
        self.settings = settings
    }

    /// Mevcut sensör örneğini merkez (0.5, 0.5) olarak kalibre eder.
    public mutating func calibrate(with sample: MotionSample) {
        referenceYaw = sample.yaw
        referencePitch = sample.pitch
        referenceRoll = sample.roll
        referenceQuaternion = sample.quaternion?.normalized()
        isCalibrated = true
        lastFilteredLocalYaw = 0
        lastFilteredLocalPitch = 0
        currentPoint = .center
    }

    /// Kalibrasyonu sıfırlar; bir sonraki sensör örneği otomatik merkez kabul edilir.
    public mutating func resetCalibration() {
        isCalibrated = false
        referenceQuaternion = nil
        lastFilteredLocalYaw = 0
        lastFilteredLocalPitch = 0
        currentPoint = .center
    }

    /// Yeni bir sensör örneğini işler ve güncel normalize nişangâh konumunu döndürür.
    @discardableResult
    public mutating func process(_ sample: MotionSample) -> NormalizedPoint {
        if !isCalibrated {
            calibrate(with: sample)
            return currentPoint
        }

        let localDeltaYaw: Double
        let localDeltaPitch: Double

        if let qRef = referenceQuaternion, let qCur = sample.quaternion {
            // Göreli kuaterniyon (q_ref^-1 * q_cur): bilek eğik tutulsa dahi
            // yatay ve dikey eksenler çapraz kaymadan (cross-axis coupling olmadan) ayrışır.
            let qRel = qRef.conjugated.multiplied(by: qCur.normalized()).normalized()
            let angles = qRel.toLocalYawPitch()
            localDeltaYaw = angles.yaw
            localDeltaPitch = angles.pitch
        } else {
            // Euler fallback: bileğin kalibrasyon anındaki roll açısını 2B dönüşle kompanze et.
            let rawDeltaYaw = Self.wrapAngle(sample.yaw - referenceYaw)
            let rawDeltaPitch = Self.wrapAngle(sample.pitch - referencePitch)
            let cosR = cos(referenceRoll)
            let sinR = sin(referenceRoll)
            localDeltaYaw = rawDeltaYaw * cosR + rawDeltaPitch * sinR
            localDeltaPitch = -rawDeltaYaw * sinR + rawDeltaPitch * cosR
        }

        // Titreme filtresi (deadzone): çok küçük bilek titreşimlerini yoksay.
        let deadzone = max(0.0, settings.jitterDeadzone)
        if abs(localDeltaYaw - lastFilteredLocalYaw) > deadzone {
            lastFilteredLocalYaw = localDeltaYaw
        }
        if abs(localDeltaPitch - lastFilteredLocalPitch) > deadzone {
            lastFilteredLocalPitch = localDeltaPitch
        }

        let sensitivity = min(max(settings.sensitivity, 0.3), 3.5)

        // Sağa bilek dönüşü (negatif yaw değişimi) ekranda sağa (+x) gider.
        let horizontalSign: Double = settings.invertHorizontal ? 1.0 : -1.0
        let verticalSign: Double = settings.invertVertical ? -1.0 : 1.0

        let targetX = 0.5 + horizontalSign * (lastFilteredLocalYaw / baseHorizontalRangeRad) * 0.5 * sensitivity
        let targetY = 0.5 + verticalSign * (lastFilteredLocalPitch / baseVerticalRangeRad) * 0.5 * sensitivity

        let clampedTarget = NormalizedPoint(x: targetX, y: targetY).clamped()

        // Hıza duyarlı adaptif yumuşatma:
        // - Sabit tutarken titremeyi azaltmak için baseAlpha (settings.smoothing) kullanılır.
        // - Hızlı hedef geçişlerinde kontrol gecikmesini artırmamak için alpha dinamik yükselir.
        let dx = clampedTarget.x - currentPoint.x
        let dy = clampedTarget.y - currentPoint.y
        let distance = (dx * dx + dy * dy).squareRoot()
        let baseAlpha = min(max(settings.smoothing, 0.05), 1.0)
        let adaptiveAlpha = min(1.0, baseAlpha + min(0.55, distance * 2.2))

        let smoothed = NormalizedPoint(
            x: currentPoint.x + adaptiveAlpha * dx,
            y: currentPoint.y + adaptiveAlpha * dy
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
