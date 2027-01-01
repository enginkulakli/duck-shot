import XCTest
import DuckShotCore

final class MotionOutboxTests: XCTestCase {
    private func motion(_ time: Double) -> WatchPacket {
        WatchPacket(kind: .motion, sequence: 0, sentTimestamp: time)
    }

    func testBusyQueueAndDelayedReplyCoalesceToNewestSample() {
        var box = MotionOutbox()
        for i in 0...100 {
            let t = Double(i) / 100
            XCTAssertEqual(box.offer(motion(t), at: t), i == 0)
        }
        XCTAssertEqual(box.take(sequence: 1, at: 1)?.sentTimestamp, 1)
        XCTAssertNil(box.take(sequence: 2, at: 1))
        for i in 101...130 {
            let t = Double(i) / 100
            XCTAssertFalse(box.offer(motion(t), at: t))
        }
        XCTAssertEqual(box.finish(sequence: 1, at: 1.31), .sendLatest)
        let next = box.take(sequence: 2, at: 1.31)
        XCTAssertEqual(next?.sentTimestamp, 1.30)
        XCTAssertEqual(next?.sequence, 2)
    }

    func testTimeoutAndReconnectRejectOldCompletions() {
        var box = MotionOutbox()
        XCTAssertTrue(box.offer(motion(0), at: 0))
        _ = box.take(sequence: 1, at: 0)
        XCTAssertFalse(box.offer(motion(0.5), at: 0.5))
        XCTAssertTrue(box.offer(motion(0.76), at: 0.76))
        XCTAssertEqual(box.take(sequence: 2, at: 0.76)?.sentTimestamp, 0.76)
        XCTAssertFalse(box.offer(motion(0.8), at: 0.8))
        XCTAssertEqual(box.finish(sequence: 1, at: 0.81), .stale)
        XCTAssertFalse(box.offer(motion(0.9), at: 0.9))
        box.reset()
        XCTAssertTrue(box.offer(motion(1), at: 1))
        XCTAssertEqual(box.take(sequence: 3, at: 1)?.sentTimestamp, 1)
        XCTAssertEqual(box.finish(sequence: 2, at: 1.01), .stale)
        XCTAssertEqual(box.finish(sequence: 3, at: 1.02), .idle)
    }

    func testFastAcknowledgementsKeepSixtyHertzCeiling() {
        var box = MotionOutbox()
        XCTAssertTrue(box.offer(motion(0), at: 0))
        _ = box.take(sequence: 1, at: 0)
        XCTAssertFalse(box.offer(motion(0.005), at: 0.005))
        XCTAssertEqual(box.finish(sequence: 1, at: 0.01), .idle)
        XCTAssertFalse(box.offer(motion(0.015), at: 0.015))
        XCTAssertTrue(box.offer(motion(0.02), at: 0.02))
        XCTAssertEqual(box.take(sequence: 2, at: 0.02)?.sentTimestamp, 0.02)
    }
}
