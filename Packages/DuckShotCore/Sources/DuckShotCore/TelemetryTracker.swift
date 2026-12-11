import Foundation

/// Sensör frekansı, aktarım frekansı, gecikme (ms), sıra numarasıyla eski paket eleme
/// ve kullanıcı işaretlemeli yanlış ateşleme sayacını takip eder.
public struct TelemetryTracker: Sendable {
    /// Paket gecikmesi için maksimum kabul edilebilir yaş (saniye).
    public var maxPacketAgeSeconds: Double

    private var receivedTimestamps: [Double] = []
    private var latencySamplesMs: [Double] = []
    private var lastAcceptedMotionSequence: UInt64 = 0

    public private(set) var snapshot: DiagnosticsSnapshot = .empty

    public init(maxPacketAgeSeconds: Double = 0.25) {
        self.maxPacketAgeSeconds = maxPacketAgeSeconds
    }

    public mutating func setConnectionStatus(_ status: ConnectionStatus) {
        snapshot.connectionStatus = status
    }

    /// Hareket paketini doğrular. Eski sıra numaralı veya zaman aşımına uğramış
    /// hareket paketlerini reddederek kuyruk birikmesinin etkisini sıfırlar.
    public mutating func recordIncomingPacket(_ packet: WatchPacket, receivedAt now: Double) -> Bool {
        // Aktarım frekansı penceresi (son 1.0 saniye).
        receivedTimestamps.append(now)
        let cutoff = now - 1.0
        receivedTimestamps.removeAll { $0 < cutoff }
        snapshot.transmissionFrequencyHz = Double(receivedTimestamps.count)

        if packet.sensorFrequencyHz > 0 {
            snapshot.sensorFrequencyHz = packet.sensorFrequencyHz
        }
        if let procMs = packet.sensorProcessingMs {
            snapshot.sensorProcessingMs = procMs
        }
        if let gyro = packet.gyro {
            snapshot.latestGyro = gyro
        }

        switch packet.kind {
        case .motion:
            // Eski sıra numaralı paketleri at.
            if packet.sequence <= lastAcceptedMotionSequence && lastAcceptedMotionSequence != 0 {
                snapshot.droppedStalePackets += 1
                return false
            }
            // Saat farkı çok büyük değilse (aynı epoch), 250 ms'den eski hareket paketlerini at.
            let age = now - packet.sentTimestamp
            if age > maxPacketAgeSeconds && age < 10.0 {
                snapshot.droppedStalePackets += 1
                return false
            }
            lastAcceptedMotionSequence = packet.sequence
            return true

        case .fire:
            if let event = packet.fireEvent {
                recordFireEvent(event)
            }
            return true

        case .calibrate, .ping:
            return true
        }
    }

    /// Gidiş-dönüş (RTT) ölçümünden tek yönlü tahmini gecikmeyi (ms) kaydeder.
    public mutating func recordRoundTripLatency(rttSeconds: Double) {
        let oneWayMs = max(0.0, (rttSeconds * 1000.0) / 2.0)
        snapshot.latencyMs = oneWayMs
        latencySamplesMs.append(oneWayMs)
        if latencySamplesMs.count > 20 {
            latencySamplesMs.removeFirst(latencySamplesMs.count - 20)
        }
        let sum = latencySamplesMs.reduce(0, +)
        snapshot.averageLatencyMs = sum / Double(latencySamplesMs.count)
    }

    /// Ateş olayını tanılama kaydına işler.
    public mutating func recordFireEvent(_ event: FireEvent) {
        snapshot.lastFireEvent = event
        snapshot.totalFireCount += 1
    }

    /// SpriteKit oyun sahnesinden ölçülen canlı FPS değerini kaydeder.
    public mutating func recordFPS(_ fps: Double) {
        snapshot.fps = max(0, fps)
    }

    /// Kullanıcının "Yanlış Ateşleme" olarak işaretlediği olayı artırır.
    public mutating func markFalseFire() {
        snapshot.falseFireCount += 1
    }

    /// Yanlış ateşleme ve düşürülen paket sayaçlarını sıfırlar.
    public mutating func resetCounters() {
        snapshot.falseFireCount = 0
        snapshot.totalFireCount = 0
        snapshot.droppedStalePackets = 0
        snapshot.lastFireEvent = nil
        latencySamplesMs.removeAll()
        snapshot.latencyMs = 0
        snapshot.averageLatencyMs = 0
    }
}

/// Watch üzerinde 60 Hz sensör örnekleme frekansını hafifçe ölçen kayan pencere sayacı.
public struct FrequencyMeter: Sendable {
    private var timestamps: [Double] = []
    private let windowSeconds: Double

    public init(windowSeconds: Double = 1.0) {
        self.windowSeconds = windowSeconds
    }

    @discardableResult
    public mutating func recordSample(at timestamp: Double) -> Double {
        timestamps.append(timestamp)
        let cutoff = timestamp - windowSeconds
        while let first = timestamps.first, first < cutoff {
            timestamps.removeFirst()
        }
        return Double(timestamps.count) / windowSeconds
    }

    public mutating func reset() {
        timestamps.removeAll()
    }
}
