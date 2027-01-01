import Foundation

/// 3 eksenli sensör vektörü (jiroskop rad/s veya ivmeölçer G).
public struct Vector3: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public static let zero = Vector3(x: 0, y: 0, z: 0)

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public var magnitude: Double {
        (x * x + y * y + z * z).squareRoot()
    }
}

/// 3B yönelim kuaterniyonu (CMQuaternion karşılığı; eksen karışması olmadan göreli dönüş hesaplar).
public struct Quaternion: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
    public var w: Double

    public static let identity = Quaternion(x: 0, y: 0, z: 0, w: 1)

    public init(x: Double, y: Double, z: Double, w: Double) {
        self.x = x
        self.y = y
        self.z = z
        self.w = w
    }

    /// Birim kuaterniyon eşleniği (tersi).
    public var conjugated: Quaternion {
        Quaternion(x: -x, y: -y, z: -z, w: w)
    }

    public func normalized() -> Quaternion {
        let len = (x * x + y * y + z * z + w * w).squareRoot()
        guard len > 1e-9 else { return .identity }
        return Quaternion(x: x / len, y: y / len, z: z / len, w: w / len)
    }

    /// Hamilton kuaterniyon çarpımı (`self * other`).
    public func multiplied(by other: Quaternion) -> Quaternion {
        Quaternion(
            x: w * other.x + x * other.w + y * other.z - z * other.y,
            y: w * other.y - x * other.z + y * other.w + z * other.x,
            z: w * other.z + x * other.y - y * other.x + z * other.w,
            w: w * other.w - x * other.x - y * other.y - z * other.z
        )
    }

    /// Göreli kuaterniyondan yerel (bilek düzleminde) yaw ve pitch açılarını (radyan) çıkarır.
    public func toLocalYawPitch() -> (yaw: Double, pitch: Double) {
        let q = normalized()
        // ZYX (yaw-pitch-roll) yerel eksen ayrıştırması
        let sinP = 2.0 * (q.w * q.x + q.y * q.z)
        let cosP = 1.0 - 2.0 * (q.x * q.x + q.y * q.y)
        let pitch = atan2(sinP, cosP)

        let sinY = 2.0 * (q.w * q.z + q.x * q.y)
        let cosY = 1.0 - 2.0 * (q.y * q.y + q.z * q.z)
        let yaw = atan2(sinY, cosY)
        return (yaw: yaw, pitch: pitch)
    }

    /// 3B vektörü bu birim kuaterniyon ile döndürür (`q * v * q^-1`).
    public func rotate(_ v: Vector3) -> Vector3 {
        let q = normalized()
        let tx = 2.0 * (q.y * v.z - q.z * v.y)
        let ty = 2.0 * (q.z * v.x - q.x * v.z)
        let tz = 2.0 * (q.x * v.y - q.y * v.x)
        return Vector3(
            x: v.x + q.w * tx + (q.y * tz - q.z * ty),
            y: v.y + q.w * ty + (q.z * tx - q.x * tz),
            z: v.z + q.w * tz + (q.x * ty - q.y * tx)
        )
    }
}

/// Normalize edilmiş ekran koordinatı: x ve y [0.0, 1.0] aralığındadır.
/// (0.5, 0.5) ekranın tam merkezidir.
public struct NormalizedPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public static let center = NormalizedPoint(x: 0.5, y: 0.5)

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public func clamped() -> NormalizedPoint {
        NormalizedPoint(
            x: min(max(x, 0.0), 1.0),
            y: min(max(y, 0.0), 1.0)
        )
    }
}

