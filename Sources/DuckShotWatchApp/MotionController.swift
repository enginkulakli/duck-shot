import Foundation
import CoreMotion
import WatchKit
import DuckShotCore

/// Apple Watch Series 8 üzerinde 60 Hz CoreMotion sensör akışını yönetir,
/// bilek hareketlerini nişangâha dönüştürür ve sensör tabanlı parmak birleştirme
/// (pinch) veya dokunarak ateş etmeyi işler.
final class MotionController: ObservableObject {
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var sensorFrequencyHz: Double = 0
    @Published private(set) var latestAim: NormalizedPoint = .center
    @Published private(set) var lastFireLabel: String = "Henüz ateş edilmedi"
    @Published var pinchEnabled: Bool = true {
        didSet {
            motionQueue.addOperation { [weak self] in
                self?.pinchDetector.isEnabled = self?.pinchEnabled ?? true
            }
        }
    }
    @Published var pinchThresholdLevel: PinchThresholdLevel = .medium {
        didSet {
            let cfg = pinchThresholdLevel.configuration
            motionQueue.addOperation { [weak self] in
                self?.pinchDetector.config = cfg
            }
        }
    }

    enum PinchThresholdLevel: String, CaseIterable, Identifiable {
        case sensitive = "Hassas"
        case medium = "Orta"
        case firm = "Sert"

        var id: String { rawValue }

        var configuration: PinchFireDetector.Configuration {
            switch self {
            case .sensitive:
                return .init(impulseThresholdG: 0.25, jerkThresholdG: 0.18, maxGyroMagnitudeRadPerSec: 3.8, cooldownSeconds: 0.30)
            case .medium:
                return .default
            case .firm:
                return .init(impulseThresholdG: 0.48, jerkThresholdG: 0.34, maxGyroMagnitudeRadPerSec: 3.0, cooldownSeconds: 0.35)
            }
        }
    }

    let sender: WatchSessionSender

    private let motionManager = CMMotionManager()
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.duckshot.watch.motionQueue"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()

    private var aimProcessor = AimProcessor(settings: .default)
    private var pinchDetector = PinchFireDetector(config: .default, isEnabled: true)
    private var frequencyMeter = FrequencyMeter(windowSeconds: 1.0)
    private var lastSample: MotionSample?
    private var uiThrottleCounter = 0

    init(sender: WatchSessionSender = WatchSessionSender()) {
        self.sender = sender
        self.sender.onSettingsReceived = { [weak self] newSettings in
            self?.motionQueue.addOperation {
                self?.aimProcessor.settings = newSettings
            }
        }
    }

    /// 60 Hz hedefiyle CoreMotion (jiroskop + ivmeölçer füzyonu) başlatır.
    func start() {
        guard !isRunning else { return }
        guard motionManager.isDeviceMotionAvailable else { return }

        motionManager.deviceMotionUpdateInterval = 1.0 / 60.0
        frequencyMeter.reset()
        pinchDetector.reset()
        aimProcessor.resetCalibration()

        motionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: motionQueue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            self.handleDeviceMotion(motion)
        }

        DispatchQueue.main.async {
            self.isRunning = true
        }
    }

    func stop() {
        motionManager.stopDeviceMotionUpdates()
        DispatchQueue.main.async {
            self.isRunning = false
            self.sensorFrequencyHz = 0
        }
    }

    /// Mevcut bilek pozisyonunu ekranın merkezine (0.5, 0.5) kalibre eder.
    func calibrate() {
        WKInterfaceDevice.current().play(.directionUp)
        motionQueue.addOperation { [weak self] in
            guard let self else { return }
            if let sample = self.lastSample {
                self.aimProcessor.calibrate(with: sample)
            } else {
                self.aimProcessor.resetCalibration()
            }
            let hz = self.sensorFrequencyHz
            self.sender.sendCalibrate(sensorHz: hz)
            DispatchQueue.main.async {
                self.latestAim = .center
            }
        }
    }

    /// Saat ekranına dokunarak ateş etme (parmak algılama yedek seçeneği).
    func manualTapFire() {
        WKInterfaceDevice.current().play(.click)
        motionQueue.addOperation { [weak self] in
            guard let self else { return }
            let now = Date().timeIntervalSince1970
            let event = FireEvent(source: .watchTap, timestamp: now, impulseStrength: 0)
            let gyro = self.lastSample?.rotationRate ?? .zero
            let aim = self.aimProcessor.currentPoint
            self.sender.sendFire(event: event, aimPoint: aim, gyro: gyro, sensorHz: self.sensorFrequencyHz)
            DispatchQueue.main.async {
                self.lastFireLabel = "Dokunma ile ateş"
            }
        }
    }

    private func handleDeviceMotion(_ motion: CMDeviceMotion) {
        let now = Date().timeIntervalSince1970
        let hz = frequencyMeter.recordSample(at: now)

        let sample = MotionSample(
            timestamp: now,
            pitch: motion.attitude.pitch,
            roll: motion.attitude.roll,
            yaw: motion.attitude.yaw,
            rotationRate: Vector3(
                x: motion.rotationRate.x,
                y: motion.rotationRate.y,
                z: motion.rotationRate.z
            ),
            userAcceleration: Vector3(
                x: motion.userAcceleration.x,
                y: motion.userAcceleration.y,
                z: motion.userAcceleration.z
            )
        )
        lastSample = sample

        let aim = aimProcessor.process(sample)

        // 1) Parmak birleştirme (pinch) darbesi algılandıysa anında titreşim + ateş paketi.
        if let fireEvent = pinchDetector.process(sample) {
            WKInterfaceDevice.current().play(.click)
            sender.sendFire(event: fireEvent, aimPoint: aim, gyro: sample.rotationRate, sensorHz: hz)
            DispatchQueue.main.async { [weak self] in
                self?.lastFireLabel = String(format: "Parmak (%.2fG)", fireEvent.impulseStrength)
            }
        }

        // 2) Güncel nişangâh konumunu paket birikmeden gönder.
        sender.sendMotion(aimPoint: aim, gyro: sample.rotationRate, sensorHz: hz)

        // 3) Watch UI'yi her 6 örnekte bir (~10 Hz) güncelleyerek CPU/pil tasarrufu sağla.
        uiThrottleCounter += 1
        if uiThrottleCounter >= 6 {
            uiThrottleCounter = 0
            DispatchQueue.main.async { [weak self] in
                self?.sensorFrequencyHz = hz
                self?.latestAim = aim
            }
        }
    }
}
