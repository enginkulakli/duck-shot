import Foundation
import Combine
import CoreMotion
import WatchKit
import DuckShotCore

/// Apple Watch Series 8 üzerinde 60 Hz / 100 Hz CoreMotion sensör akışını yönetir:
/// - Göreli kuaterniyon ile çapraz kaymasız nişangâh kontrolü,
/// - Tam otomatik 20-tekrarlı karşılaştırmalı parmak kalibrasyonu ve kalıcı profil saklama,
/// - Açılıp kapatılabilir, sensör-bastırmalı ateş titreşimi,
/// - Yalnızca kayıt/kalibrasyon sırasında açılan ham sensör akışıyla düşük CPU kullanımı.
final class MotionController: ObservableObject {
    private var isRunning = false
    @Published private(set) var sensorFrequencyHz: Double = 0
    @Published private(set) var lastFireLabel: String = "Henüz ateş edilmedi"
    @Published private(set) var isRecordingCSV: Bool = false
    @Published private(set) var recordedSampleCount: Int = 0
    @Published private(set) var lastCSVTransferStatus: String = ""
    @Published private(set) var calibrationPhase: PinchCalibrationSession.Phase = .idle
    @Published private(set) var calibrationNormalSecondsLeft: Int = 0
    @Published private(set) var calibrationGuidanceText: String = ""
    @Published private(set) var calibrationAutoDetectedCount: Int = 0
    @Published private(set) var calibrationMissedCount: Int = 0
    @Published private(set) var activeCalibrationProfile: PinchCalibrationProfile?

    @Published var samplingRate: SensorSamplingRate = .hz100 {
        didSet {
            if isRunning, oldValue != samplingRate {
                let rate = samplingRate
                motionQueue.addOperation { [weak self] in self?.restartMotionUpdates(rate: rate) }
            }
        }
    }

    @Published var pinchEnabled: Bool = true {
        didSet {
            let enabled = pinchEnabled
            motionQueue.addOperation { [weak self] in self?.pinchDetector.isEnabled = enabled }
        }
    }

