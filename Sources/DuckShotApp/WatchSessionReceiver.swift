import Foundation
import WatchConnectivity
import DuckShotCore

/// iPhone tarafındaki WatchConnectivity alıcısı (v0.4.1 performans optimizasyonlu).
///
/// v0.4.0 -> v0.4.1 Düzeltmeleri:
/// - `reconnectTimer` artık bağlıyken her 2 saniyede bir gereksiz `sendSettingsToWatch`
///   göndermiyor; ayarlar yalnızca `.connected` durumuna ilk geçişte veya kullanıcı değiştirdiğinde gider.
/// - Hareket paketleri ana iş parçacığına uğramadan doğrudan `GameScene` non-blocking tamponuna akar.
/// - `diagnostics` yayını yalnızca değer gerçekten değiştiğinde (ve en fazla 4 Hz) ana thread'e gider.
/// - Canlı CPU/bellek ölçümü yalnızca Tanılama ekranı açıkken 1 Hz çalışır (oyunda sıfır yük).
final class WatchSessionReceiver: NSObject, ObservableObject {
    @Published private(set) var diagnostics: DiagnosticsSnapshot = .empty
    @Published private(set) var latestCalibrationProfile: PinchCalibrationProfile?
    @Published private(set) var receivedCSVFiles: [URL] = []
    @Published var aimSettings: AimSettings = .default {
        didSet {
            if let data = try? PacketCodec.encodeSettings(aimSettings) {
                UserDefaults.standard.set(data, forKey: Self.savedSettingsKey)
            }
            sendSettingsToWatch(aimSettings)
        }
    }

    /// Nişangâh konumu SwiftUI yeniden çizimini tetiklemeden doğrudan SpriteKit sahnesine aktarılır.
    private(set) var currentAim: NormalizedPoint = .center

    var onAimUpdated: ((NormalizedPoint) -> Void)?
    var onFireReceived: ((FireEvent, NormalizedPoint) -> Void)?
    var onCalibrateReceived: (() -> Void)?

    private static let savedCalibrationKey = "com.duckshot.ios.calibrationProfile.v3"
    private static let savedSettingsKey = "com.duckshot.ios.aimSettings.v4"

    private var telemetry = TelemetryTracker(maxPacketAgeSeconds: 0.25)
    private var lastPublishedSnapshot: DiagnosticsSnapshot = .empty
    private var lastKnownStatus: ConnectionStatus = .disconnected
    private let stateQueue = DispatchQueue(label: "com.duckshot.ios.telemetryQueue", qos: .utility)
    private var lastDiagnosticsPublishTime: Double = 0
    private let diagnosticsPublishInterval: Double = 0.25
    private var reconnectTimer: Timer?
    private var systemMetricsTimer: Timer?

