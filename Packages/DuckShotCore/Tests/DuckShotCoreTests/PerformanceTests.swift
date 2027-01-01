import XCTest
import DuckShotCore

final class PerformanceTests: XCTestCase {
    func testReportedDeviceIntervalsAndRounding() throws {
        var meter = FrameMeter()
        XCTAssertNil(meter.record(at: 0))
        XCTAssertNil(meter.record(at: 0.4172))
        XCTAssertNil(meter.record(at: 0.8344))
        let frames = try XCTUnwrap(meter.record(at: 1.2516))
        XCTAssertEqual(frames.intervals, 3)
        XCTAssertEqual(frames.fps, 1000 / 417.2, accuracy: 0.0001)
        XCTAssertEqual(frames.fps.rounded(), 2)
        XCTAssertEqual(frames.meanFrameMs, 417.2, accuracy: 0.001)
        XCTAssertEqual(frames.worstFrameMs, 417.2, accuracy: 0.001)
    }

    func testWeightedFramesAndMinimumIncludeLongStallButExcludePause() throws {
        var meter = FrameMeter()
        for index in 0..<60 { XCTAssertNil(meter.record(at: Double(index) / 60)) }
        let normal = try XCTUnwrap(meter.record(at: 1))
        XCTAssertEqual(normal.fps, 60, accuracy: 0.0001)
        let stall = try XCTUnwrap(meter.record(at: 21))
        XCTAssertEqual(stall.fps, 0.05)
        XCTAssertEqual(stall.worstFrameMs, 20000)
        meter.resetWindow()
        XCTAssertNil(meter.record(at: 100))
        XCTAssertNil(meter.record(at: 100.1))

        var tracker = TelemetryTracker()
        tracker.recordFrames(normal)
        tracker.recordFrames(stall)
        let snap = tracker.snapshot
        XCTAssertEqual(snap.measuredIntervals, 61)
        XCTAssertEqual(snap.averageFPS, 61.0 / 21, accuracy: 0.0001)
        XCTAssertEqual(snap.minimumFPS, 0.05)
        XCTAssertEqual(snap.longestFrameMs, 20000)
        XCTAssertEqual(snap.averageFrameMs, 21000.0 / 61, accuracy: 0.001)
        let encoded = try JSONEncoder().encode(snap)
        XCTAssertEqual(try JSONDecoder().decode(DiagnosticsSnapshot.self, from: encoded), snap)
        tracker.resetCounters()
        XCTAssertEqual(tracker.snapshot.minimumFPS, 0)
        XCTAssertEqual(tracker.snapshot.measuredIntervals, 0)
    }

    func testVariableIntervalsAndClockDiscontinuity() throws {
        var meter = FrameMeter()
        for t in [1, 1.5, 1.5, 0, 0.25, 0.375, .nan] { XCTAssertNil(meter.record(at: t)) }
        let frames = try XCTUnwrap(meter.record(at: 1))
        XCTAssertEqual(frames.intervals, 3)
        XCTAssertEqual(frames.fps, 3)
        XCTAssertEqual(frames.worstFrameMs, 625)
        XCTAssertEqual(frames.frameTimesMs, [250, 125, 625])
        XCTAssertEqual(frames.meanFrameMs, 1000 / 3.0, accuracy: 0.00001)
    }

    func testRawFrameSamplesAreBoundedWithoutClippingTheSummary() throws {
        var meter = FrameMeter()
        for i in 0..<256 { XCTAssertNil(meter.record(at: Double(i) / 256)) }
        let frames = try XCTUnwrap(meter.record(at: 1))
        XCTAssertEqual(frames.intervals, 256)
        XCTAssertEqual(frames.frameTimesMs.count, 128)
        XCTAssertEqual(frames.fps, 256)
        let encoded = try JSONEncoder().encode(frames)
        XCTAssertEqual(try JSONDecoder().decode(FrameMetrics.self, from: encoded), frames)
    }

    func testIndependentOptionsAndNextLaunchSettings() throws {
        let switches: [(String, WritableKeyPath<PerformanceOptions, Bool>)] = [
            ("Watch", \.watch), ("Sensors", \.sensors), ("Graphics", \.graphics), ("Effects", \.effects),
            ("UI", \.ui), ("Haptics", \.haptics), ("Diagnostics", \.diagnostics)
        ]
        let defaults = PerformanceOptions()
        XCTAssertTrue(defaults.disabledNames.isEmpty)
        for mask in 0..<128 {
            var expected = defaults
            var arguments = ["DuckShot", "-OtherFlag"]
            for (i, item) in switches.enumerated() where mask & (1 << i) != 0 {
                expected[keyPath: item.1] = false
                arguments.append("-DSDisable" + item.0)
            }
            XCTAssertEqual(defaults.applying(arguments), expected)
        }

        let suite = UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        var saved = defaults
        saved.ui = false
        saved.save(in: preferences)
        let next = PerformanceOptions.saved(in: preferences)
        XCTAssertEqual(saved, next)
        XCTAssertFalse(next.applying(["-DSDisableSensors"]).sensors)
        XCTAssertTrue(PerformanceOptions.saved(in: preferences).sensors)
    }

