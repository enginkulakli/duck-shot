import XCTest
@testable import DuckShotCore

final class DuckShotCoreTests: XCTestCase {

    // MARK: - AimProcessor Tests

    func testAimProcessorCalibratesToCenter() {
        var processor = AimProcessor(settings: .default)
        let sample = MotionSample(
            timestamp: 1.0,
            pitch: 0.3,
            roll: 0.1,
            yaw: -0.5,
            rotationRate: .zero,
            userAcceleration: .zero
        )
        let pt = processor.process(sample)
        XCTAssertEqual(pt.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(pt.y, 0.5, accuracy: 0.0001)
    }

    func testAimProcessorFiltersSmallJitter() {
        var processor = AimProcessor(
            settings: AimSettings(sensitivity: 1.5, smoothing: 1.0, jitterDeadzone: 0.02)
        )
        let base = MotionSample(
            timestamp: 1.0, pitch: 0, roll: 0, yaw: 0,
            rotationRate: .zero, userAcceleration: .zero
        )
        _ = processor.process(base)

        // Deadzone içindeki küçük titreme nişangâhı oynatmamalı.
        let jitter = MotionSample(
            timestamp: 1.016, pitch: 0.01, roll: 0, yaw: -0.015,
            rotationRate: .zero, userAcceleration: .zero
        )
        let afterJitter = processor.process(jitter)
        XCTAssertEqual(afterJitter.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(afterJitter.y, 0.5, accuracy: 0.0001)

        // Deadzone dışındaki bilinçli bilek hareketi sağa ve yukarı taşımalı.
        let intentional = MotionSample(
            timestamp: 1.033, pitch: 0.15, roll: 0, yaw: -0.20,
            rotationRate: .zero, userAcceleration: .zero
        )
        let moved = processor.process(intentional)
        XCTAssertGreaterThan(moved.x, 0.55)
        XCTAssertGreaterThan(moved.y, 0.55)
    }

    func testAimProcessorWrapsYawAcrossPiBoundary() {
        let wrapped = AimProcessor.wrapAngle(3.10 - (-3.10))
        XCTAssertEqual(wrapped, -0.0831853, accuracy: 0.001)
    }

    // MARK: - PinchFireDetector Tests

    func testPinchFireDetectorTriggersOnSharpImpulseAndRespectsCooldown() {
        var detector = PinchFireDetector(config: .default)

        // Stabil başlangıç
        let s0 = MotionSample(
            timestamp: 10.0, pitch: 0, roll: 0, yaw: 0,
            rotationRate: .zero, userAcceleration: .zero
        )
        XCTAssertNil(detector.process(s0))

        // Parmak birleştirme darbesi (yüksek ivme darbesi, düşük bilek dönüşü)
        let s1 = MotionSample(
            timestamp: 10.016, pitch: 0, roll: 0, yaw: 0,
            rotationRate: Vector3(x: 0.4, y: 0.2, z: 0.1),
            userAcceleration: Vector3(x: 0.55, y: 0.15, z: 0.20)
        )
        let fire1 = detector.process(s1)
        XCTAssertNotNil(fire1)
        XCTAssertEqual(fire1?.source, .pinchGesture)

        // Cooldown içinde ikinci darbe tetiklenmemeli
        let s2 = MotionSample(
            timestamp: 10.10, pitch: 0, roll: 0, yaw: 0,
            rotationRate: Vector3(x: 0.2, y: 0.1, z: 0.1),
            userAcceleration: Vector3(x: 0.80, y: 0.1, z: 0.1)
        )
        XCTAssertNil(detector.process(s2))
    }

    func testPinchFireDetectorRejectsFastWristSwing() {
        var detector = PinchFireDetector(config: .default)
        let s0 = MotionSample(
            timestamp: 20.0, pitch: 0, roll: 0, yaw: 0,
            rotationRate: .zero, userAcceleration: .zero
        )
        _ = detector.process(s0)

        // Hızlı bilek savurması (yüksek gyro) ateş sayılmamalı
        let swing = MotionSample(
            timestamp: 20.016, pitch: 0, roll: 0, yaw: 0,
            rotationRate: Vector3(x: 4.5, y: 2.0, z: 1.0),
            userAcceleration: Vector3(x: 0.65, y: 0.2, z: 0.1)
        )
        XCTAssertNil(detector.process(swing))
    }

    // MARK: - TelemetryTracker & PacketCodec Tests

    func testTelemetryDropsOutOfOrderAndStalePackets() {
        var tracker = TelemetryTracker(maxPacketAgeSeconds: 0.25)

        let p1 = WatchPacket(
            kind: .motion, sequence: 10, sentTimestamp: 100.00,
            sensorFrequencyHz: 60.0, aimPoint: .center, gyro: Vector3(x: 0.1, y: 0.2, z: 0.3)
        )
        XCTAssertTrue(tracker.recordIncomingPacket(p1, receivedAt: 100.03))

        // Eski sıra numaralı paket düşürülmeli
        let outOfOrder = WatchPacket(
            kind: .motion, sequence: 9, sentTimestamp: 100.01,
            sensorFrequencyHz: 60.0, aimPoint: .center
        )
        XCTAssertFalse(tracker.recordIncomingPacket(outOfOrder, receivedAt: 100.04))

        // 400 ms gecikmiş eski paket düşürülmeli
        let stale = WatchPacket(
            kind: .motion, sequence: 11, sentTimestamp: 100.00,
            sensorFrequencyHz: 60.0, aimPoint: .center
        )
        XCTAssertFalse(tracker.recordIncomingPacket(stale, receivedAt: 100.40))
        XCTAssertEqual(tracker.snapshot.droppedStalePackets, 2)

        tracker.recordRoundTripLatency(rttSeconds: 0.044)
        XCTAssertEqual(tracker.snapshot.latencyMs, 22.0, accuracy: 0.01)

        tracker.markFalseFire()
        XCTAssertEqual(tracker.snapshot.falseFireCount, 1)
    }

    func testPacketCodecRoundTrip() throws {
        let original = WatchPacket(
            kind: .fire,
            sequence: 42,
            sentTimestamp: 12345.678,
            sensorFrequencyHz: 59.8,
            aimPoint: NormalizedPoint(x: 0.33, y: 0.77),
            gyro: Vector3(x: 0.5, y: -0.4, z: 0.1),
            fireEvent: FireEvent(source: .pinchGesture, timestamp: 12345.678, impulseStrength: 0.62)
        )
        let data = try PacketCodec.encode(original)
        let decoded = try PacketCodec.decodePacket(from: data)
        XCTAssertEqual(original, decoded)
    }

    // MARK: - GameEngine Tests

    func testGameEngineHitMakesDuckFallAndAwardsPoints() {
        var engine = GameEngine()
        let duck = DuckEntity(
            position: NormalizedPoint(x: 0.5, y: 0.6),
            velocityX: 0.2,
            velocityY: 0.0,
            hitRadius: 0.08,
            points: 100
        )
        engine.addDuck(duck)

        let outcome = engine.fire(at: NormalizedPoint(x: 0.52, y: 0.61))
        if case .hit(let id, let pts, _) = outcome {
            XCTAssertEqual(id, duck.id)
            XCTAssertEqual(pts, 100)
        } else {
            XCTFail("İsabet bekleniyordu")
        }

        XCTAssertEqual(engine.score, 100)
        XCTAssertEqual(engine.hits, 1)
        XCTAssertEqual(engine.ducks.first?.state, .falling)

        // Düşme fiziği ilerledikçe ördek aşağı düşüp sahneden çıkmalı
        for _ in 0..<40 {
            engine.update(deltaTime: 0.05)
        }
        XCTAssertFalse(engine.ducks.contains(where: { $0.id == duck.id }))
    }

    func testGameEngineMissTriggersOriginalMascotTaunt() {
        var engine = GameEngine()
        let duck = DuckEntity(
            position: NormalizedPoint(x: 0.2, y: 0.7),
            velocityX: 0.1,
            velocityY: 0.0
        )
        engine.addDuck(duck)

        let outcome = engine.fire(at: NormalizedPoint(x: 0.85, y: 0.85))
        if case .miss(_, let message) = outcome {
            XCTAssertFalse(message.isEmpty)
        } else {
            XCTFail("Iskalama bekleniyordu")
        }

        XCTAssertEqual(engine.misses, 1)
        XCTAssertTrue(engine.mascotTaunt.isVisible)

        // Süre dolunca maskot gizlenmeli
        for _ in 0..<40 {
            engine.update(deltaTime: 0.05)
        }
        XCTAssertFalse(engine.mascotTaunt.isVisible)
    }

    // MARK: - v0.2.0 Micro-Impulse, CSV Recording & 20-Trial Calibration Tests

    func testPinchFireDetectorTriggersOnRealisticMicroImpulse() {
        var detector = PinchFireDetector(config: .default)
        let s0 = MotionSample(
            timestamp: 30.0, pitch: 0, roll: 0, yaw: 0,
            rotationRate: .zero, userAcceleration: .zero
        )
        XCTAssertNil(detector.process(s0))

        // Gerçek Apple Watch Series 8 parmak birleştirme aralığında (~0.09G) darbe
        let pinch = MotionSample(
            timestamp: 30.01, pitch: 0, roll: 0, yaw: 0,
            rotationRate: Vector3(x: 0.25, y: 0.15, z: 0.10),
            userAcceleration: Vector3(x: 0.075, y: 0.045, z: 0.030)
        )
        let metrics = detector.processWithMetrics(pinch)
        XCTAssertNotNil(metrics.fireEvent)
        XCTAssertGreaterThanOrEqual(metrics.highPassMagnitudeG, 0.068)
    }

    func testPinchFireDetectorRejectsHighGyroLowRatioMovement() {
        var detector = PinchFireDetector(config: .default)
        let s0 = MotionSample(
            timestamp: 40.0, pitch: 0, roll: 0, yaw: 0,
            rotationRate: .zero, userAcceleration: .zero
        )
        _ = detector.process(s0)

        // Orta düzey ivme ama yüksek bilek dönüş hızı (nişan çevirme) -> oran düşük olduğu için reddedilmeli
        let aimTurn = MotionSample(
            timestamp: 40.01, pitch: 0, roll: 0, yaw: 0,
            rotationRate: Vector3(x: 1.8, y: 1.2, z: 0.5),
            userAcceleration: Vector3(x: 0.06, y: 0.03, z: 0.02)
        )
        XCTAssertNil(detector.process(aimTurn))
    }

    func testSensorDataRecorderExportsValidCSV() {
        var recorder = SensorDataRecorder(maxRecords: 100)
        recorder.start(at: 1000.0)
        recorder.append(
            timestamp: 1000.01,
            label: .pinchCalibration,
            trialIndex: 3,
            targetRateHz: 100,
            rawAccelerometer: Vector3(x: 0.1, y: -0.2, z: -0.98),
            userAcceleration: Vector3(x: 0.08, y: 0.02, z: 0.01),
            rawGyroscope: Vector3(x: 0.11, y: 0.22, z: 0.33),
            rotationRate: Vector3(x: 0.10, y: 0.20, z: 0.30),
            pitch: 0.12,
            roll: -0.05,
            yaw: 0.40,
            highPassMagnitudeG: 0.082,
            jerkG: 0.061,
            detectorFired: true
        )
        recorder.stop()

        let csv = recorder.exportCSV()
        let lines = csv.split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasPrefix("timestamp,elapsed_s,label,trial_index,target_hz,raw_acc_x"))
        XCTAssertTrue(lines[1].contains("pinch_calibration,3,100"))
        XCTAssertTrue(lines[1].hasSuffix(",1"))
    }

    func testTwentyTrialPinchCalibrationComputesSeparatedProfile() throws {
        var session = PinchCalibrationSession(targetPinchTrials: 20)
        session.startNormalWristPhase()

        // Normal bilek hareketleri: düşük darbe (~0.025 G)
        for i in 0..<40 {
            let amp = 0.015 + Double(i % 5) * 0.004
            session.ingest(
                metrics: PinchFireDetector.SampleMetrics(
                    highPassMagnitudeG: amp,
                    jerkG: amp * 0.5,
                    gyroMagnitudeRadPerSec: 1.2,
                    impulseToGyroRatio: 0.015,
                    fireEvent: nil
                )
            )
        }

        // 20 adet parmak birleştirme denemesi (~0.095 G)
        session.beginPinchTrialsPhase()
        for trial in 1...20 {
            let peak = 0.085 + Double(trial % 4) * 0.01
            session.ingest(
                metrics: PinchFireDetector.SampleMetrics(
                    highPassMagnitudeG: peak,
                    jerkG: peak * 0.7,
                    gyroMagnitudeRadPerSec: 0.3,
                    impulseToGyroRatio: 0.15,
                    fireEvent: nil
                )
            )
            let phase = session.commitCurrentPinchTrial()
            if trial < 20 {
                XCTAssertEqual(phase, .recordingPinchTrials(completed: trial, target: 20))
            } else if case .completed(let profile) = phase {
                XCTAssertEqual(profile.completedPinchTrials, 20)
                XCTAssertGreaterThan(profile.separationRatio, 2.0)
                XCTAssertGreaterThan(profile.recommendedConfig.impulseThresholdG, profile.normalWristP95ImpulseG)
                XCTAssertLessThan(profile.recommendedConfig.impulseThresholdG, profile.pinchP25ImpulseG)

                // Codec round-trip doğrulaması
                let encoded = try PacketCodec.encodeCalibrationProfile(profile)
                let decoded = try PacketCodec.decodeCalibrationProfile(from: encoded)
                XCTAssertEqual(decoded, profile)
            } else {
                XCTFail("20. denemede kalibrasyon tamamlanmalıydı")
            }
        }
    }

    // MARK: - v0.3.0 Eksen Ayrıştırma, Çok Örnekli Darbe, Titreşim Bastırma ve Otomatik Kalibrasyon Testleri

    func testAimProcessorRollCompensationPreventsDiagonalDrift() {
        var processor = AimProcessor(
            settings: AimSettings(sensitivity: 1.0, smoothing: 1.0, jitterDeadzone: 0.0)
        )
        let roll45 = Double.pi / 4.0
        let ref = MotionSample(
            timestamp: 1.0, pitch: 0.0, roll: roll45, yaw: 0.0,
            rotationRate: .zero, userAcceleration: .zero
        )
        _ = processor.process(ref)

        // Bilek 45° eğik tutulurken dünya ekseninde 45° çapraz görünen hareket
        // aslında bilek düzleminde saf yatay harekettir -> Y ekseni merkezde kalmalı!
        let d = 0.20
        let horizontalInTiltedWrist = MotionSample(
            timestamp: 1.016,
            pitch: d * sin(roll45),
            roll: roll45,
            yaw: d * cos(roll45),
            rotationRate: .zero,
            userAcceleration: .zero
        )
        let pt = processor.process(horizontalInTiltedWrist)
        XCTAssertLessThan(pt.x, 0.40, "Yatay eksende belirgin hareket bekleniyordu")
        XCTAssertEqual(pt.y, 0.5, accuracy: 0.005, "Dikey eksende çapraz kayma olmamalı")
    }

    func testAimProcessorQuaternionRelativeRotationSeparatesAxes() {
        var processor = AimProcessor(
            settings: AimSettings(sensitivity: 1.0, smoothing: 1.0, jitterDeadzone: 0.0, precisionCurve: 1.0)
        )
        // Kalibrasyon anında bilek X (namlu) etrafında 90° dik (silah tutuşu)
        let halfRoll = (Double.pi / 2.0) / 2.0
        let qRef = Quaternion(x: sin(halfRoll), y: 0, z: 0, w: cos(halfRoll))
        let ref = MotionSample(
            timestamp: 1.0, pitch: 0, roll: 0, yaw: 0,
            rotationRate: .zero, userAcceleration: .zero,
            quaternion: qRef
        )
        _ = processor.process(ref)

        // Dünya Z (yerçekimi ekseni) etrafında sağa -0.25 rad çevirme -> tam yatay sağa gitmeli!
        let halfYaw = -0.25 / 2.0
        let qWorldYaw = Quaternion(x: 0, y: 0, z: sin(halfYaw), w: cos(halfYaw))
        let qCur = qWorldYaw.multiplied(by: qRef).normalized()

        let moved = MotionSample(
            timestamp: 1.016, pitch: 0, roll: 0, yaw: 0,
            rotationRate: .zero, userAcceleration: .zero,
            quaternion: qCur
        )
        let pt = processor.process(moved)
        XCTAssertGreaterThan(pt.x, 0.70, "Silah tutuşunda sağa dönüş yatayda sağa gitmeli")
        XCTAssertEqual(pt.y, 0.5, accuracy: 0.005, "Silah tutuşunda dikey çapraz kayma olmamalı")

        // Namlu etrafında bileği çevirmek (roll) nişangâhı kaydırmamalı
        let halfBarrelTwist = 0.6 / 2.0
        let qTwist = Quaternion(x: sin(halfBarrelTwist), y: 0, z: 0, w: cos(halfBarrelTwist))
        let qTwisted = qRef.multiplied(by: qTwist).normalized()
        let twistedPt = processor.process(
            MotionSample(timestamp: 1.032, pitch: 0, roll: 0, yaw: 0, rotationRate: .zero, userAcceleration: .zero, quaternion: qTwisted)
        )
        XCTAssertEqual(twistedPt.x, 0.5, accuracy: 0.005)
        XCTAssertEqual(twistedPt.y, 0.5, accuracy: 0.005)
    }

    func testPinchFireDetectorCatchesMultiSampleRampImpulse() {
        var detector = PinchFireDetector(config: .default)
        let s0 = MotionSample(
            timestamp: 50.00, pitch: 0, roll: 0, yaw: 0,
            rotationRate: .zero, userAcceleration: .zero
        )
        XCTAssertNil(detector.process(s0))

        // 2 örneğe (20 ms) yayılan kademeli parmak darbesi (tek adımlık jerk küçük olsa bile pencere yükselişi yakalamalı)
        let ramp1 = MotionSample(
            timestamp: 50.01, pitch: 0, roll: 0, yaw: 0,
            rotationRate: Vector3(x: 0.1, y: 0.1, z: 0.05),
            userAcceleration: Vector3(x: 0.032, y: 0.015, z: 0.010)
        )
        XCTAssertNil(detector.process(ramp1))

        let ramp2 = MotionSample(
            timestamp: 50.02, pitch: 0, roll: 0, yaw: 0,
            rotationRate: Vector3(x: 0.12, y: 0.1, z: 0.05),
            userAcceleration: Vector3(x: 0.062, y: 0.028, z: 0.020)
        )
        XCTAssertNotNil(detector.process(ramp2))
    }

    func testHapticBlankingPreventsSelfRetriggerAndAllowsRapidFire() {
        var detector = PinchFireDetector(config: .default)
        _ = detector.process(
            MotionSample(timestamp: 60.00, pitch: 0, roll: 0, yaw: 0, rotationRate: .zero, userAcceleration: .zero)
        )

        // İlk parmak ateşi
        let firstFire = detector.process(
            MotionSample(
                timestamp: 60.01, pitch: 0, roll: 0, yaw: 0,
                rotationRate: Vector3(x: 0.1, y: 0.1, z: 0.1),
                userAcceleration: Vector3(x: 0.08, y: 0.04, z: 0.02)
            )
        )
        XCTAssertNotNil(firstFire)

        // Taptic Engine titreşimi tetiklendi
        detector.notifyHapticTriggered(at: 60.01)

        // Titreşim bastırma penceresi (0.14 sn) içinde gelen güçlü titreşim darbesi ateşlememeli
        let hapticEcho = detector.process(
            MotionSample(
                timestamp: 60.06, pitch: 0, roll: 0, yaw: 0,
                rotationRate: Vector3(x: 0.05, y: 0.05, z: 0.05),
                userAcceleration: Vector3(x: 0.25, y: 0.10, z: 0.10)
            )
        )
        XCTAssertNil(hapticEcho)

        // Sinyal tabana dönüp re-arm olsun (0.18 sn)
        _ = detector.process(
            MotionSample(timestamp: 60.18, pitch: 0, roll: 0, yaw: 0, rotationRate: .zero, userAcceleration: .zero)
        )

        // 0.25 sn sonra hızlı ardışık ikinci parmak ateşi başarıyla algılanmalı!
        let secondFire = detector.process(
            MotionSample(
                timestamp: 60.26, pitch: 0, roll: 0, yaw: 0,
                rotationRate: Vector3(x: 0.1, y: 0.1, z: 0.1),
                userAcceleration: Vector3(x: 0.085, y: 0.04, z: 0.02)
            )
        )
        XCTAssertNotNil(secondFire)
    }

    func testAutomaticTwentyTrialCalibrationCompletesAndTracksMissedTrials() {
        var session = PinchCalibrationSession(targetPinchTrials: 20)
        session.startNormalWristPhase()

        for _ in 0..<25 {
            _ = session.processAutomaticSample(
                metrics: PinchFireDetector.SampleMetrics(
                    highPassMagnitudeG: 0.018,
                    jerkG: 0.008,
                    gyroMagnitudeRadPerSec: 0.9,
                    impulseToGyroRatio: 0.015,
                    fireEvent: nil
                ),
                at: 100.0
            )
        }

        var t = 105.0
        session.beginPinchTrialsPhase(at: t)
        var detectedEvents = 0
        var missedEvents = 0
        var completedProfile: PinchCalibrationProfile?

        for i in 1...20 {
            t += 0.80 // Dinlenme süresini geç
            if i % 5 == 0 {
                // Her 5. denemede algılanamayan çok zayıf hareket -> zaman aşımıyla yine de kaydedilmeli
                _ = session.processAutomaticSample(
                    metrics: PinchFireDetector.SampleMetrics(
                        highPassMagnitudeG: 0.015,
                        jerkG: 0.005,
                        gyroMagnitudeRadPerSec: 0.2,
                        impulseToGyroRatio: 0.02,
                        fireEvent: nil
                    ),
                    at: t
                )
                t += 2.7
                let ev = session.processAutomaticSample(
                    metrics: PinchFireDetector.SampleMetrics(
                        highPassMagnitudeG: 0.014,
                        jerkG: 0.004,
                        gyroMagnitudeRadPerSec: 0.2,
                        impulseToGyroRatio: 0.02,
                        fireEvent: nil
                    ),
                    at: t
                )
                switch ev {
                case .trialRecordedAsMissed:
                    missedEvents += 1
                case .completed(let profile):
                    completedProfile = profile
                default:
                    XCTFail("Zaman aşımı veya tamamlanma bekleniyordu: \(ev)")
                }
            } else {
                let ev = session.processAutomaticSample(
                    metrics: PinchFireDetector.SampleMetrics(
                        highPassMagnitudeG: 0.09,
                        jerkG: 0.06,
                        gyroMagnitudeRadPerSec: 0.25,
                        impulseToGyroRatio: 0.15,
                        fireEvent: nil
                    ),
                    at: t
                )
                switch ev {
                case .trialAutoDetected:
                    detectedEvents += 1
                case .completed(let profile):
                    completedProfile = profile
                default:
                    XCTFail("Otomatik algılama veya tamamlanma bekleniyordu: \(ev)")
                }
            }
        }

        XCTAssertNotNil(completedProfile)
        XCTAssertEqual(completedProfile?.completedPinchTrials, 20)
        XCTAssertEqual(completedProfile?.autoDetectedCount, 16)
        XCTAssertEqual(completedProfile?.missedCount, 4)
        XCTAssertEqual(detectedEvents, 16)
        XCTAssertEqual(missedEvents, 3) // 20. deneme .completed döndürür
    }

    // MARK: - v0.4.0 Hızlı Ateşleme (4–5 atış/sn), Ayrı Hassasiyet, Hedef Yardımı ve İkili Paket Testleri

    func testRapidFireDetectsFivePinchesPerSecondWithHapticsEnabled() {
        var detector = PinchFireDetector(config: .default)
        _ = detector.process(
            MotionSample(timestamp: 100.00, pitch: 0, roll: 0, yaw: 0, rotationRate: .zero, userAcceleration: .zero)
        )

        var firedCount = 0
        var t = 100.02

        // 1 saniye içinde her 200 ms'de bir 5 seri parmak birleştirme + her atışta titreşim bastırma
        for _ in 0..<5 {
            // Parmak darbesi
            if detector.process(
                MotionSample(
                    timestamp: t, pitch: 0, roll: 0, yaw: 0,
                    rotationRate: Vector3(x: 0.12, y: 0.08, z: 0.05),
                    userAcceleration: Vector3(x: 0.085, y: 0.035, z: 0.02)
                )
            ) != nil {
                firedCount += 1
                detector.notifyHapticTriggered(at: t)
            }

            // 40 ms sonra gelen Taptic Engine titreşim yankısı ateşlememeli
            let hapticEcho = detector.process(
                MotionSample(
                    timestamp: t + 0.04, pitch: 0, roll: 0, yaw: 0,
                    rotationRate: Vector3(x: 0.04, y: 0.04, z: 0.04),
                    userAcceleration: Vector3(x: 0.22, y: 0.08, z: 0.06)
                )
            )
            XCTAssertNil(hapticEcho, "Titreşim yankısı yanlış ateşleme yapmamalı")

            // 110 ms sonra tabana dönüş
            _ = detector.process(
                MotionSample(
                    timestamp: t + 0.11, pitch: 0, roll: 0, yaw: 0,
                    rotationRate: .zero, userAcceleration: .zero
                )
            )

            t += 0.20 // 5 Hz seri ateşleme (200 ms aralık)
        }

        XCTAssertEqual(firedCount, 5, "Saniyede 5 ardışık parmak hareketi eksiksiz algılanmalı")
    }

    func testSeparateHorizontalAndVerticalSensitivityWithPrecisionCurve() {
        var processor = AimProcessor(
            settings: AimSettings(
                horizontalSensitivity: 2.0,
                verticalSensitivity: 0.8,
                smoothing: 1.0,
                jitterDeadzone: 0.0,
                precisionCurve: 1.35
            )
        )
        let ref = MotionSample(
            timestamp: 1.0, pitch: 0, roll: 0, yaw: 0,
            rotationRate: .zero, userAcceleration: .zero
        )
        _ = processor.process(ref)

        // Eşit yatay ve dikey açısal hareket (0.15 rad) -> yatay çok daha fazla hareket etmeli
        let moved = MotionSample(
            timestamp: 1.016, pitch: 0.15, roll: 0, yaw: -0.15,
            rotationRate: .zero, userAcceleration: .zero
        )
        let pt = processor.process(moved)
        let deltaX = pt.x - 0.5
        let deltaY = pt.y - 0.5
        XCTAssertGreaterThan(deltaX, deltaY * 1.8)
    }

    func testGameEngineAimAssistPullsGentlyWhenEnabled() {
        var engine = GameEngine()
        let duck = DuckEntity(
            position: NormalizedPoint(x: 0.55, y: 0.65),
            velocityX: 0.1,
            velocityY: 0.0
        )
        engine.addDuck(duck)

        let rawAim = NormalizedPoint(x: 0.50, y: 0.62)

        let disabled = engine.assistedAim(for: rawAim, enabled: false, strength: 0.4)
        XCTAssertEqual(disabled.point, rawAim)
        XCTAssertNil(disabled.lockedDuckID)

        let enabled = engine.assistedAim(for: rawAim, enabled: true, strength: 0.4)
        XCTAssertEqual(enabled.lockedDuckID, duck.id)
        XCTAssertGreaterThan(enabled.point.x, rawAim.x)
        XCTAssertLessThan(enabled.point.x, duck.position.x)
        XCTAssertGreaterThan(enabled.point.y, rawAim.y)
    }

    func testBinaryMotionPacketCodecCompactSizeAndRoundTrip() throws {
        let motion = WatchPacket(
            kind: .motion,
            sequence: 1234,
            sentTimestamp: 1700000123.456,
            sensorFrequencyHz: 99.5,
            sensorProcessingMs: 0.18,
            aimPoint: NormalizedPoint(x: 0.6125, y: 0.4375),
            gyro: Vector3(x: 0.25, y: -0.5, z: 0.125)
        )
        let data = try PacketCodec.encode(motion)
        XCTAssertEqual(data.count, 41, "İkili hareket paketi 41 bayt olmalı")

        let decoded = try PacketCodec.decodePacket(from: data)
        XCTAssertEqual(decoded.kind, .motion)
        XCTAssertEqual(decoded.sequence, 1234)
        XCTAssertEqual(decoded.sentTimestamp, 1700000123.456, accuracy: 0.0001)
        XCTAssertEqual(decoded.sensorFrequencyHz, 99.5, accuracy: 0.01)
        XCTAssertEqual(decoded.sensorProcessingMs ?? 0, 0.18, accuracy: 0.001)
        XCTAssertEqual(decoded.aimPoint?.x ?? 0, 0.6125, accuracy: 0.0001)
        XCTAssertEqual(decoded.aimPoint?.y ?? 0, 0.4375, accuracy: 0.0001)
        XCTAssertEqual(decoded.gyro?.y ?? 0, -0.5, accuracy: 0.0001)
    }

    func testTelemetryPerformanceMetricsAndSlidingWindow() {
        var tracker = TelemetryTracker(maxPacketAgeSeconds: 0.25)
        tracker.recordStartup(durationMs: 145.0, fromAtlas: true, buildConfiguration: "Release (-O)")
        tracker.recordFPS(59.8, frameTimeMs: 16.7, worstFrameTimeMs: 18.2)
        tracker.recordSystemMetrics(cpuPercent: 18.5, memoryMB: 42.3)

        // 120 adet paketle O(1) kayan pencerenin doğru sıklık hesapladığını doğrula
        var t = 1000.0
        for seq in UInt64(1)...120 {
            let pkt = WatchPacket(
                kind: .motion,
                sequence: seq,
                sentTimestamp: t,
                sensorFrequencyHz: 100.0,
                sensorProcessingMs: 0.12,
                aimPoint: .center
            )
            XCTAssertTrue(tracker.recordIncomingPacket(pkt, receivedAt: t + 0.01))
            t += 1.0 / 60.0
        }

        let snap = tracker.snapshot
        XCTAssertEqual(snap.startupDurationMs, 145.0, accuracy: 0.01)
        XCTAssertTrue(snap.assetsLoadedFromAtlas)
        XCTAssertEqual(snap.buildConfiguration, "Release (-O)")
        XCTAssertEqual(snap.fps, 59.8, accuracy: 0.01)
        XCTAssertEqual(snap.frameTimeMs, 16.7, accuracy: 0.01)
        XCTAssertEqual(snap.worstFrameTimeMs, 18.2, accuracy: 0.01)
        XCTAssertEqual(snap.cpuUsagePercent, 18.5, accuracy: 0.01)
        XCTAssertEqual(snap.memoryUsageMB, 42.3, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(snap.transmissionFrequencyHz, 58.0)
        XCTAssertLessThanOrEqual(snap.transmissionFrequencyHz, 62.0)
    }
}
