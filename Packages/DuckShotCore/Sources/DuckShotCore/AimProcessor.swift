import Foundation

/// Apple Watch bilek yönelimini silah/işaretçi gibi doğrultma hissiyle ekran nişangâhına dönüştürür (v0.4.0).
///
/// Temel tasarım:
/// - **Yerçekimi-hizalı namlu ışını (Gravity-Aligned Barrel Ray)**:
///   Kalibrasyon anında saatin önkol doğrultusundaki yerel +X ekseni dünya yatay düzlemine (`F0`)
///   hizalanır. Saat ister düz ister 90° tam tabanca tutuşu gibi dik tutulsun, sağa/sola hareket
///   ekranda tam yatay, yukarı/aşağı hareket ekranda tam dikey ilerler; bileğin kendi ekseninde
///   bükülmesi (roll) nişangâhı kaydırmaz.
/// - **Ayrı yatay ve dikey hassasiyet + ince nişan eğrisi (`precisionCurve`)**:
///   Küçük bilek hareketleriyle hassas nişan alınırken büyük hareketlerde tüm ekran zahmetsiz taranır.
/// - **Hıza duyarlı adaptif filtre**:
///   Sabit tutarken titremeyi azaltır, hızlı savurmalarda gecikme oluşturmadan anında takip eder.
public struct AimProcessor: Sendable {
    public var settings: AimSettings

    /// Kalibrasyon referans yönelimleri.
    private var referenceYaw: Double = 0
    private var referencePitch: Double = 0
    private var referenceRoll: Double = 0
    private var isCalibrated: Bool = false

    /// Yerçekimi-hizalı namlu ışını referans vektörleri (kuaterniyon mevcutken kullanılır).
    private var hasRayCalibration: Bool = false
    private var worldForwardRef: Vector3 = Vector3(x: 1, y: 0, z: 0)
    private var worldRightRef: Vector3 = Vector3(x: 0, y: -1, z: 0)
    private var localBarrelAxis: Vector3 = Vector3(x: 1, y: 0, z: 0)

    /// Titreme filtresi (yumuşak deadzone) için önceki ham yerel açı farkları.
    private var lastFilteredHorizRad: Double = 0
    private var lastFilteredVertRad: Double = 0

    /// Yumuşatılmış mevcut nişangâh konumu.
    public private(set) var currentPoint: NormalizedPoint = .center

    /// Tam ekran yatay/dikey tarama için doğal bilek açısı aralığı (radyan).
    /// Yaklaşık ±28° yatay, ±21° dikey doğal bilek hareketi tam ekranı kapsar.
    private let baseHorizontalRangeRad: Double = 0.49
    private let baseVerticalRangeRad: Double = 0.37

    public init(settings: AimSettings = .default) {
        self.settings = settings
    }

    /// Mevcut sensör örneğini merkez (0.5, 0.5) ve doğal nişan ekseni olarak kalibre eder.
    public mutating func calibrate(with sample: MotionSample) {
        referenceYaw = sample.yaw
        referencePitch = sample.pitch
        referenceRoll = sample.roll
        isCalibrated = true
        lastFilteredHorizRad = 0
        lastFilteredVertRad = 0
        currentPoint = .center

        if let qRef = sample.quaternion?.normalized() {
            // Saatin önkol/namlu hattı (+X) dünya uzayında hangi yatay yöne bakıyor?
            let xWorld = qRef.rotate(Vector3(x: 1, y: 0, z: 0))
            let horizLen = (xWorld.x * xWorld.x + xWorld.y * xWorld.y).squareRoot()
            let forward: Vector3
            if horizLen > 0.15 {
                forward = Vector3(x: xWorld.x / horizLen, y: xWorld.y / horizLen, z: 0)
            } else {
                // Kol neredeyse tam dik tutuluyorsa yerel -Z / +Y yedek yatay iz düşümü
                let yWorld = qRef.rotate(Vector3(x: 0, y: 1, z: 0))
                let yLen = (yWorld.x * yWorld.x + yWorld.y * yWorld.y).squareRoot()
                if yLen > 0.15 {
                    forward = Vector3(x: yWorld.x / yLen, y: yWorld.y / yLen, z: 0)
                } else {
                    forward = Vector3(x: 1, y: 0, z: 0)
                }
            }

            // Dünya Z ekseni yukarı (+Z) olduğundan: Right = Forward × Up = (fy, -fx, 0)
            worldForwardRef = forward
            worldRightRef = Vector3(x: forward.y, y: -forward.x, z: 0)
            // Bu yatay ileri yönü saatin kendi yerel eksenine kilitle (qRef^-1 * forward)
            localBarrelAxis = qRef.conjugated.rotate(forward)
            hasRayCalibration = true
        } else {
            hasRayCalibration = false
        }
    }

    /// Kalibrasyonu sıfırlar; bir sonraki sensör örneği otomatik merkez kabul edilir.
    public mutating func resetCalibration() {
        isCalibrated = false
        hasRayCalibration = false
        lastFilteredHorizRad = 0
        lastFilteredVertRad = 0
        currentPoint = .center
    }