    override init() {
        super.init()
        if let settingsData = UserDefaults.standard.data(forKey: Self.savedSettingsKey),
           let savedSettings = try? PacketCodec.decodeSettings(from: settingsData) {
            self.aimSettings = savedSettings
        }
        if let data = UserDefaults.standard.data(forKey: Self.savedCalibrationKey),
           let saved = try? PacketCodec.decodeCalibrationProfile(from: data) {
            self.latestCalibrationProfile = saved
        }
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.telemetry.recordStartup(
                durationMs: 0,
                fromAtlas: false,
                buildConfiguration: PerformanceProfiler.buildConfigurationName
            )
            self.publishSnapshot(force: true)
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.loadSavedCSVFiles()
        }
        activateSession()
        startReconnectMonitor()
    }

    deinit {
        reconnectTimer?.invalidate()
        systemMetricsTimer?.invalidate()
    }

    func recordFrameMetrics(fps: Double, frameTimeMs: Double, worstFrameTimeMs: Double) {
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.telemetry.recordFPS(fps, frameTimeMs: frameTimeMs, worstFrameTimeMs: worstFrameTimeMs)
            self.publishSnapshot(force: false)
        }
    }

    func recordStartup(durationMs: Double, fromAtlas: Bool) {
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.telemetry.recordStartup(
                durationMs: durationMs,
                fromAtlas: fromAtlas,
                buildConfiguration: PerformanceProfiler.buildConfigurationName
            )
            self.publishSnapshot(force: true)
        }
    }

    /// Canlı CPU (%) ve bellek (MB) ölçümünü yalnızca Tanılama ekranı açıkken etkinleştirir.
    func setSystemMetricsMonitoringEnabled(_ enabled: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.systemMetricsTimer?.invalidate()
            self.systemMetricsTimer = nil
            guard enabled else { return }

            let sampleNow: () -> Void = { [weak self] in
                guard let self else { return }
                self.stateQueue.async {
                    let cpu = PerformanceProfiler.shared.currentCPUUsagePercent()
                    let mem = PerformanceProfiler.shared.currentMemoryUsageMB()
                    self.telemetry.recordSystemMetrics(cpuPercent: cpu, memoryMB: mem)
                    self.publishSnapshot(force: true)
                }
            }
            sampleNow()
            self.systemMetricsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
                sampleNow()
            }
        }
    }

    /// iPhone ekranından tek dokunuşla Apple Watch'un mevcut bilek pozisyonunu merkezlemesini ister.
    func requestRemoteCalibration() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage(["type": "calibrateRequest"], replyHandler: nil, errorHandler: nil)
    }

    func activateSession() {
        guard WCSession.isSupported() else {
            updateConnectionStatus(.unsupported)
            return
        }
        let session = WCSession.default
        session.delegate = self
        if session.activationState != .activated {
            updateConnectionStatus(.reconnecting)
            session.activate()
        } else {
            refreshStatus(for: session)
        }
    }

    /// Kullanıcının yanlış ateşleme işaretlemesi.
    func markFalseFire() {
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.telemetry.markFalseFire()
            self.publishSnapshot(force: true)
        }
    }

    /// Tanılama sayaçlarını sıfırlar.
    func resetDiagnosticsCounters() {
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.telemetry.resetCounters()
            self.publishSnapshot(force: true)
        }
    }

    /// iPhone üzerinden test ateşi yapıldığında tanılama ekranına da kaydeder.
    func recordLocalPhoneFire(at point: NormalizedPoint) {
        let event = FireEvent(source: .phoneTap, timestamp: Date().timeIntervalSince1970, impulseStrength: 0)
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.telemetry.recordFireEvent(event)
            self.publishSnapshot(force: true)
        }
    }

    /// Güncel hassasiyet / yumuşatma / titreme ayarlarını Watch'a iletir.
    func sendSettingsToWatch(_ settings: AimSettings) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        guard let data = try? PacketCodec.encodeSettings(settings) else { return }
        session.sendMessage(["settings": data], replyHandler: nil, errorHandler: nil)
    }

    private func startReconnectMonitor() {
        DispatchQueue.main.async { [weak self] in
            self?.reconnectTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
                guard let self, WCSession.isSupported() else { return }
                let session = WCSession.default
                if session.activationState != .activated {
                    session.activate()
                }
                self.refreshStatus(for: session)
            }
        }
    }

    private func refreshStatus(for session: WCSession) {
        let newStatus: ConnectionStatus
        if !session.isPaired {
            newStatus = .notPaired
        } else if !session.isWatchAppInstalled {
            newStatus = .watchAppNotInstalled
        } else if session.activationState == .activated && session.isReachable {
            newStatus = .connected
        } else if session.activationState == .activated {
            newStatus = .reconnecting
        } else {
            newStatus = .disconnected
        }

        let becameConnected = (newStatus == .connected && lastKnownStatus != .connected)
        if newStatus != lastKnownStatus {
            lastKnownStatus = newStatus
            updateConnectionStatus(newStatus)
        }
        // Ayarları her 2 saniyede bir değil, yalnızca yeni bağlanıldığında 1 kez gönder!
        if becameConnected {
            sendSettingsToWatch(aimSettings)
        }
    }

    private func updateConnectionStatus(_ status: ConnectionStatus) {
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.telemetry.setConnectionStatus(status)
            self.publishSnapshot(force: true)
        }
    }

    private func handleIncomingData(_ data: Data) {
        guard let packet = try? PacketCodec.decodePacket(from: data) else { return }
        let now = Date().timeIntervalSince1970

        // Hızlı yol: Hareket paketini stateQueue/MainThread beklemeden doğrudan SpriteKit tamponuna yaz.
        if packet.kind == .motion, let aim = packet.aimPoint {
            currentAim = aim
            onAimUpdated?(aim)
        }

        stateQueue.async { [weak self] in
            guard let self else { return }
            let accepted = self.telemetry.recordIncomingPacket(packet, receivedAt: now)
            self.publishSnapshot(force: packet.kind != .motion)

            guard accepted else { return }

            switch packet.kind {
            case .motion:
                break
            case .fire:
                let aim = packet.aimPoint ?? self.currentAim
                self.currentAim = aim
                if let event = packet.fireEvent {
                    DispatchQueue.main.async { [weak self] in
                        self?.onFireReceived?(event, aim)
                    }
                }
            case .calibrate:
                self.currentAim = .center
                self.onAimUpdated?(.center)
                DispatchQueue.main.async { [weak self] in
                    self?.onCalibrateReceived?()
                }
            case .ping:
                break
            }
        }
    }

    private func publishSnapshot(force: Bool = false) {
        let now = Date().timeIntervalSince1970
        if !force && (now - lastDiagnosticsPublishTime) < diagnosticsPublishInterval {
            return
        }
        let snap = telemetry.snapshot
        if !force && snap == lastPublishedSnapshot {
            return
        }
        lastDiagnosticsPublishTime = now
        lastPublishedSnapshot = snap
        DispatchQueue.main.async { [weak self] in
            self?.diagnostics = snap
        }
    }
}