/// Nişangâh hassasiyet, yumuşatma, titreme filtresi ve hafif hedef yardımı ayarları (v0.4.0).
public struct AimSettings: Codable, Equatable, Sendable {
    /// Yatay (sağ-sol) hareket hassasiyeti çarpanı (0.4 – 3.5).
    public var horizontalSensitivity: Double
    /// Dikey (yukarı-aşağı) hareket hassasiyeti çarpanı (0.4 – 3.5).
    public var verticalSensitivity: Double
    /// Üstel yumuşatma temel katsayısı (0.05 = çok yumuşak, 1.0 = ham/anlık).
    public var smoothing: Double
    /// Titreme filtresi eşiği (radyan cinsinden küçük hareketleri bastırır).
    public var jitterDeadzone: Double
    /// Küçük hareketlerde ince nişan alma eğrisi (1.0 = doğrusal, >1.0 = merkezde daha hassas).
    public var precisionCurve: Double
    /// Yatay ekseni ters çevir (sol/sağ bilek tercihi için).
    public var invertHorizontal: Bool
    /// Dikey ekseni ters çevir.
    public var invertVertical: Bool
    /// Hafif hedef yardımı (nişangâh uçan ördeğe çok yaklaştığında nazikçe hedefe yardımcı olur).
    public var aimAssistEnabled: Bool
    /// Hedef yardımı çekim şiddeti (0.0 – 0.65).
    public var aimAssistStrength: Double

    /// Geriye dönük uyumluluk için bileşik hassasiyet özelliği.
    public var sensitivity: Double {
        get { (horizontalSensitivity + verticalSensitivity) * 0.5 }
        set {
            horizontalSensitivity = newValue
            verticalSensitivity = newValue
        }
    }

    public static let `default` = AimSettings(
        horizontalSensitivity: 1.40,
        verticalSensitivity: 1.45,
        smoothing: 0.30,
        jitterDeadzone: 0.008,
        precisionCurve: 1.25,
        invertHorizontal: false,
        invertVertical: false,
        aimAssistEnabled: true,
        aimAssistStrength: 0.35
    )

    public init(
        sensitivity: Double,
        smoothing: Double = 0.30,
        jitterDeadzone: Double = 0.008,
        precisionCurve: Double = 1.0,
        invertHorizontal: Bool = false,
        invertVertical: Bool = false,
        aimAssistEnabled: Bool = true,
        aimAssistStrength: Double = 0.35
    ) {
        self.horizontalSensitivity = sensitivity
        self.verticalSensitivity = sensitivity
        self.smoothing = smoothing
        self.jitterDeadzone = jitterDeadzone
        self.precisionCurve = precisionCurve
        self.invertHorizontal = invertHorizontal
        self.invertVertical = invertVertical
        self.aimAssistEnabled = aimAssistEnabled
        self.aimAssistStrength = aimAssistStrength
    }

    public init(
        horizontalSensitivity: Double = 1.40,
        verticalSensitivity: Double = 1.45,
        smoothing: Double = 0.30,
        jitterDeadzone: Double = 0.008,
        precisionCurve: Double = 1.25,
        invertHorizontal: Bool = false,
        invertVertical: Bool = false,
        aimAssistEnabled: Bool = true,
        aimAssistStrength: Double = 0.35
    ) {
        self.horizontalSensitivity = horizontalSensitivity
        self.verticalSensitivity = verticalSensitivity
        self.smoothing = smoothing
        self.jitterDeadzone = jitterDeadzone
        self.precisionCurve = precisionCurve
        self.invertHorizontal = invertHorizontal
        self.invertVertical = invertVertical
        self.aimAssistEnabled = aimAssistEnabled
        self.aimAssistStrength = aimAssistStrength
    }
}

/// Ateş etme kaynağını belirtir.
public enum FireSource: String, Codable, Equatable, Sendable {
    /// Başparmak + işaret parmağı birleştirme (sensör darbesi)
    case pinchGesture
    /// Saat ekranındaki ateş düğmesine dokunma (yedek seçenek)
    case watchTap
    /// iPhone ekranından doğrudan test ateşi
    case phoneTap

    public var displayNameTR: String {
        switch self {
        case .pinchGesture: return "Parmak Birleştirme"
        case .watchTap: return "Saat Ekranı Dokunma"
        case .phoneTap: return "iPhone Dokunma"
        }
    }
}