    /// Yeni bir sensör örneğini işler ve güncel normalize nişangâh konumunu döndürür.
    @discardableResult
    public mutating func process(_ sample: MotionSample) -> NormalizedPoint {
        if !isCalibrated {
            calibrate(with: sample)
            return currentPoint
        }

        let horizRad: Double
        let vertRad: Double

        if hasRayCalibration, let qCur = sample.quaternion {
            // Güncel namlu yönü dünya uzayında:
            let rayWorld = qCur.normalized().rotate(localBarrelAxis)
            let forwardComp = rayWorld.x * worldForwardRef.x + rayWorld.y * worldForwardRef.y
            let rightComp = rayWorld.x * worldRightRef.x + rayWorld.y * worldRightRef.y
            let upComp = min(max(rayWorld.z, -1.0), 1.0)

            // Sağa dönüş pozitif, yukarı kaldırma pozitif.
            horizRad = atan2(rightComp, max(forwardComp, 0.05))
            vertRad = asin(upComp)
        } else {
            // Euler fallback: bileğin kalibrasyon anındaki roll açısını 2B dönüşle kompanze et.
            let rawDeltaYaw = Self.wrapAngle(sample.yaw - referenceYaw)
            let rawDeltaPitch = Self.wrapAngle(sample.pitch - referencePitch)
            let cosR = cos(referenceRoll)
            let sinR = sin(referenceRoll)
            // Euler yaw sağa dönüşte negatiftir; sağa pozitif olacak şekilde işaret çevir.
            horizRad = -(rawDeltaYaw * cosR + rawDeltaPitch * sinR)
            vertRad = -rawDeltaYaw * sinR + rawDeltaPitch * cosR
        }

        // Yumuşak titreme filtresi (soft deadzone): eşik içindeki mikro titremeleri keser,
        // eşik aşıldığında ani sıçrama yapmadan doğal takip sağlar.
        let deadzone = max(0.0, settings.jitterDeadzone)
        let dH = horizRad - lastFilteredHorizRad
        if abs(dH) > deadzone {
            lastFilteredHorizRad = horizRad - (dH > 0 ? deadzone * 0.5 : -deadzone * 0.5)
        }
        let dV = vertRad - lastFilteredVertRad
        if abs(dV) > deadzone {
            lastFilteredVertRad = vertRad - (dV > 0 ? deadzone * 0.5 : -deadzone * 0.5)
        }

        let sensH = min(max(settings.horizontalSensitivity, 0.3), 3.5)
        let sensV = min(max(settings.verticalSensitivity, 0.3), 3.5)

        let horizontalSign: Double = settings.invertHorizontal ? -1.0 : 1.0
        let verticalSign: Double = settings.invertVertical ? -1.0 : 1.0

        // Normalize [-1, 1] eksen sapmaları + ince nişan eğrisi (küçük hareketlerde hassas kontrol).
        let normH = min(max((lastFilteredHorizRad / baseHorizontalRangeRad) * sensH, -1.0), 1.0)
        let normV = min(max((lastFilteredVertRad / baseVerticalRangeRad) * sensV, -1.0), 1.0)

        let curve = min(max(settings.precisionCurve, 1.0), 2.0)
        let shapedH = Self.applyPrecisionCurve(normH, exponent: curve)
        let shapedV = Self.applyPrecisionCurve(normV, exponent: curve)

        let targetX = 0.5 + horizontalSign * shapedH * 0.5
        let targetY = 0.5 + verticalSign * shapedV * 0.5
        let clampedTarget = NormalizedPoint(x: targetX, y: targetY).clamped()

        // Hıza duyarlı adaptif yumuşatma:
        // - Küçük hareketlerde baseAlpha ile pürüzsüz ve titreşimsiz nişan.
        // - Hızlı bilek hareketlerinde (yüksek gyro veya büyük mesafe) anlık takip (geride kalmaz).
        let dx = clampedTarget.x - currentPoint.x
        let dy = clampedTarget.y - currentPoint.y
        let distance = (dx * dx + dy * dy).squareRoot()
        let gyroBoost = min(0.55, sample.rotationRate.magnitude * 0.22)
        let distBoost = min(0.65, distance * 3.0)
        let baseAlpha = min(max(settings.smoothing, 0.05), 1.0)
        let adaptiveAlpha = min(1.0, baseAlpha + max(gyroBoost, distBoost))

        let smoothed = NormalizedPoint(
            x: currentPoint.x + adaptiveAlpha * dx,
            y: currentPoint.y + adaptiveAlpha * dy
        ).clamped()

        currentPoint = smoothed
        return currentPoint
    }

    /// Küçük hareketleri inceltip büyük hareketlerde tam menzili koruyan güç eğrisi.
    public static func applyPrecisionCurve(_ value: Double, exponent: Double) -> Double {
        let clamped = min(max(value, -1.0), 1.0)
        guard exponent > 1.001 else { return clamped }
        let mag = pow(abs(clamped), exponent)
        return clamped >= 0 ? mag : -mag
    }

    /// Açı farkını [-π, π] aralığına sarar (yaw sarmalanma sıçramasını önler).
    public static func wrapAngle(_ angle: Double) -> Double {
        var wrapped = angle
        while wrapped > .pi { wrapped -= 2.0 * .pi }
        while wrapped < -.pi { wrapped += 2.0 * .pi }
        return wrapped
    }
}