extension WatchSessionReceiver: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        refreshStatus(for: session)
    }

    func sessionDidBecomeInactive(_ session: WCSession) {
        lastKnownStatus = .reconnecting
        updateConnectionStatus(.reconnecting)
    }

    func sessionDidDeactivate(_ session: WCSession) {
        lastKnownStatus = .reconnecting
        updateConnectionStatus(.reconnecting)
        session.activate()
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        refreshStatus(for: session)
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        handleIncomingData(messageData)
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data, replyHandler: @escaping (Data) -> Void) {
        handleIncomingData(messageData)
        // Watch tarafındaki in-flight kilidini serbest bırakmak için 1 baytlık hızlı onay döndür.
        replyHandler(Data([1]))
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        if let type = message["type"] as? String, type == "ping" {
            replyHandler(["type": "pong", "t": message["t"] ?? 0])
            return
        }
        replyHandler(["ok": true])
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let type = message["type"] as? String, type == "rtt", let rtt = message["rtt"] as? Double {
            stateQueue.async { [weak self] in
                guard let self else { return }
                self.telemetry.recordRoundTripLatency(rttSeconds: rtt)
                self.publishSnapshot(force: false)
            }
        }
        if let profileData = message["calibrationProfile"] as? Data,
           let profile = try? PacketCodec.decodeCalibrationProfile(from: profileData) {
            UserDefaults.standard.set(profileData, forKey: Self.savedCalibrationKey)
            DispatchQueue.main.async { [weak self] in
                self?.latestCalibrationProfile = profile
            }
        }
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        let dir = Self.csvLogsDirectory()
        let fileName = (file.metadata?["fileName"] as? String) ?? file.fileURL.lastPathComponent
        let destination = dir.appendingPathComponent(fileName)

        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: file.fileURL, to: destination)
            loadSavedCSVFiles()
        } catch {
            // Dosya aktarım hatası oyun akışını kesmemeli.
        }
    }

    func loadSavedCSVFiles() {
        let dir = Self.csvLogsDirectory()
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let sorted = urls
            .filter { $0.pathExtension.lowercased() == "csv" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        DispatchQueue.main.async { [weak self] in
            self?.receivedCSVFiles = sorted
        }
    }

    func deleteCSVFile(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        loadSavedCSVFiles()
    }

    private static func csvLogsDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent("SensorLogs", isDirectory: true)
    }
}