/// Algılanan bir ateş olayının detayları.
public struct FireEvent: Codable, Equatable, Sendable {
    public var source: FireSource
    public var timestamp: Double
    /// Parmak darbesinin algılanan şiddeti (G cinsinden high-pass tepe değeri).
    public var impulseStrength: Double

    public init(source: FireSource, timestamp: Double, impulseStrength: Double = 0.0) {
        self.source = source
        self.timestamp = timestamp
        self.impulseStrength = impulseStrength
    }
}

/// Apple Watch CoreMotion'dan gelen tek bir sensör örneği.
public struct MotionSample: Codable, Equatable, Sendable {
    /// Örnek zaman damgası (saniye, Unix epoch veya monotonik saat).
    public var timestamp: Double
    /// Bilek açısı (radyan).
    public var pitch: Double
    public var roll: Double
    public var yaw: Double
    /// Jiroskop açısal hızı (rad/s).
    public var rotationRate: Vector3
    /// Yerçekiminden arındırılmış kullanıcı ivmesi (G).
    public var userAcceleration: Vector3
    /// Cihaz yönelim kuaterniyonu (opsiyonel; varsa bilek açısına göre çapraz kaymasız nişangâh hesaplanır).
    public var quaternion: Quaternion?

    public init(
        timestamp: Double,
        pitch: Double,
        roll: Double,
        yaw: Double,
        rotationRate: Vector3,
        userAcceleration: Vector3,
        quaternion: Quaternion? = nil
    ) {
        self.timestamp = timestamp
        self.pitch = pitch
        self.roll = roll
        self.yaw = yaw
        self.rotationRate = rotationRate
        self.userAcceleration = userAcceleration
        self.quaternion = quaternion
    }
}

/// WatchConnectivity üzerinden gönderilen kompakt paket türleri.
public enum WatchPacketKind: String, Codable, Equatable, Sendable {
    case motion
    case fire
    case calibrate
    case ping
}

/// Apple Watch -> iPhone gerçek zamanlı veri paketi.
public struct WatchPacket: Codable, Equatable, Sendable {
    public var kind: WatchPacketKind
    public var sequence: UInt64
    public var sentTimestamp: Double
    /// Watch üzerinde ölçülen gerçek sensör örnekleme frekansı (Hz).
    public var sensorFrequencyHz: Double
    /// Watch üzerinde tek sensör örneğinin işlenme süresi (ms).
    public var sensorProcessingMs: Double?
    /// Normalize edilmiş nişangâh konumu (0...1).
    public var aimPoint: NormalizedPoint?
    /// Jiroskop anlık değeri (tanılama ekranı için).
    public var gyro: Vector3?
    /// Ateş olayı (kind == .fire ise dolu).
    public var fireEvent: FireEvent?

    public init(
        kind: WatchPacketKind,
        sequence: UInt64,
        sentTimestamp: Double,
        sensorFrequencyHz: Double = 0,
        sensorProcessingMs: Double? = nil,
        aimPoint: NormalizedPoint? = nil,
        gyro: Vector3? = nil,
        fireEvent: FireEvent? = nil
    ) {
        self.kind = kind
        self.sequence = sequence
        self.sentTimestamp = sentTimestamp
        self.sensorFrequencyHz = sensorFrequencyHz
        self.sensorProcessingMs = sensorProcessingMs
        self.aimPoint = aimPoint
        self.gyro = gyro
        self.fireEvent = fireEvent
    }
}

/// WatchConnectivity bağlantı durumu.
public enum ConnectionStatus: String, Codable, Equatable, Sendable {
    case connected
    case reconnecting
    case disconnected
    case notPaired
    case watchAppNotInstalled
    case unsupported

    public var displayNameTR: String {
        switch self {
        case .connected: return "Bağlı"
        case .reconnecting: return "Yeniden Bağlanıyor"
        case .disconnected: return "Bağlantı Kesildi"
        case .notPaired: return "Saat Eşleşmemiş"
        case .watchAppNotInstalled: return "Watch Uygulaması Yüklü Değil"
        case .unsupported: return "Desteklenmiyor"
        }
    }
}

