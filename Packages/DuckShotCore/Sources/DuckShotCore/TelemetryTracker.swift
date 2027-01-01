import Foundation

/// Sensör frekansı, aktarım frekansı, gecikme (ms), sıra numarasıyla eski paket eleme,
/// performans metrikleri (FPS, kare süresi, açılış süresi, CPU, bellek) ve
/// kullanıcı işaretlemeli yanlış ateşleme sayacını takip eder.
public struct TelemetryTracker: Sendable {
    /// Bağlantıda gözlenen taban gecikmesine ek olarak kabul edilen süre (saniye).
    public var maxPacketAgeSeconds: Double

    private var receiveMeter = FrequencyMeter()
    private var lastWatchReport: Double?
    private var latencySamplesMs: [Double] = []
    private var lastMotion: (sequence: UInt64, sent: Double)?
    private var transitFloor: Double?
    private var excessDelayStart: Double?

    public private(set) var snapshot: DiagnosticsSnapshot = .empty

    public init(maxPacketAgeSeconds: Double = 0.25) {
        self.maxPacketAgeSeconds = maxPacketAgeSeconds
    }

    public mutating func setConnectionStatus(_ status: ConnectionStatus) {
        snapshot.connectionStatus = status
        if status != .connected {
            lastMotion = nil
            transitFloor = nil
            excessDelayStart = nil
            latencySamplesMs.removeAll(keepingCapacity: true)
            snapshot.averageLatencyMs = 0
            lastWatchReport = nil
            receiveMeter.reset()
            snapshot.watchSendHz = nil
            snapshot.watchOptions = nil
            snapshot.transmissionFrequencyHz = 0
            snapshot.sensorFrequencyHz = 0
            snapshot.latencyMs = 0
        }
    }

    public mutating func recordWatchReport(sendHz: Double, options: PerformanceOptions?, at now: Double) {
        guard sendHz.isFinite, sendHz >= 0 else { return }
        lastWatchReport = now
        snapshot.watchSendHz = sendHz
        snapshot.watchOptions = options
    }

    public mutating func refreshRates(at now: Double) {
        snapshot.transmissionFrequencyHz = receiveMeter.frequency(at: now)
        if snapshot.transmissionFrequencyHz == 0 { snapshot.sensorFrequencyHz = 0 }
        if let lastWatchReport, now - lastWatchReport >= 3 {
            snapshot.watchSendHz = nil
            snapshot.watchOptions = nil
        }
    }

    /// Doğrulama tanılama kapalıyken de uygulanır. Frekans, elemeden önceki gerçek alımdır.
    public mutating func recordIncomingPacket(
        _ packet: WatchPacket, receivedAt now: Double, monotonicTime: Double? = nil,
        diagnostics: Bool = true
    ) -> Bool {
        if diagnostics {
            snapshot.transmissionFrequencyHz = receiveMeter.recordSample(at: monotonicTime ?? now)
        }
        if packet.kind == .motion {
            // İki cihazın saatleri eşzamanlı olmak zorunda değil. Mutlak tarih farkı
            // yerine aynı bağlantıdaki en düşük farkın üzerindeki fazlalığı ölç.
            let arrival = monotonicTime ?? now
            let transit = arrival - packet.sentTimestamp
            guard transit.isFinite, now.isFinite else { return false }
            if let lastMotion, packet.sequence <= lastMotion.sequence,
               packet.sentTimestamp - lastMotion.sent < 1 {
                if diagnostics { snapshot.droppedStalePackets += 1 }
                return false
            }
            if let floor = transitFloor, transit - floor > maxPacketAgeSeconds {
                // Kalıcı gecikme veya saat düzeltmesi nişangâhı süresiz dondurmasın.
                let start = excessDelayStart ?? arrival
                excessDelayStart = start
                if arrival - start < 1 {
                    if diagnostics { snapshot.droppedStalePackets += 1 }
                    return false
                }
                transitFloor = nil
            }
            transitFloor = min(transitFloor ?? transit, transit)
            excessDelayStart = nil
            lastMotion = (packet.sequence, packet.sentTimestamp)
        }
        guard diagnostics else { return true }
        if packet.sensorFrequencyHz > 0 {
            snapshot.sensorFrequencyHz = packet.sensorFrequencyHz
        }
        if let procMs = packet.sensorProcessingMs { snapshot.sensorProcessingMs = procMs }
        if let gyro = packet.gyro { snapshot.latestGyro = gyro }
        if packet.kind == .fire, let event = packet.fireEvent { recordFireEvent(event) }
        return true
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

    /// FPS pencerelerini süreye göre ağırlıklandır. Minimum, en düşük pencere FPS değeridir.
    public mutating func recordFrames(_ frames: FrameMetrics) {
        recordFPS(frames.fps, frameTimeMs: frames.meanFrameMs, worstFrameTimeMs: frames.worstFrameMs)
        snapshot.measuredIntervals += frames.intervals
        snapshot.measuredSeconds += frames.durationSeconds
        snapshot.averageFPS = Double(snapshot.measuredIntervals) / snapshot.measuredSeconds
        snapshot.minimumFPS = snapshot.minimumFPS == 0 ? frames.fps : min(snapshot.minimumFPS, frames.fps)
        snapshot.averageFrameMs = 1000 / snapshot.averageFPS
        snapshot.longestFrameMs = max(snapshot.longestFrameMs, frames.worstFrameMs)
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
        snapshot.fps = 0
        snapshot.frameTimeMs = 0
        snapshot.worstFrameTimeMs = 0
        snapshot.measuredIntervals = 0
        snapshot.measuredSeconds = 0
        snapshot.averageFPS = 0
        snapshot.minimumFPS = 0
        snapshot.averageFrameMs = 0
        snapshot.longestFrameMs = 0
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
        return frequency(at: timestamp)
    }

    /// (şimdi - pencere, şimdi] aralığı. Yeni örnek gelmediğinde de sıfıra iner.
    public mutating func frequency(at timestamp: Double) -> Double {
        let cutoff = timestamp - windowSeconds
        while headIndex < timestamps.count && timestamps[headIndex] <= cutoff {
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
