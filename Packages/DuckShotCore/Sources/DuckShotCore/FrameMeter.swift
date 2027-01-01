/// Birbirini izleyen SpriteKit update çağrılarının tamamlanmış ölçüm penceresi.
public struct FrameMetrics: Codable, Equatable, Sendable {
    public let intervals: Int
    public let durationSeconds: Double
    public let fps: Double
    public let meanFrameMs: Double
    public let worstFrameMs: Double
}

public struct FrameMeter: Sendable {
    private var previous: Double?
    private var elapsed = 0.0
    private var count = 0
    private var worst = 0.0

    public init() {}

    /// Arka planda geçen süre, duraklama ve sahne yüklemesi FPS'ye katılmaz.
    public mutating func resetWindow() {
        self = Self()
    }

    public mutating func record(at timestamp: Double) -> FrameMetrics? {
        guard timestamp.isFinite else { return nil }
        defer { previous = timestamp }
        guard let previous, timestamp > previous else {
            resetWindow()
            return nil
        }
        let delta = timestamp - previous
        elapsed += delta
        count += 1
        worst = max(worst, delta)
        guard elapsed >= 1 else { return nil }
        let result = FrameMetrics(
            intervals: count, durationSeconds: elapsed, fps: Double(count) / elapsed,
            meanFrameMs: elapsed * 1000 / Double(count), worstFrameMs: worst * 1000
        )
        resetWindow()
        return result
    }
}