/// Tanılama ekranında canlı gösterilen tüm metrikler.
public struct DiagnosticsSnapshot: Codable, Equatable, Sendable {
    public var connectionStatus: ConnectionStatus
    public var sensorFrequencyHz: Double
    /// Son bir saniyedeki telefon alımı. Önceki alan adını korur.
    public var transmissionFrequencyHz: Double
    public var watchSendHz: Double?
    public var watchOptions: PerformanceOptions?
    public var averageFPS: Double = 0
    public var minimumFPS: Double = 0
    public var averageFrameMs: Double = 0
    public var longestFrameMs: Double = 0
    public var measuredIntervals: Int = 0
    public var measuredSeconds: Double = 0
    public var latencyMs: Double
    public var averageLatencyMs: Double
    public var latestGyro: Vector3
    public var lastFireEvent: FireEvent?
    public var totalFireCount: Int
    public var falseFireCount: Int
    public var droppedStalePackets: Int
    public var fps: Double
    public var frameTimeMs: Double
    public var worstFrameTimeMs: Double
    public var sensorProcessingMs: Double
    public var startupDurationMs: Double
    public var cpuUsagePercent: Double
    public var memoryUsageMB: Double
    public var assetsLoadedFromAtlas: Bool
    public var buildConfiguration: String

    public static let empty = DiagnosticsSnapshot(
        connectionStatus: .disconnected,
        sensorFrequencyHz: 0,
        transmissionFrequencyHz: 0,
        latencyMs: 0,
        averageLatencyMs: 0,
        latestGyro: .zero,
        lastFireEvent: nil,
        totalFireCount: 0,
        falseFireCount: 0,
        droppedStalePackets: 0,
        fps: 0,
        frameTimeMs: 0,
        worstFrameTimeMs: 0,
        sensorProcessingMs: 0,
        startupDurationMs: 0,
        cpuUsagePercent: 0,
        memoryUsageMB: 0,
        assetsLoadedFromAtlas: false,
        buildConfiguration: ""
    )

    public init(
        connectionStatus: ConnectionStatus,
        sensorFrequencyHz: Double,
        transmissionFrequencyHz: Double,
        latencyMs: Double,
        averageLatencyMs: Double,
        latestGyro: Vector3,
        lastFireEvent: FireEvent?,
        totalFireCount: Int,
        falseFireCount: Int,
        droppedStalePackets: Int,
        fps: Double = 0,
        frameTimeMs: Double = 0,
        worstFrameTimeMs: Double = 0,
        sensorProcessingMs: Double = 0,
        startupDurationMs: Double = 0,
        cpuUsagePercent: Double = 0,
        memoryUsageMB: Double = 0,
        assetsLoadedFromAtlas: Bool = false,
        buildConfiguration: String = ""
    ) {
        self.connectionStatus = connectionStatus
        self.sensorFrequencyHz = sensorFrequencyHz
        self.transmissionFrequencyHz = transmissionFrequencyHz
        self.latencyMs = latencyMs
        self.averageLatencyMs = averageLatencyMs
        self.latestGyro = latestGyro
        self.lastFireEvent = lastFireEvent
        self.totalFireCount = totalFireCount
        self.falseFireCount = falseFireCount
        self.droppedStalePackets = droppedStalePackets
        self.fps = fps
        self.frameTimeMs = frameTimeMs
        self.worstFrameTimeMs = worstFrameTimeMs
        self.sensorProcessingMs = sensorProcessingMs
        self.startupDurationMs = startupDurationMs
        self.cpuUsagePercent = cpuUsagePercent
        self.memoryUsageMB = memoryUsageMB
        self.assetsLoadedFromAtlas = assetsLoadedFromAtlas
        self.buildConfiguration = buildConfiguration
    }
}
