import Foundation

/// Sensör frekansı, aktarım frekansı, gecikme (ms), sıra numarasıyla eski paket eleme,
/// performans metrikleri (FPS, kare süresi, açılış süresi, CPU, bellek) ve
/// kullanıcı işaretlemeli yanlış ateşleme sayacını takip eder.
public struct TelemetryTracker: Sendable {
    /// Paket gecikmesi için maksimum kabul edilebilir yaş (saniye).
    public var maxPacketAgeSeconds: Double

    private var receivedTimestamps: [Double] = []
    private var receivedHeadIndex: Int = 0
    private var latencySamplesMs: [Double] = []
    private var lastAcceptedMotionSequence: UInt64 = 0

    public private(set) var snapshot: DiagnosticsSnapshot = .empty

    public init(maxPacketAgeSeconds: Double = 0.25) {
        self.maxPacketAgeSeconds = maxPacketAgeSeconds
        self.receivedTimestamps.reserveCapacity(128)
    }

    public mutating func setConnectionStatus(_ status: ConnectionStatus) {
        snapshot.connectionStatus = status
    }

    /// Hareket paketini doğrular. Eski sıra numaralı veya zaman aşımına uğramış
    /// hareket paketlerini reddederek kuyruk birikmesinin etkisini sıfırlar.
    public mutating func recordIncomingPacket(_ packet: WatchPacket, receivedAt now: Double) -> Bool {
        // O(1) amortize kayan pencere (sürekli dizi kaydırma / heap kopyalama yapmaz).
        receivedTimestamps.append(now)
        let cutoff = now - 1.0
        while receivedHeadIndex < receivedTimestamps.count && receivedTimestamps[receivedHeadIndex] < cutoff {
            receivedHeadIndex += 1
        }
        if receivedHeadIndex > 64 && receivedHeadIndex * 2 >= receivedTimestamps.count {
            receivedTimestamps.removeFirst(receivedHeadIndex)
            receivedHeadIndex = 0
        }
        snapshot.transmissionFrequencyHz = Double(receivedTimestamps.count - receivedHeadIndex)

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
            if packet.sequence <= lastAcceptedMotionSequence && lastAcceptedMotionSequence != 0 {
                snapshot.droppedStalePackets += 1
                return false
            }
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

    /// SpriteKit oyun sahnesinden ölçülen canlı FPS ve kare sürelerini (ms) kaydeder.
    public mutating func recordFPS(_ fps: Double, frameTimeMs: Double = 0, worstFrameTimeMs: Double = 0) {
        snapshot.fps = max(0, fps)
        if frameTimeMs > 0 {
            snapshot.frameTimeMs = frameTimeMs
        }
        if worstFrameTimeMs > 0 {
            snapshot.worstFrameTimeMs = worstFrameTimeMs
        }
    }

    /// Uygulama açılış süresi, doku atlası ve derleme konfigürasyonunu kaydeder.
    public mutating func recordStartup(
        durationMs: Double,
        fromAtlas: Bool,
        buildConfiguration: String
    ) {
        snapshot.startupDurationMs = max(0, durationMs)
        snapshot.assetsLoadedFromAtlas = fromAtlas
        snapshot.buildConfiguration = buildConfiguration
    }

    /// Canlı CPU (%) ve bellek (MB) kullanımını kaydeder.
    public mutating func recordSystemMetrics(cpuPercent: Double, memoryMB: Double) {
        snapshot.cpuUsagePercent = max(0, cpuPercent)
        snapshot.memoryUsageMB = max(0, memoryMB)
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
        snapshot.worstFrameTimeMs = 0
    }
}

/// Watch üzerinde sensör örnekleme frekansını O(1) amortize maliyetle ölçen kayan pencere sayacı.
public struct FrequencyMeter: Sendable {
    private var timestamps: [Double] = []
    private var headIndex: Int = 0
    private let windowSeconds: Double

    public init(windowSeconds: Double = 1.0) {
        self.windowSeconds = windowSeconds
        self.timestamps.reserveCapacity(128)
    }

    @discardableResult
    public mutating func recordSample(at timestamp: Double) -> Double {
        timestamps.append(timestamp)
        let cutoff = timestamp - windowSeconds
        while headIndex < timestamps.count && timestamps[headIndex] < cutoff {
            headIndex += 1
        }
        if headIndex > 64 && headIndex * 2 >= timestamps.count {
            timestamps.removeFirst(headIndex)
            headIndex = 0
        }
        return Double(timestamps.count - headIndex) / windowSeconds
    }

    public mutating func reset() {
        timestamps.removeAll(keepingCapacity: true)
        headIndex = 0
    }
}
