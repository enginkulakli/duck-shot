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

/// Nişangâh hassasiyet, yumuşatma ve titreme filtresi ayarları.
public struct AimSettings: Codable, Equatable, Sendable {
    /// Hareket hassasiyeti çarpanı (0.4 – 3.0).
    public var sensitivity: Double
    /// Üstel yumuşatma katsayısı (0.05 = çok yumuşak, 1.0 = ham/anlık).
    public var smoothing: Double
    /// Titreme filtresi eşiği (radyan cinsinden küçük hareketleri bastırır).
    public var jitterDeadzone: Double
    /// Yatay ekseni ters çevir (sol/sağ bilek tercihi için).
    public var invertHorizontal: Bool
    /// Dikey ekseni ters çevir.
    public var invertVertical: Bool

    public static let `default` = AimSettings(
        sensitivity: 1.35,
        smoothing: 0.28,
        jitterDeadzone: 0.012,
        invertHorizontal: false,
        invertVertical: false
    )

    public init(
        sensitivity: Double = 1.35,
        smoothing: Double = 0.28,
        jitterDeadzone: Double = 0.012,
        invertHorizontal: Bool = false,
        invertVertical: Bool = false
    ) {
        self.sensitivity = sensitivity
        self.smoothing = smoothing
        self.jitterDeadzone = jitterDeadzone
        self.invertHorizontal = invertHorizontal
        self.invertVertical = invertVertical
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

    public init(
        timestamp: Double,
        pitch: Double,
        roll: Double,
        yaw: Double,
        rotationRate: Vector3,
        userAcceleration: Vector3
    ) {
        self.timestamp = timestamp
        self.pitch = pitch
        self.roll = roll
        self.yaw = yaw
        self.rotationRate = rotationRate
        self.userAcceleration = userAcceleration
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
        aimPoint: NormalizedPoint? = nil,
        gyro: Vector3? = nil,
        fireEvent: FireEvent? = nil
    ) {
        self.kind = kind
        self.sequence = sequence
        self.sentTimestamp = sentTimestamp
        self.sensorFrequencyHz = sensorFrequencyHz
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
public struct DiagnosticsSnapshot: Equatable, Sendable {
    public var connectionStatus: ConnectionStatus
    public var sensorFrequencyHz: Double
    public var transmissionFrequencyHz: Double
    public var latencyMs: Double
    public var averageLatencyMs: Double
    public var latestGyro: Vector3
    public var lastFireEvent: FireEvent?
    public var totalFireCount: Int
    public var falseFireCount: Int
    public var droppedStalePackets: Int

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
        droppedStalePackets: 0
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
        droppedStalePackets: Int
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
    }
}
