import Foundation

/// Apple Watch CoreMotion gerçek zamanlı örnekleme hızı seçenekleri.
/// Not: `CMMotionManager` Apple Watch Series 8'de gerçek zamanlı olarak 100 Hz'e kadar destekler.
/// `CMBatchedSensorManager` (200 Hz / 800 Hz) saniyede 1 kez toplu (batch) teslim yaptığı için
/// gerçek zamanlı düşük gecikmeli ateşlemeye uygun değildir.
public enum SensorSamplingRate: Int, CaseIterable, Codable, Identifiable, Sendable {
    case hz60 = 60
    case hz100 = 100

    public var id: Int { rawValue }

    public var intervalSeconds: Double {
        1.0 / Double(rawValue)
    }

    public var displayNameTR: String {
        switch self {
        case .hz60: return "60 Hz"
        case .hz100: return "100 Hz (Maks)"
        }
    }
}

/// Ham sensör kayıt satırının hangi deney aşamasına ait olduğunu belirtir.
public enum SensorRecordingLabel: String, Codable, Equatable, Sendable {
    case idle = "idle"
    case normalWristMovement = "normal_wrist"
    case pinchCalibration = "pinch_calibration"
    case pinchCalibrationMissed = "pinch_calibration_missed"
    case gameplay = "gameplay"
    case manualFire = "manual_fire"
}

/// Ham ivmeölçer, ham jiroskop ve işlenmiş hareket verilerini tutan tek kayıt satırı.
public struct RawSensorRecord: Codable, Equatable, Sendable {
    public var timestamp: Double
    public var elapsedSeconds: Double
    public var label: SensorRecordingLabel
    public var trialIndex: Int
    public var targetRateHz: Int
    /// Ham ivmeölçer (yerçekimi dahil, G).
    public var rawAccelerometer: Vector3
    /// Yerçekiminden arındırılmış kullanıcı ivmesi (G).
    public var userAcceleration: Vector3
    /// Ham jiroskop (rad/s).
    public var rawGyroscope: Vector3
    /// İşlenmiş cihaz dönüş hızı (rad/s).
    public var rotationRate: Vector3
    public var pitch: Double
    public var roll: Double
    public var yaw: Double
    public var highPassMagnitudeG: Double
    public var jerkG: Double
    public var detectorFired: Bool

    public init(
        timestamp: Double,
        elapsedSeconds: Double,
        label: SensorRecordingLabel,
        trialIndex: Int,
        targetRateHz: Int,
        rawAccelerometer: Vector3,
        userAcceleration: Vector3,
        rawGyroscope: Vector3,
        rotationRate: Vector3,
        pitch: Double,
        roll: Double,
        yaw: Double,
        highPassMagnitudeG: Double,
        jerkG: Double,
        detectorFired: Bool
    ) {
        self.timestamp = timestamp
        self.elapsedSeconds = elapsedSeconds
        self.label = label
        self.trialIndex = trialIndex
        self.targetRateHz = targetRateHz
        self.rawAccelerometer = rawAccelerometer
        self.userAcceleration = userAcceleration
        self.rawGyroscope = rawGyroscope
        self.rotationRate = rotationRate
        self.pitch = pitch
        self.roll = roll
        self.yaw = yaw
        self.highPassMagnitudeG = highPassMagnitudeG
        self.jerkG = jerkG
        self.detectorFired = detectorFired
    }
}

/// Ham sensör verilerini bellekte kaydeden ve RFC 4180 uyumlu CSV olarak dışa aktaran kaydedici.
public struct SensorDataRecorder: Sendable {
    public private(set) var isRecording: Bool = false
    public private(set) var records: [RawSensorRecord] = []
    public var maxRecords: Int

    private var startTimestamp: Double?

    public init(maxRecords: Int = 18_000) {
        // 100 Hz'de 3 dakika = 18.000 örnek (~2 MB CSV).
        self.maxRecords = maxRecords
    }

    public mutating func start(at timestamp: Double) {
        records.removeAll(keepingCapacity: true)
        startTimestamp = timestamp
        isRecording = true
    }

