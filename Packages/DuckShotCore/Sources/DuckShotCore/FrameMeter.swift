/// Birbirini izleyen SpriteKit update çağrılarının tamamlanmış ölçüm penceresi.
public struct FrameMetrics: Codable, Equatable, Sendable {
    public let intervals: Int
    public let durationSeconds: Double
    public let fps: Double
    public let meanFrameMs: Double
    public let worstFrameMs: Double
    /// JSON'da tekil sıçramalarla sürekli yavaşlamayı ayırmak için kronolojik aralıklar.
    public let frameTimesMs: [Double]
}

public struct FrameMeter: Sendable {
    private var previous: Double?
    private var elapsed = 0.0
    private var count = 0
    private var worst = 0.0
    private var times: [Double] = []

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
        if times.isEmpty { times.reserveCapacity(64) }
        // 60 Hz hedefi için yeterli, anormal zaman damgalarında da sabit bir üst sınır.
        if times.count < 128 { times.append(delta * 1000) }
        guard elapsed >= 1 else { return nil }
        let result = FrameMetrics(
            intervals: count, durationSeconds: elapsed, fps: Double(count) / elapsed,
            meanFrameMs: elapsed * 1000 / Double(count), worstFrameMs: worst * 1000,
            frameTimesMs: times
        )
        resetWindow()
        return result
    }
}
