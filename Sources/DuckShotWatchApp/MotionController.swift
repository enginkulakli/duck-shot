import Foundation
import CoreMotion
import WatchKit
import DuckShotCore

/// Apple Watch Series 8 üzerinde 60 Hz / 100 Hz CoreMotion sensör akışını yönetir,
/// bilek hareketlerini nişangâha dönüştürür, sensör tabanlı parmak birleştirme
/// (pinch) veya dokunarak ateş etmeyi işler, ham sensör CSV kaydı ve 20-tekrarlı
/// karşılaştırmalı parmak kalibrasyonunu çalıştırır.
final class MotionController: ObservableObject {
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var sensorFrequencyHz: Double = 0
    @Published private(set) var latestAim: NormalizedPoint = .center
    @Published private(set) var lastFireLabel: String = "Henüz ateş edilmedi"
    @Published private(set) var isRecordingCSV: Bool = false
    @Published private(set) var recordedSampleCount: Int = 0
    @Published private(set) var lastCSVTransferStatus: String = ""
    @Published private(set) var calibrationPhase: PinchCalibrationSession.Phase = .idle
    @Published private(set) var calibrationNormalSecondsLeft: Int = 0
    @Published private(set) var activeCalibrationProfile: PinchCalibrationProfile?

    @Published var samplingRate: SensorSamplingRate = .hz100 {
        didSet {
            if isRunning {
                restartMotionUpdates()
            }
        }
    }

    @Published var pinchEnabled: Bool = true {
        didSet {
            motionQueue.addOperation { [weak self] in
                self?.pinchDetector.isEnabled = self?.pinchEnabled ?? true
            }
        }
    }

    @Published var pinchThresholdLevel: PinchThresholdLevel = .medium {
        didSet {
            if pinchThresholdLevel != .calibrated {
                let cfg = pinchThresholdLevel.configuration
                motionQueue.addOperation { [weak self] in
                    self?.pinchDetector.config = cfg
                }
            } else if let profile = activeCalibrationProfile {
                motionQueue.addOperation { [weak self] in
                    self?.pinchDetector.config = profile.recommendedConfig
                }
            }
        }
    }

    enum PinchThresholdLevel: String, CaseIterable, Identifiable {
        case sensitive = "Hassas"
        case medium = "Orta"
        case firm = "Sert"
        case calibrated = "Kalibreli"

        var id: String { rawValue }