    public mutating func stop() {
        isRecording = false
    }

    public mutating func append(
        timestamp: Double,
        label: SensorRecordingLabel,
        trialIndex: Int,
        targetRateHz: Int,
        rawAccelerometer: Vector3,
        userAcceleration: Vector3,
        rawGyroscope: Vector3,
        rotationRate: Vector3,
        pitch: Double,
        roll: Double,
        yaw: Double,
        highPassMagnitudeG: Double,
        jerkG: Double,
        detectorFired: Bool
    ) {
        guard isRecording else { return }
        if startTimestamp == nil {
            startTimestamp = timestamp
        }
        let elapsed = timestamp - (startTimestamp ?? timestamp)

        if records.count >= maxRecords {
            records.removeFirst(max(1, maxRecords / 10))
        }

        records.append(
            RawSensorRecord(
                timestamp: timestamp,
                elapsedSeconds: elapsed,
                label: label,
                trialIndex: trialIndex,
                targetRateHz: targetRateHz,
                rawAccelerometer: rawAccelerometer,
                userAcceleration: userAcceleration,
                rawGyroscope: rawGyroscope,
                rotationRate: rotationRate,
                pitch: pitch,
                roll: roll,
                yaw: yaw,
                highPassMagnitudeG: highPassMagnitudeG,
                jerkG: jerkG,
                detectorFired: detectorFired
            )
        )
    }