    func testSendAndReceiveRatesExpireIndependentlyAndCountRejectedPackets() {
        var tracker = TelemetryTracker()
        tracker.recordWatchReport(sendHz: 9, options: PerformanceOptions(), at: 1)
        let p = WatchPacket(kind: .motion, sequence: 1, sentTimestamp: 500, sensorFrequencyHz: 100)
        XCTAssertTrue(tracker.recordIncomingPacket(p, receivedAt: 500.1, monotonicTime: 1.1))
        XCTAssertFalse(tracker.recordIncomingPacket(p, receivedAt: 500.2, monotonicTime: 1.2))
        XCTAssertEqual(tracker.snapshot.watchSendHz, 9)
        XCTAssertEqual(tracker.snapshot.transmissionFrequencyHz, 2)
        tracker.refreshRates(at: 2.25)
        XCTAssertEqual(tracker.snapshot.transmissionFrequencyHz, 0)
        XCTAssertEqual(tracker.snapshot.sensorFrequencyHz, 0)
        XCTAssertEqual(tracker.snapshot.watchSendHz, 9)
        tracker.refreshRates(at: 4)
        XCTAssertNil(tracker.snapshot.watchSendHz)
        XCTAssertNil(tracker.snapshot.watchOptions)
        var meter = FrequencyMeter()
        for i in 0...100 { _ = meter.recordSample(at: Double(i) / 100) }
        XCTAssertEqual(meter.frequency(at: 1), 100)
    }

    func testClockSkewAndLatencyRecoveryDoNotFreezeAim() {
        var tracker = TelemetryTracker()
        for index in 0..<500 {
            let time = Double(index) / 100
            let packet = WatchPacket(kind: .motion, sequence: UInt64(index), sentTimestamp: 1000 + time)
            XCTAssertTrue(tracker.recordIncomingPacket(packet, receivedAt: 1000.267 + time, monotonicTime: 500 + time))
        }
        var delayed = WatchPacket(kind: .motion, sequence: 500, sentTimestamp: 1005)
        XCTAssertFalse(tracker.recordIncomingPacket(delayed, receivedAt: 1005.6, monotonicTime: 505.4))
        delayed.sequence += 1
        delayed.sentTimestamp += 1
        XCTAssertTrue(tracker.recordIncomingPacket(delayed, receivedAt: 1006.6, monotonicTime: 506.4))
        tracker.recordRoundTripLatency(rttSeconds: 0.334)
        tracker.setConnectionStatus(.reconnecting)
        tracker.recordRoundTripLatency(rttSeconds: 0.020)
        XCTAssertEqual(tracker.snapshot.averageLatencyMs, 10)
    }

    func testValidationStillProtectsInputWithDiagnosticsOffAndAcrossRestarts() {
        var tracker = TelemetryTracker()
        let p = WatchPacket(kind: .motion, sequence: 9, sentTimestamp: 100, sensorFrequencyHz: 100)
        XCTAssertTrue(tracker.recordIncomingPacket(p, receivedAt: 100.01, diagnostics: false))
        XCTAssertFalse(tracker.recordIncomingPacket(p, receivedAt: 100.02, diagnostics: false))
        var late = p
        late.sequence = 10
        XCTAssertFalse(tracker.recordIncomingPacket(late, receivedAt: 120, diagnostics: false))
        XCTAssertEqual(tracker.snapshot, .empty)
        var restarted = p
        restarted.sequence = 1
        restarted.sentTimestamp = 120
        XCTAssertTrue(tracker.recordIncomingPacket(restarted, receivedAt: 120.1))
        tracker.setConnectionStatus(.disconnected)
        XCTAssertTrue(tracker.recordIncomingPacket(restarted, receivedAt: 120.2))
        let fire = WatchPacket(kind: .fire, sequence: 0, sentTimestamp: 80)
        XCTAssertTrue(tracker.recordIncomingPacket(fire, receivedAt: 120))
    }
}