    /// Her başarılı ateşlemede Apple Watch kısa ve belirgin titreşim versin mi?
    @Published var hapticOnFireEnabled: Bool = true {
        didSet {
            let enabled = hapticOnFireEnabled
            UserDefaults.standard.set(enabled, forKey: Self.hapticEnabledStorageKey)
            motionQueue.addOperation { [weak self] in self?.fireHaptics = enabled }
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
                    impulseThresholdG: 0.042,
                    jerkThresholdG: 0.025,
                    maxGyroMagnitudeRadPerSec: 3.1,
                    minImpulseToGyroRatio: 0.030,
                    cooldownSeconds: 0.14,
                    baselineAlpha: 0.09,
                    hapticBlankingSeconds: 0.070
                )
            case .medium:
                return .default
            case .firm:
                return .init(
                    impulseThresholdG: 0.090,
                    jerkThresholdG: 0.055,
                    maxGyroMagnitudeRadPerSec: 2.4,
                    minImpulseToGyroRatio: 0.048,
                    cooldownSeconds: 0.17,
                    baselineAlpha: 0.09,
                    hapticBlankingSeconds: 0.080
                )
            case .calibrated:
                return .default
            }
        }
    }

    private static let calibrationProfileStorageKey = "com.duckshot.watch.calibrationProfile.v3"
    private static let hapticEnabledStorageKey = "com.duckshot.watch.hapticOnFireEnabled"

    let sender: WatchSessionSender

    private lazy var motionManager = CMMotionManager()
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.duckshot.watch.motionQueue"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()

    // Aşağıdaki sensör durumu yalnızca motionQueue üzerinde güncellenir.
    private var activeRate: SensorSamplingRate = .hz100
    private var fireHaptics = true
    private var motionFrequencyHz = 0.0
    private var motionGeneration = 0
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
    private var rawSensorsActive: Bool = false
    private var isScreenDimmed: Bool = false
    private var smoothedProcessingMs: Double = 0
    private var uiThrottleCounter = 0
    private var normalPhaseTimer: Timer?

    init(sender: WatchSessionSender = WatchSessionSender()) {
        self.sender = sender

        if UserDefaults.standard.object(forKey: Self.hapticEnabledStorageKey) != nil {
            self.hapticOnFireEnabled = UserDefaults.standard.bool(forKey: Self.hapticEnabledStorageKey)
        }

        // Kalıcı saklanan kalibrasyon profilini başlangıçta yükle ve uygula.
        if let savedProfile = Self.loadSavedCalibrationProfile() {
            var cfg = savedProfile.recommendedConfig
            // Eski v0.3 profili kaydedilmişse bile v0.4 hızlı ateşleme sürelerini uygula.
            cfg.cooldownSeconds = min(cfg.cooldownSeconds, 0.16)
            cfg.hapticBlankingSeconds = min(cfg.hapticBlankingSeconds, 0.08)
            self.activeCalibrationProfile = savedProfile
            self.pinchThresholdLevel = .calibrated
            self.pinchDetector.config = cfg
        }

        self.sender.onSettingsReceived = { [weak self] newSettings in
            self?.motionQueue.addOperation { [weak self] in
                self?.aimProcessor.settings = newSettings
            }
        }

        self.sender.onRemoteCalibrateRequested = { [weak self] in
            self?.calibrate()
        }
    }

    deinit {
        normalPhaseTimer?.invalidate()
    }

    /// Always On (kararmış ekran) durumunda Watch UI güncellemelerini askıya alır,
    /// ancak sistem izin verdiği sürece sensör ve WatchConnectivity akışını sürdürür.
    func updateScreenDimmed(_ dimmed: Bool) {
        motionQueue.addOperation { [weak self] in
            self?.isScreenDimmed = dimmed
        }
        if !dimmed {
            sender.ensureConnected()
            if !isRunning {
                start()
            }
        }
    }

    /// watchOS uygulama yaşam döngüsü geçişlerini (resmi Apple kurallarına uygun şekilde) yönetir.
    func handleLifecycleActive() {
        sender.ensureConnected()
        if !isRunning {
            start()
        }
    }

    func handleLifecycleBackground() {
        stop()
    }

    /// Seçilen örnekleme hızıyla (60 Hz / 100 Hz) CoreMotion başlatır.
    func start() {
        guard PerformanceOptions.current.sensors, !isRunning, motionManager.isDeviceMotionAvailable else { return }
        // onAppear ve scenePhase ardışık geldiğinde ikinci bir başlangıç planlama.
        isRunning = true
        let rate = samplingRate
        let haptics = hapticOnFireEnabled
        motionQueue.addOperation { [weak self] in
            guard let self else { return }
            self.activeRate = rate
            self.fireHaptics = haptics
            self.pinchDetector.reset()
            self.aimProcessor.resetCalibration()
            self.lastSample = nil
            self.beginDeviceMotionUpdates()
        }
        if let saved = activeCalibrationProfile {
            sender.sendCalibrationProfile(saved)
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        normalPhaseTimer?.invalidate()
        if sensorFrequencyHz != 0 { sensorFrequencyHz = 0 }
        motionQueue.addOperation { [weak self] in
            guard let self else { return }
            self.motionGeneration &+= 1
            self.motionManager.stopDeviceMotionUpdates()
            self.stopRawSensorsIfNeeded()
        }
    }

    private func restartMotionUpdates(rate: SensorSamplingRate) {
        activeRate = rate
        motionManager.stopDeviceMotionUpdates()
        let shouldKeepRaw = rawSensorsActive
        stopRawSensorsIfNeeded()
        beginDeviceMotionUpdates()
        if shouldKeepRaw {
            startRawSensorsIfNeeded()
        }
    }

    private func beginDeviceMotionUpdates() {
        motionGeneration &+= 1
        let generation = motionGeneration
        frequencyMeter.reset()
        motionFrequencyHz = 0
        smoothedProcessingMs = 0
        motionManager.deviceMotionUpdateInterval = activeRate.intervalSeconds
        motionManager.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: motionQueue) { [weak self] motion, _ in
            guard let self, let motion, self.motionGeneration == generation else { return }
            self.handleDeviceMotion(motion)
        }
    }

    /// Ham ivmeölçer ve jiroskop akışları yalnızca CSV kaydı veya kalibrasyon açıkken çalıştırılır
    /// (normal oyunda CPU yükünü azaltır).
    private func startRawSensorsIfNeeded() {
        guard PerformanceOptions.current.sensors, PerformanceOptions.current.diagnostics, !rawSensorsActive else { return }
        let interval = activeRate.intervalSeconds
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
        rawSensorsActive = true
    }

    private func stopRawSensorsIfNeeded() {
        guard rawSensorsActive else { return }
        motionManager.stopAccelerometerUpdates()
        motionManager.stopGyroUpdates()
        rawSensorsActive = false
    }

    /// Mevcut bilek pozisyonunu ekranın merkezine (0.5, 0.5) kalibre eder.
    func calibrate() {
        guard PerformanceOptions.current.sensors else { return }
        playHapticWithBlanking(.directionUp, blankSeconds: 0.14)
        motionQueue.addOperation { [weak self] in
            guard let self else { return }
            if let sample = self.lastSample {
                self.aimProcessor.calibrate(with: sample)
            } else {
                self.aimProcessor.resetCalibration()
            }
            self.sender.sendCalibrate(sensorHz: self.motionFrequencyHz)
        }
    }

    /// Saat ekranına dokunarak ateş etme (korunan manuel seçenek + AssistiveTouch uyumlu).
    func manualTapFire() {
        if hapticOnFireEnabled {
            playHapticWithBlanking(.click, blankSeconds: 0.14)
        }
        motionQueue.addOperation { [weak self] in
            guard let self else { return }
            let now = Date().timeIntervalSince1970
            let event = FireEvent(source: .watchTap, timestamp: now, impulseStrength: 0)
            let gyro = self.lastSample?.rotationRate ?? .zero
            let aim = self.aimProcessor.currentPoint
            self.sender.sendFire(
                event: event,
                aimPoint: aim,
                gyro: gyro,
                sensorHz: self.motionFrequencyHz,
                processingMs: self.smoothedProcessingMs
            )
            if PerformanceOptions.current.ui {
                DispatchQueue.main.async { self.lastFireLabel = "Dokunma ile ateş" }
            }
        }
    }

    private func playHapticWithBlanking(_ type: WKHapticType, blankSeconds: Double) {
        guard PerformanceOptions.current.haptics else { return }
        let now = Date().timeIntervalSince1970
        motionQueue.addOperation { [weak self] in
            self?.pinchDetector.notifyHapticTriggered(at: now, duration: blankSeconds)
        }
        WKInterfaceDevice.current().play(type)
    }

    // MARK: - Ham Sensör CSV Kaydı

    func toggleRawCSVRecording() {
        guard PerformanceOptions.current.diagnostics, PerformanceOptions.current.sensors else { return }
        if isRecordingCSV {
            stopAndExportCSV(prefix: "raw_sensor")
        } else {
            motionQueue.addOperation { [weak self] in
                guard let self else { return }
                self.startRawSensorsIfNeeded()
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
            guard let self, self.recorder.isRecording else { return }
            self.recorder.stop()
            self.stopRawSensorsIfNeeded()
            let recording = self.recorder
            let rate = self.activeRate.rawValue
            // Binlerce satırın biçimlendirilmesi ve dosya G/Ç sensörleri durdurmamalı.
            DispatchQueue.global(qos: .utility).async {
                self.exportCSV(recording, rate: rate, prefix: prefix)
            }
        }
    }

    private func exportCSV(_ recording: SensorDataRecorder, rate: Int, prefix: String) {
        let csv = recording.exportCSV()
        let sampleCount = recording.records.count
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let fileName = "duckshot_\(prefix)_\(rate)Hz_\(formatter.string(from: Date())).csv"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)

        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            let queued = self.sender.transferCSVFile(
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
                self.lastCSVTransferStatus = queued ? "Aktarım sırada (\(sampleCount) örnek)" : "CSV kaydedildi, aktarım yok"
            }
        } catch {
            DispatchQueue.main.async {
                self.isRecordingCSV = false
                self.lastCSVTransferStatus = "CSV yazılamadı"
            }
        }
    }

    // MARK: - Tam Otomatik 20-Tekrarlı Parmak Kalibrasyonu

    /// Elle düğmeye basma zorunluluğu olmadan 5 sn normal bilek hareketi + 20 otomatik parmak birleştirme başlatır.
    func startPinchCalibration() {
        guard PerformanceOptions.current.sensors else { return }
        normalPhaseTimer?.invalidate()
        playHapticWithBlanking(.start, blankSeconds: 0.16)

        motionQueue.addOperation { [weak self] in
            guard let self else { return }
            self.startRawSensorsIfNeeded()
            self.calibrationSession = PinchCalibrationSession(targetPinchTrials: 20)
            self.calibrationSession.startNormalWristPhase()
            self.activeRecordingLabel = .normalWristMovement
            self.activeTrialIndex = 0
            let record = PerformanceOptions.current.diagnostics
            if record { self.recorder.start(at: Date().timeIntervalSince1970) }
            let phase = self.calibrationSession.phase

            DispatchQueue.main.async {
                self.isRecordingCSV = record
                self.calibrationPhase = phase
                self.calibrationNormalSecondsLeft = 5
                self.calibrationAutoDetectedCount = 0
                self.calibrationMissedCount = 0
                self.calibrationGuidanceText = "Bileğinizi normal nişan alır gibi oynatın"
                if record { self.lastCSVTransferStatus = "Otomatik kalibrasyon kaydı sürüyor" }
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
                self.beginAutomaticPinchTrials()
            }
        }
    }

    private func beginAutomaticPinchTrials() {
        normalPhaseTimer?.invalidate()
        playHapticWithBlanking(.directionUp, blankSeconds: 0.18)
        motionQueue.addOperation { [weak self] in
            guard let self else { return }
            let now = Date().timeIntervalSince1970
            self.calibrationSession.beginPinchTrialsPhase(at: now)
            self.activeRecordingLabel = .pinchCalibration
            self.activeTrialIndex = 1
            let phase = self.calibrationSession.phase
            DispatchQueue.main.async {
                self.calibrationPhase = phase
                self.calibrationGuidanceText = "Şimdi parmağınızı birleştirin (1/20)"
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
            self.stopRawSensorsIfNeeded()
            DispatchQueue.main.async {
                self.isRecordingCSV = false
                self.calibrationPhase = .idle
                self.calibrationNormalSecondsLeft = 0
                self.calibrationGuidanceText = ""
            }
        }
    }

    // MARK: - Kalıcı Kalibrasyon Profili

    private static func saveCalibrationProfile(_ profile: PinchCalibrationProfile) {
        if let data = try? PacketCodec.encodeCalibrationProfile(profile) {
            UserDefaults.standard.set(data, forKey: calibrationProfileStorageKey)
        }
    }

    private static func loadSavedCalibrationProfile() -> PinchCalibrationProfile? {
        guard let data = UserDefaults.standard.data(forKey: calibrationProfileStorageKey) else {
            return nil
        }
        return try? PacketCodec.decodeCalibrationProfile(from: data)
    }

    // MARK: - Sensör İşleme

    private func handleDeviceMotion(_ motion: CMDeviceMotion) {
        let diagnostics = PerformanceOptions.current.diagnostics
        let processingStart = diagnostics ? ProcessInfo.processInfo.systemUptime : 0
        let now = Date().timeIntervalSince1970
        let hz = diagnostics ? frequencyMeter.recordSample(at: motion.timestamp) : 0
        motionFrequencyHz = hz

        let q = motion.attitude.quaternion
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
            ),
            quaternion: Quaternion(x: q.x, y: q.y, z: q.z, w: q.w)
        )
        lastSample = sample

        let aim = aimProcessor.process(sample)
        let metrics = pinchDetector.processWithMetrics(sample)

        // Kalibrasyon aktifse otomatik 20-tekrarlı algılamayı yürüt.
        let isCalibrating: Bool
        var rowLabel = activeRecordingLabel
        switch calibrationSession.phase {
        case .recordingNormalWrist:
            isCalibrating = true
            _ = calibrationSession.processAutomaticSample(metrics: metrics, at: now)
        case .recordingPinchTrials:
            isCalibrating = true
            let event = calibrationSession.processAutomaticSample(metrics: metrics, at: now)
            switch event {
            case .none:
                break
            case .trialAutoDetected(let completed, let target, let peak):
                playHapticWithBlanking(.click, blankSeconds: 0.16)
                activeTrialIndex = completed + 1
                let phase = calibrationSession.phase
                let detected = calibrationSession.autoDetectedTrials
                let missed = calibrationSession.missedTrials
                DispatchQueue.main.async { [weak self] in
                    self?.calibrationPhase = phase
                    self?.calibrationAutoDetectedCount = detected
                    self?.calibrationMissedCount = missed
                    self?.calibrationGuidanceText = String(
                        format: "Algılandı (%.3fG) • Hazırlan (%d/%d)",
                        peak, completed + 1, target
                    )
                }
            case .trialRecordedAsMissed(let completed, let target, _):
                // Algılanamayan hareketi de CSV'ye etiketli olarak kaydet ve devam et.
                rowLabel = .pinchCalibrationMissed
                playHapticWithBlanking(.notification, blankSeconds: 0.18)
                activeTrialIndex = completed + 1
                let phase = calibrationSession.phase
                let detected = calibrationSession.autoDetectedTrials
                let missed = calibrationSession.missedTrials
                DispatchQueue.main.async { [weak self] in
                    self?.calibrationPhase = phase
                    self?.calibrationAutoDetectedCount = detected
                    self?.calibrationMissedCount = missed
                    self?.calibrationGuidanceText = "Zayıf sinyal kaydedildi • Devam (\(completed + 1)/\(target))"
                }
            case .completed(let profile):
                pinchDetector.config = profile.recommendedConfig
                Self.saveCalibrationProfile(profile)
                sender.sendCalibrationProfile(profile)
                playHapticWithBlanking(.success, blankSeconds: 0.20)
                let phase = calibrationSession.phase
                DispatchQueue.main.async { [weak self] in
                    self?.activeCalibrationProfile = profile
                    self?.pinchThresholdLevel = .calibrated
                    self?.calibrationPhase = phase
                    self?.calibrationAutoDetectedCount = profile.autoDetectedCount
                    self?.calibrationMissedCount = profile.missedCount
                    self?.calibrationGuidanceText = "20/20 otomatik tamamlandı!"
                }
                stopAndExportCSV(prefix: "auto_calibration_20pinch")
            }
        case .idle, .completed:
            isCalibrating = false
        }

        // Ham sensör kaydı açıksa CSV tamponuna ekle.
        if recorder.isRecording {
            recorder.append(
                timestamp: now,
                label: rowLabel,
                trialIndex: activeTrialIndex,
                targetRateHz: activeRate.rawValue,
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

        if diagnostics {
            let elapsedMs = (ProcessInfo.processInfo.systemUptime - processingStart) * 1000.0
            smoothedProcessingMs = smoothedProcessingMs == 0
                ? elapsedMs
                : (smoothedProcessingMs * 0.85 + elapsedMs * 0.15)
        }

        // 1) Normal oyunda parmak birleştirme algılandıysa anında (opsiyonel) titreşim + ateş paketi.
        if !isCalibrating, let fireEvent = metrics.fireEvent {
            if PerformanceOptions.current.haptics, fireHaptics {
                // Titreşim öncesi bastırma penceresini açarak titreşimin tekrar tetiklemesini önle.
                pinchDetector.notifyHapticTriggered(at: now)
                WKInterfaceDevice.current().play(.click)
            }
            sender.sendFire(
                event: fireEvent,
                aimPoint: aim,
                gyro: sample.rotationRate,
                sensorHz: hz,
                processingMs: smoothedProcessingMs
            )
            if PerformanceOptions.current.ui, !isScreenDimmed {
                DispatchQueue.main.async { [weak self] in
                    self?.lastFireLabel = String(format: "Parmak (%.3fG)", fireEvent.impulseStrength)
                }
            }
        }

        // 2) Güncel nişangâh konumunu paket birikmeden (~60 Hz tavanla) gönder.
        sender.sendMotion(
            aimPoint: aim,
            gyro: sample.rotationRate,
            sensorHz: hz,
            processingMs: smoothedProcessingMs
        )

        // 3) Watch UI'yi düşük sıklıkta (~5 Hz) güncelle; Always On kararmış ekranda UI'yi atla.
        guard PerformanceOptions.current.ui, diagnostics, !isScreenDimmed else { return }
        uiThrottleCounter += 1
        let throttleStride = max(12, activeRate.rawValue / 5)
        if uiThrottleCounter >= throttleStride {
            uiThrottleCounter = 0
            let sampleCount = recorder.records.count
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isRunning else { return }
                if self.sensorFrequencyHz != hz { self.sensorFrequencyHz = hz }
                if self.isRecordingCSV, self.recordedSampleCount != sampleCount {
                    self.recordedSampleCount = sampleCount
                }
            }
        }
    }
}