    /// Kaydedilen tüm sensör verilerini CSV metnine dönüştürür.
    public func exportCSV() -> String {
        var lines: [String] = []
        lines.reserveCapacity(records.count + 1)
        lines.append(
            "timestamp,elapsed_s,label,trial_index,target_hz,raw_acc_x,raw_acc_y,raw_acc_z,user_acc_x,user_acc_y,user_acc_z,raw_gyro_x,raw_gyro_y,raw_gyro_z,rot_rate_x,rot_rate_y,rot_rate_z,pitch,roll,yaw,hp_mag_g,jerk_g,detector_fired"
        )

        for r in records {
            let line = String(
                format: "%.6f,%.4f,%@,%d,%d,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%d",
                r.timestamp,
                r.elapsedSeconds,
                r.label.rawValue,
                r.trialIndex,
                r.targetRateHz,
                r.rawAccelerometer.x, r.rawAccelerometer.y, r.rawAccelerometer.z,
                r.userAcceleration.x, r.userAcceleration.y, r.userAcceleration.z,
                r.rawGyroscope.x, r.rawGyroscope.y, r.rawGyroscope.z,
                r.rotationRate.x, r.rotationRate.y, r.rotationRate.z,
                r.pitch, r.roll, r.yaw,
                r.highPassMagnitudeG,
                r.jerkG,
                r.detectorFired ? 1 : 0
            )
            lines.append(line)
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// 20 tekrarlı parmak birleştirme + normal bilek hareketi karşılaştırmasından üretilen kalibrasyon profili.
public struct PinchCalibrationProfile: Codable, Equatable, Sendable {
    public var normalWristP95ImpulseG: Double
    public var normalWristP95JerkG: Double
    public var pinchMedianImpulseG: Double
    public var pinchP25ImpulseG: Double
    public var pinchP25JerkG: Double
    public var separationRatio: Double
    public var completedPinchTrials: Int
    public var autoDetectedCount: Int
    public var missedCount: Int
    public var recommendedConfig: PinchFireDetector.Configuration
    public var summaryTR: String

    public init(
        normalWristP95ImpulseG: Double,
        normalWristP95JerkG: Double,
        pinchMedianImpulseG: Double,
        pinchP25ImpulseG: Double,
        pinchP25JerkG: Double,
        separationRatio: Double,
        completedPinchTrials: Int,
        autoDetectedCount: Int = 0,
        missedCount: Int = 0,
        recommendedConfig: PinchFireDetector.Configuration,
        summaryTR: String
    ) {
        self.normalWristP95ImpulseG = normalWristP95ImpulseG
        self.normalWristP95JerkG = normalWristP95JerkG
        self.pinchMedianImpulseG = pinchMedianImpulseG
        self.pinchP25ImpulseG = pinchP25ImpulseG
        self.pinchP25JerkG = pinchP25JerkG
        self.separationRatio = separationRatio
        self.completedPinchTrials = completedPinchTrials
        self.autoDetectedCount = autoDetectedCount
        self.missedCount = missedCount
        self.recommendedConfig = recommendedConfig
        self.summaryTR = summaryTR
    }
}

/// Otomatik kalibrasyon adımında üretilen durum geçiş olayı.
public enum AutomaticCalibrationEvent: Equatable, Sendable {
    case none
    /// Parmak darbesi otomatik algılandı ve deneme kaydedildi.
    case trialAutoDetected(completed: Int, target: Int, peakImpulseG: Double)
    /// Deneme süresi içinde belirgin darbe algılanamadı; penceredeki tepe sinyal yine de kaydedildi.
    case trialRecordedAsMissed(completed: Int, target: Int, peakImpulseG: Double)
    /// 20 tekrar tamamlandı ve profil üretildi.
    case completed(PinchCalibrationProfile)
}

/// Kullanıcının önce normal bilek hareketi, ardından 20 kez parmak birleştirme yaparak
/// elle düğmeye basmadan otomatik veri topladığı ve kişiselleştirilmiş eşik hesapladığı kalibrasyon oturumu.
public struct PinchCalibrationSession: Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        case recordingNormalWrist
        case recordingPinchTrials(completed: Int, target: Int)
        case completed(PinchCalibrationProfile)
    }

    public let targetPinchTrials: Int
    public private(set) var phase: Phase = .idle

    /// Normal bilek hareketi sırasında toplanan high-pass ivme ve jerk örnekleri.
    public private(set) var normalImpulseSamples: [Double] = []
    public private(set) var normalJerkSamples: [Double] = []

    /// Her bir parmak birleştirme denemesinde yakalanan tepe darbe ve jerk değerleri.
    public private(set) var pinchTrialPeakImpulses: [Double] = []
    public private(set) var pinchTrialPeakJerks: [Double] = []
    public private(set) var autoDetectedTrials: Int = 0
    public private(set) var missedTrials: Int = 0

    /// Otomatik algılama penceresi ayarları.
    public var trialTimeoutSeconds: Double = 2.6
    public var interTrialRestSeconds: Double = 0.70

    private var currentTrialPeakImpulse: Double = 0
    private var currentTrialPeakJerk: Double = 0
    private var trialWindowStartTimestamp: Double?
    private var restUntilTimestamp: Double = -.greatestFiniteMagnitude
    private var baselineNormalP95Impulse: Double = 0.025

    public init(targetPinchTrials: Int = 20) {
        self.targetPinchTrials = max(1, targetPinchTrials)
    }

    public mutating func startNormalWristPhase() {
        normalImpulseSamples.removeAll()
        normalJerkSamples.removeAll()
        pinchTrialPeakImpulses.removeAll()
        pinchTrialPeakJerks.removeAll()
        autoDetectedTrials = 0
        missedTrials = 0
        currentTrialPeakImpulse = 0
        currentTrialPeakJerk = 0
        trialWindowStartTimestamp = nil
        restUntilTimestamp = -.greatestFiniteMagnitude
        phase = .recordingNormalWrist
    }

    public mutating func beginPinchTrialsPhase(at timestamp: Double = 0) {
        pinchTrialPeakImpulses.removeAll()
        pinchTrialPeakJerks.removeAll()
        autoDetectedTrials = 0
        missedTrials = 0
        currentTrialPeakImpulse = 0
        currentTrialPeakJerk = 0
        baselineNormalP95Impulse = max(0.015, Self.percentile(normalImpulseSamples, p: 0.95))
        trialWindowStartTimestamp = timestamp > 0 ? timestamp : nil
        restUntilTimestamp = timestamp > 0 ? (timestamp + 0.35) : -.greatestFiniteMagnitude
        phase = .recordingPinchTrials(completed: 0, target: targetPinchTrials)
    }

    /// Otomatik algılama için düşük ön-eşik (algılanamayan hafif darbeleri de yakalamaya çalışır).
    public var automaticDetectionThresholdG: Double {
        min(max(baselineNormalP95Impulse * 1.25, 0.032), 0.12)
    }

    /// Her sensör örneğinde çağrılır; aktif aşamaya göre tepe değerleri toplar.
    public mutating func ingest(metrics: PinchFireDetector.SampleMetrics) {
        switch phase {
        case .recordingNormalWrist:
            normalImpulseSamples.append(metrics.highPassMagnitudeG)
            normalJerkSamples.append(max(0, metrics.jerkG))
        case .recordingPinchTrials:
            if metrics.highPassMagnitudeG > currentTrialPeakImpulse {
                currentTrialPeakImpulse = metrics.highPassMagnitudeG
            }
            if metrics.jerkG > currentTrialPeakJerk {
                currentTrialPeakJerk = metrics.jerkG
            }
        case .idle, .completed:
            break
        }
    }

    /// Otomatik 20-tekrarlı kalibrasyon akışı:
    /// - Elle düğmeye basmadan parmak darbesini algılar ve kaydeder.
    /// - `trialTimeoutSeconds` içinde algılanamazsa penceredeki en yüksek tepe değerle yine kaydeder.
    /// - 20. tekrar tamamlandığında kalibrasyonu otomatik bitirir.
    public mutating func processAutomaticSample(
        metrics: PinchFireDetector.SampleMetrics,
        at timestamp: Double
    ) -> AutomaticCalibrationEvent {
        switch phase {
        case .recordingNormalWrist:
            ingest(metrics: metrics)
            return .none

        case .recordingPinchTrials(let completed, let target):
            if trialWindowStartTimestamp == nil {
                trialWindowStartTimestamp = timestamp
            }
            // Denemeler arası kısa dinlenme (yönlendirme/onay titreşimi sönümlensin).
            if timestamp < restUntilTimestamp {
                return .none
            }

            ingest(metrics: metrics)

            let autoThreshold = automaticDetectionThresholdG
            let gyroAllowed = metrics.gyroMagnitudeRadPerSec <= 2.9
            let detected = gyroAllowed
                && metrics.highPassMagnitudeG >= autoThreshold
                && metrics.jerkG >= (autoThreshold * 0.50)

            if detected {
                let peak = currentTrialPeakImpulse
                autoDetectedTrials += 1
                let nextPhase = commitCurrentPinchTrial(at: timestamp)
                if case .completed(let profile) = nextPhase {
                    return .completed(profile)
                }
                return .trialAutoDetected(completed: completed + 1, target: target, peakImpulseG: peak)
            }

            // Süre dolduysa algılanamayan hareketi de pencere tepe değeriyle kaydet.
            if let start = trialWindowStartTimestamp, (timestamp - start) >= trialTimeoutSeconds {
                let peak = currentTrialPeakImpulse
                missedTrials += 1
                let nextPhase = commitCurrentPinchTrial(at: timestamp)
                if case .completed(let profile) = nextPhase {
                    return .completed(profile)
                }
                return .trialRecordedAsMissed(completed: completed + 1, target: target, peakImpulseG: peak)
            }

            return .none

        case .idle, .completed:
            return .none
        }
    }

    /// Bir parmak birleştirme denemesini tamamlar (otomatik veya test amaçlı manuel çağrı).
    @discardableResult
    public mutating func commitCurrentPinchTrial(at timestamp: Double = 0) -> Phase {
        guard case .recordingPinchTrials(let completed, let target) = phase else {
            return phase
        }

        pinchTrialPeakImpulses.append(currentTrialPeakImpulse)
        pinchTrialPeakJerks.append(currentTrialPeakJerk)
        currentTrialPeakImpulse = 0
        currentTrialPeakJerk = 0

        let nextCompleted = completed + 1
        if nextCompleted >= target {
            let profile = computeProfile()
            phase = .completed(profile)
        } else {
            if timestamp > 0 {
                restUntilTimestamp = timestamp + interTrialRestSeconds
                trialWindowStartTimestamp = restUntilTimestamp
            }
            phase = .recordingPinchTrials(completed: nextCompleted, target: target)
        }
        return phase
    }

    public func computeProfile() -> PinchCalibrationProfile {
        let normalP95Impulse = Self.percentile(normalImpulseSamples, p: 0.95)
        let normalP95Jerk = Self.percentile(normalJerkSamples, p: 0.95)

        // Kişiselleştirilmiş eşik hesabında yalnızca sıfırdan büyük gerçek darbe örneklerini
        // (mümkünse) kullan; algılanamayan 0'a yakın denemeler medyanı yapay düşürmesin.
        let nonZeroImpulses = pinchTrialPeakImpulses.filter { $0 > 0.01 }
        let usableImpulses = nonZeroImpulses.count >= 5 ? nonZeroImpulses : pinchTrialPeakImpulses
        let nonZeroJerks = pinchTrialPeakJerks.filter { $0 > 0.005 }
        let usableJerks = nonZeroJerks.count >= 5 ? nonZeroJerks : pinchTrialPeakJerks

        let pinchMedianImpulse = Self.percentile(usableImpulses, p: 0.50)
        let pinchP25Impulse = Self.percentile(usableImpulses, p: 0.25)
        let pinchP25Jerk = Self.percentile(usableJerks, p: 0.25)

        let denominator = max(normalP95Impulse, 0.01)
        let separation = pinchP25Impulse / denominator

        // Önerilen eşik: Normal bilek gürültüsünün üstü ile parmak P25 değerinin orta noktası.
        let suggestedImpulse: Double
        if pinchP25Impulse > normalP95Impulse {
            suggestedImpulse = normalP95Impulse + (pinchP25Impulse - normalP95Impulse) * 0.40
        } else {
            suggestedImpulse = max(0.038, pinchMedianImpulse * 0.68)
        }

        let suggestedJerk: Double
        if pinchP25Jerk > normalP95Jerk {
            suggestedJerk = normalP95Jerk + (pinchP25Jerk - normalP95Jerk) * 0.40
        } else {
            suggestedJerk = max(0.024, suggestedImpulse * 0.58)
        }

        let clampedImpulse = min(max(suggestedImpulse, 0.032), 0.30)
        let clampedJerk = min(max(suggestedJerk, 0.018), 0.22)

        let summary: String
        if separation >= 1.6 {
            summary = "Güçlü ayrım (\(String(format: "%.2fx", separation))). Kişiselleştirilmiş parmak ateşi hazır."
        } else if separation >= 1.15 {
            summary = "Orta ayrım (\(String(format: "%.2fx", separation))). Kişiselleştirilmiş eşik uygulandı; yanlış ateşleme izlenmeli."
        } else {
            summary = "Zayıf ayrım (\(String(format: "%.2fx", separation))). Parmak darbesi normal hareketle örtüşüyor; dokunarak ateşleme önerilir."
        }

        let recommended = PinchFireDetector.Configuration(
            impulseThresholdG: clampedImpulse,
            jerkThresholdG: clampedJerk,
            maxGyroMagnitudeRadPerSec: 2.8,
            minImpulseToGyroRatio: 0.038,
            cooldownSeconds: 0.15,
            baselineAlpha: 0.09,
            hapticBlankingSeconds: 0.075
        )

        return PinchCalibrationProfile(
            normalWristP95ImpulseG: normalP95Impulse,
            normalWristP95JerkG: normalP95Jerk,
            pinchMedianImpulseG: pinchMedianImpulse,
            pinchP25ImpulseG: pinchP25Impulse,
            pinchP25JerkG: pinchP25Jerk,
            separationRatio: separation,
            completedPinchTrials: pinchTrialPeakImpulses.count,
            autoDetectedCount: autoDetectedTrials,
            missedCount: missedTrials,
            recommendedConfig: recommended,
            summaryTR: summary
        )
    }

    public static func percentile(_ values: [Double], p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let clampedP = min(max(p, 0.0), 1.0)
        let index = Int(Double(sorted.count - 1) * clampedP)
        return sorted[index]
    }
}