        var configuration: PinchFireDetector.Configuration {
            switch self {
            case .sensitive:
                return .init(
                    impulseThresholdG: 0.048,
                    jerkThresholdG: 0.030,
                    maxGyroMagnitudeRadPerSec: 3.0,
                    minImpulseToGyroRatio: 0.035,
                    cooldownSeconds: 0.28,
                    baselineAlpha: 0.08
                )
            case .medium:
                return .default
            case .firm:
                return .init(
                    impulseThresholdG: 0.105,
                    jerkThresholdG: 0.068,
                    maxGyroMagnitudeRadPerSec: 2.2,
                    minImpulseToGyroRatio: 0.055,
                    cooldownSeconds: 0.34,
                    baselineAlpha: 0.08
                )
            case .calibrated:
                return .default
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
    private var recorder = SensorDataRecorder()
    private var calibrationSession = PinchCalibrationSession(targetPinchTrials: 20)

    private var lastSample: MotionSample?
    private var latestRawAccelerometer: Vector3 = .zero
    private var latestRawGyroscope: Vector3 = .zero
    private var activeRecordingLabel: SensorRecordingLabel = .gameplay
    private var activeTrialIndex: Int = 0
    private var uiThrottleCounter = 0
    private var normalPhaseTimer: Timer?

    init(sender: WatchSessionSender = WatchSessionSender()) {
        self.sender = sender
        self.sender.onSettingsReceived = { [weak self] newSettings in
            self?.motionQueue.addOperation {
                self?.aimProcessor.settings = newSettings
            }
        }
    }

    deinit {
        normalPhaseTimer?.invalidate()
    }

    /// Seçilen örnekleme hızıyla (60 Hz / 100 Hz) CoreMotion başlatır.
    func start() {
        guard !isRunning else { return }
        guard motionManager.isDeviceMotionAvailable else { return }

        frequencyMeter.reset()
        pinchDetector.reset()
        aimProcessor.resetCalibration()
        beginMotionUpdates()

        DispatchQueue.main.async {
            self.isRunning = true
        }
    }

    func stop() {
        normalPhaseTimer?.invalidate()
        motionManager.stopDeviceMotionUpdates()
        motionManager.stopAccelerometerUpdates()
        motionManager.stopGyroUpdates()
        DispatchQueue.main.async {
            self.isRunning = false
            self.sensorFrequencyHz = 0
        }
    }

    private func restartMotionUpdates() {
        motionManager.stopDeviceMotionUpdates()
        motionManager.stopAccelerometerUpdates()
        motionManager.stopGyroUpdates()
        frequencyMeter.reset()
        beginMotionUpdates()
    }

    private func beginMotionUpdates() {
        let interval = samplingRate.intervalSeconds
        motionManager.deviceMotionUpdateInterval = interval

        if motionManager.isAccelerometerAvailable {
            motionManager.accelerometerUpdateInterval = interval
            motionManager.startAccelerometerUpdates(to: motionQueue) { [weak self] data, _ in
                guard let self, let data else { return }
                self.latestRawAccelerometer = Vector3(
                    x: data.acceleration.x,
                    y: data.acceleration.y,
                    z: data.acceleration.z
                )
            }
        }

        if motionManager.isGyroAvailable {
            motionManager.gyroUpdateInterval = interval
            motionManager.startGyroUpdates(to: motionQueue) { [weak self] data, _ in
                guard let self, let data else { return }
                self.latestRawGyroscope = Vector3(
                    x: data.rotationRate.x,
                    y: data.rotationRate.y,
                    z: data.rotationRate.z
                )
            }
        }

        motionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: motionQueue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            self.handleDeviceMotion(motion)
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

    /// Saat ekranına dokunarak ateş etme (ve AssistiveTouch birincil odak eylemi).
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

    // MARK: - Ham Sensör CSV Kaydı

    func toggleRawCSVRecording() {
        if isRecordingCSV {
            stopAndExportCSV(prefix: "raw_sensor")
        } else {
            motionQueue.addOperation { [weak self] in
                guard let self else { return }
                self.activeRecordingLabel = .gameplay
                self.activeTrialIndex = 0
                self.recorder.start(at: Date().timeIntervalSince1970)
                DispatchQueue.main.async {
                    self.isRecordingCSV = true
                    self.recordedSampleCount = 0
                    self.lastCSVTransferStatus = "Kayıt sürüyor..."
                }
            }
        }
    }

    private func stopAndExportCSV(prefix: String) {
        motionQueue.addOperation { [weak self] in
            guard let self else { return }
            self.recorder.stop()
            let csv = self.recorder.exportCSV()
            let sampleCount = self.recorder.records.count
            let rate = self.samplingRate.rawValue

            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd_HHmmss"
            let fileName = "duckshot_\(prefix)_\(rate)Hz_\(formatter.string(from: Date())).csv"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)

            do {
                try csv.write(to: url, atomically: true, encoding: .utf8)
                self.sender.transferCSVFile(
                    at: url,
                    metadata: [
                        "fileName": fileName,
                        "sampleCount": sampleCount,
                        "targetHz": rate
                    ]
                )
                DispatchQueue.main.async {
                    self.isRecordingCSV = false
                    self.recordedSampleCount = sampleCount
                    self.lastCSVTransferStatus = "iPhone'a aktarıldı (\(sampleCount) örnek)"
                }
            } catch {
                DispatchQueue.main.async {
                    self.isRecordingCSV = false
                    self.lastCSVTransferStatus = "CSV yazılamadı"
                }
            }
        }
    }

    // MARK: - 20-Tekrarlı Karşılaştırmalı Parmak Kalibrasyonu

    /// Aşama 1: 5 saniye normal bilek hareketi kaydeder, ardından 20 parmak birleştirme denemesine geçer.
    func startPinchCalibration() {
        normalPhaseTimer?.invalidate()
        WKInterfaceDevice.current().play(.start)

        motionQueue.addOperation { [weak self] in
            guard let self else { return }
            self.calibrationSession = PinchCalibrationSession(targetPinchTrials: 20)
            self.calibrationSession.startNormalWristPhase()
            self.activeRecordingLabel = .normalWristMovement
            self.activeTrialIndex = 0
            self.recorder.start(at: Date().timeIntervalSince1970)

            DispatchQueue.main.async {
                self.isRecordingCSV = true
                self.calibrationPhase = self.calibrationSession.phase
                self.calibrationNormalSecondsLeft = 5
                self.lastCSVTransferStatus = "Kalibrasyon kaydı sürüyor"
                self.startNormalPhaseCountdown()
            }
        }
    }

    private func startNormalPhaseCountdown() {
        normalPhaseTimer?.invalidate()
        normalPhaseTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            if self.calibrationNormalSecondsLeft > 1 {
                self.calibrationNormalSecondsLeft -= 1
            } else {
                timer.invalidate()
                self.calibrationNormalSecondsLeft = 0
                self.beginPinchTrials()
            }
        }
    }

    func beginPinchTrials() {
        normalPhaseTimer?.invalidate()
        WKInterfaceDevice.current().play(.directionUp)
        motionQueue.addOperation { [weak self] in
            guard let self else { return }
            self.calibrationSession.beginPinchTrialsPhase()
            self.activeRecordingLabel = .pinchCalibration
            self.activeTrialIndex = 1
            let phase = self.calibrationSession.phase
            DispatchQueue.main.async {
                self.calibrationPhase = phase
            }
        }
    }

    /// Kullanıcı bir parmak birleştirme denemesini yaptıktan sonra bir sonraki denemeye geçer (1..20).
    func recordNextPinchTrial() {
        WKInterfaceDevice.current().play(.click)
        motionQueue.addOperation { [weak self] in
            guard let self else { return }
            let nextPhase = self.calibrationSession.commitCurrentPinchTrial()

            switch nextPhase {
            case .recordingPinchTrials(let completed, _):
                self.activeTrialIndex = completed + 1
                DispatchQueue.main.async {
                    self.calibrationPhase = nextPhase
                }
            case .completed(let profile):
                self.pinchDetector.config = profile.recommendedConfig
                self.sender.sendCalibrationProfile(profile)
                DispatchQueue.main.async {
                    self.activeCalibrationProfile = profile
                    self.pinchThresholdLevel = .calibrated
                    self.calibrationPhase = nextPhase
                }
                WKInterfaceDevice.current().play(.success)
                self.stopAndExportCSV(prefix: "calibration_20pinch")
            default:
                break
            }
        }
    }

    func cancelPinchCalibration() {
        normalPhaseTimer?.invalidate()
        motionQueue.addOperation { [weak self] in
            guard let self else { return }
            self.calibrationSession = PinchCalibrationSession(targetPinchTrials: 20)
            self.activeRecordingLabel = .gameplay
            self.activeTrialIndex = 0
            self.recorder.stop()
            DispatchQueue.main.async {
                self.isRecordingCSV = false
                self.calibrationPhase = .idle
                self.calibrationNormalSecondsLeft = 0
            }
        }
    }

    // MARK: - Sensör İşleme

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

        // Nişangâh algoritması değiştirilmedi.
        let aim = aimProcessor.process(sample)

        // Parmak birleştirme metrikleri ve ateş algılama.
        let metrics = pinchDetector.processWithMetrics(sample)

        // Kalibrasyon aktifse tepe değerleri topla (kalibrasyon sırasında oyuna ateş gönderme).
        let isCalibrating: Bool
        switch calibrationSession.phase {
        case .recordingNormalWrist, .recordingPinchTrials:
            isCalibrating = true
            calibrationSession.ingest(metrics: metrics)
        case .idle, .completed:
            isCalibrating = false
        }

        // Ham sensör kaydı açıksa CSV tamponuna ekle.
        if recorder.isRecording {
            recorder.append(
                timestamp: now,
                label: activeRecordingLabel,
                trialIndex: activeTrialIndex,
                targetRateHz: samplingRate.rawValue,
                rawAccelerometer: latestRawAccelerometer,
                userAcceleration: sample.userAcceleration,
                rawGyroscope: latestRawGyroscope,
                rotationRate: sample.rotationRate,
                pitch: sample.pitch,
                roll: sample.roll,
                yaw: sample.yaw,
                highPassMagnitudeG: metrics.highPassMagnitudeG,
                jerkG: metrics.jerkG,
                detectorFired: metrics.fireEvent != nil
            )
        }

        // 1) Normal oyunda parmak birleştirme algılandıysa anında titreşim + ateş paketi.
        if !isCalibrating, let fireEvent = metrics.fireEvent {
            WKInterfaceDevice.current().play(.click)
            sender.sendFire(event: fireEvent, aimPoint: aim, gyro: sample.rotationRate, sensorHz: hz)
            DispatchQueue.main.async { [weak self] in
                self?.lastFireLabel = String(format: "Parmak (%.3fG)", fireEvent.impulseStrength)
            }
        }

        // 2) Güncel nişangâh konumunu paket birikmeden gönder.
        sender.sendMotion(aimPoint: aim, gyro: sample.rotationRate, sensorHz: hz)

        // 3) Watch UI'yi ~10 Hz'de güncelleyerek CPU/pil tasarrufu sağla.
        uiThrottleCounter += 1
        let throttleStride = max(6, samplingRate.rawValue / 10)
        if uiThrottleCounter >= throttleStride {
            uiThrottleCounter = 0
            let sampleCount = recorder.records.count
            DispatchQueue.main.async { [weak self] in
                self?.sensorFrequencyHz = hz
                self?.latestAim = aim
                if self?.isRecordingCSV == true {
                    self?.recordedSampleCount = sampleCount
                }
            }
        }
    }
}
