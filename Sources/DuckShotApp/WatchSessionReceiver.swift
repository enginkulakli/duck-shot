import Foundation
import Combine
import WatchConnectivity
import DuckShotCore

/// Hareket doğrulaması ve telemetri stateQueue'da, WCSession yönetimi connectionQueue'da.
/// SwiftUI yayınları ve kullanıcı ayarları yalnızca ana kuyrukta değişir.
final class WatchSessionReceiver: NSObject, ObservableObject {
    @Published private(set) var diagnostics: DiagnosticsSnapshot = .empty
    @Published private(set) var latestCalibrationProfile: PinchCalibrationProfile?
    @Published private(set) var receivedCSVFiles: [URL] = []
    @Published var aimSettings: AimSettings = .default {
        didSet {
            guard oldValue != aimSettings else { return }
            if let data = try? PacketCodec.encodeSettings(aimSettings) {
                UserDefaults.standard.set(data, forKey: Self.savedSettingsKey)
            }
            sendSettingsToWatch(aimSettings)
        }
    }

    /// Nişangâh konumu SwiftUI yeniden çizimini tetiklemeden doğrudan SpriteKit sahnesine aktarılır.
    private var currentAim: NormalizedPoint = .center

    var onAimUpdated: ((NormalizedPoint) -> Void)?
    var onFireReceived: ((FireEvent, NormalizedPoint) -> Void)?
    var onCalibrateReceived: (() -> Void)?

    private static let savedCalibrationKey = "com.duckshot.ios.calibrationProfile.v3"
    private static let savedSettingsKey = "com.duckshot.ios.aimSettings.v4"

    private let options = PerformanceOptions.current
    private let stateQueue = DispatchQueue(label: "com.duckshot.ios.input", qos: .userInitiated)
    private let connectionQueue = DispatchQueue(label: "com.duckshot.ios.connection", qos: .userInitiated)
    private var telemetry = TelemetryTracker()
    private var samples: [WindowSample] = []
    private var lastKnownStatus: ConnectionStatus = .disconnected
    private var reconnectTimer: DispatchSourceTimer?
    private var displayTimer: Timer?

    override init() {
        super.init()
        if let settingsData = UserDefaults.standard.data(forKey: Self.savedSettingsKey),
           let savedSettings = try? PacketCodec.decodeSettings(from: settingsData) {
            aimSettings = savedSettings
        }
        if options.diagnostics, let data = UserDefaults.standard.data(forKey: Self.savedCalibrationKey),
           let saved = try? PacketCodec.decodeCalibrationProfile(from: data) {
            latestCalibrationProfile = saved
        }
    }

    /// Geri çağrılar kurulmadan oturumu etkinleştirme.
    func start() {
        if options.diagnostics && options.ui {
            displayTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                self?.stateQueue.async { [weak self] in self?.publishSnapshot() }
            }
        }
        guard options.watch else { return }
        connectionQueue.async { [weak self] in
            guard let self else { return }
            PerformanceProfiler.shared.measureStartup("WatchActivationRequest") {
                self.activateSession()
            }
        }
    }

    deinit {
        reconnectTimer?.cancel()
        displayTimer?.invalidate()
    }

    func recordFrameMetrics(_ frames: FrameMetrics) {
        guard options.diagnostics else { return }
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.telemetry.recordFrames(frames)
            self.telemetry.refreshRates(at: ProcessInfo.processInfo.systemUptime)
            let snapshot = self.telemetry.snapshot
            if self.samples.count == 300 { self.samples.removeFirst() }
            self.samples.append(WindowSample(
                elapsedMs: PerformanceProfiler.shared.elapsedSinceLaunchMs(), frames: frames,
                watchSendHz: snapshot.watchSendHz, phoneReceiveHz: snapshot.transmissionFrequencyHz,
                sensorHz: snapshot.sensorFrequencyHz, estimatedLatencyMs: snapshot.latencyMs
            ))
        }
    }

    func recordStartup(durationMs: Double, fromAtlas: Bool) {
        guard options.diagnostics else { return }
        stateQueue.async { [weak self] in
            self?.telemetry.recordStartup(
                durationMs: durationMs, fromAtlas: fromAtlas,
                buildConfiguration: PerformanceProfiler.buildConfigurationName
            )
        }
    }

    // Kullanıcı paylaşmayı seçtiğinde bir kopya al. JSON kodlama ve disk G/Ç girdi kuyruğunu tutmaz.
    private struct WindowSample: Encodable {
        let elapsedMs: Double
        let frames: FrameMetrics
        let watchSendHz: Double?
        let phoneReceiveHz: Double
        let sensorHz: Double
        let estimatedLatencyMs: Double
    }

    private struct Report: Encodable {
        let recordedAt: Date
        let version: String
        let build: String
        let phoneOptions: PerformanceOptions
        let summary: DiagnosticsSnapshot
        let windows: [WindowSample]
        let profiler: PerformanceProfiler.Snapshot
    }

    func exportReport(completion: @escaping (Result<URL, Error>) -> Void) {
        guard options.diagnostics else { return }
        stateQueue.async { [weak self] in
            guard let self else { return }
            let report = Report(
                recordedAt: Date(),
                version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
                phoneOptions: self.options, summary: self.currentSnapshot(),
                windows: self.samples, profiler: PerformanceProfiler.shared.snapshot()
            )
            DispatchQueue.global(qos: .utility).async {
                let result = Result<URL, Error> {
                    let url = FileManager.default.temporaryDirectory
                        .appendingPathComponent("DuckShot-\(UUID().uuidString).json")
                    let encoder = JSONEncoder()
                    encoder.dateEncodingStrategy = .iso8601
                    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                    try encoder.encode(report).write(to: url, options: .atomic)
                    return url
                }
                DispatchQueue.main.async { completion(result) }
            }
        }
    }

    func requestRemoteCalibration() {
        guard options.watch else { return }
        connectionQueue.async {
            guard WCSession.isSupported() else { return }
            let session = WCSession.default
            guard session.activationState == .activated, session.isReachable else { return }
            session.sendMessage(["type": "calibrateRequest"], replyHandler: nil, errorHandler: nil)
        }
    }

    private func activateSession() {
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
        let timer = DispatchSource.makeTimerSource(queue: connectionQueue)
        timer.schedule(deadline: .now() + 2.5, repeating: 2.5)
        timer.setEventHandler { [weak self] in
            guard let self, self.lastKnownStatus != .connected else { return }
            if session.activationState == .notActivated { session.activate() }
            self.refreshStatus(for: session)
        }
        reconnectTimer = timer
        timer.resume()
    }

    /// Kullanıcının yanlış ateşleme işaretlemesi.
    func markFalseFire() {
        guard options.diagnostics else { return }
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.telemetry.markFalseFire()
            self.publishSnapshot()
        }
    }

    /// Tanılama sayaçlarını sıfırlar.
    func resetDiagnosticsCounters() {
        guard options.diagnostics else { return }
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.telemetry.resetCounters()
            self.samples.removeAll(keepingCapacity: true)
            self.publishSnapshot()
        }
    }

    /// iPhone üzerinden test ateşi yapıldığında tanılama ekranına da kaydeder.
    func recordLocalPhoneFire(at point: NormalizedPoint) {
        guard options.diagnostics else { return }
        let event = FireEvent(source: .phoneTap, timestamp: Date().timeIntervalSince1970, impulseStrength: 0)
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.telemetry.recordFireEvent(event)
            self.publishSnapshot()
        }
    }

    /// Güncel hassasiyet / yumuşatma / titreme ayarlarını Watch'a iletir.
    private func sendSettingsToWatch(_ settings: AimSettings) {
        guard options.watch else { return }
        connectionQueue.async {
            guard WCSession.isSupported() else { return }
            let session = WCSession.default
            guard session.activationState == .activated, session.isReachable,
                  let data = try? PacketCodec.encodeSettings(settings) else { return }
            session.sendMessage(["settings": data], replyHandler: nil, errorHandler: nil)
        }
    }

    private func refreshStatus(for session: WCSession) {
        if session.activationState != .activated {
            updateConnectionStatus(.reconnecting)
        } else if !session.isPaired {
            updateConnectionStatus(.notPaired)
        } else if !session.isWatchAppInstalled {
            updateConnectionStatus(.watchAppNotInstalled)
        } else {
            updateConnectionStatus(session.isReachable ? .connected : .reconnecting)
        }
    }

    private func updateConnectionStatus(_ status: ConnectionStatus) {
        guard lastKnownStatus != status else { return }
        lastKnownStatus = status
        if status == .connected {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.sendSettingsToWatch(self.aimSettings)
            }
        }
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.telemetry.setConnectionStatus(status)
            self.publishSnapshot()
        }
    }

    private func handleIncomingData(_ data: Data) {
        let now = Date().timeIntervalSince1970
        let uptime = ProcessInfo.processInfo.systemUptime
        guard let packet = try? PacketCodec.decodePacket(from: data) else { return }
        stateQueue.async { [weak self] in
            guard let self else { return }
            guard self.telemetry.recordIncomingPacket(
                packet, receivedAt: now, monotonicTime: uptime, diagnostics: self.options.diagnostics
            ) else { return }
            switch packet.kind {
            case .motion:
                if self.options.sensors, let aim = packet.aimPoint {
                    self.currentAim = aim
                    self.onAimUpdated?(aim)
                }
            case .fire:
                let aim = packet.aimPoint ?? self.currentAim
                self.currentAim = aim
                if let event = packet.fireEvent {
                    DispatchQueue.main.async { [weak self] in self?.onFireReceived?(event, aim) }
                }
            case .calibrate:
                self.currentAim = .center
                self.onAimUpdated?(.center)
                if self.options.ui {
                    DispatchQueue.main.async { [weak self] in self?.onCalibrateReceived?() }
                }
            case .ping:
                break
            }
        }
    }

    private func currentSnapshot() -> DiagnosticsSnapshot {
        if options.diagnostics {
            telemetry.refreshRates(at: ProcessInfo.processInfo.systemUptime)
            if let sample = PerformanceProfiler.shared.latestSample {
                telemetry.recordSystemMetrics(cpuPercent: sample.cpuPercent ?? 0, memoryMB: sample.memoryMB ?? 0)
            }
        }
        return telemetry.snapshot
    }

    /// Hareket paketleri yayın oluşturmaz. Canlı değerler en fazla saniyede bir çekilir.
    private func publishSnapshot() {
        guard options.ui else { return }
        let snap = currentSnapshot()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.diagnostics != snap else { return }
            self.diagnostics = snap
        }
    }
}

extension WatchSessionReceiver: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        PerformanceProfiler.shared.markStartup("WatchActivationCallback")
        connectionQueue.async { [weak self] in self?.refreshStatus(for: session) }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {
        connectionQueue.async { [weak self] in self?.updateConnectionStatus(.reconnecting) }
    }

    func sessionDidDeactivate(_ session: WCSession) {
        connectionQueue.async { [weak self] in
            self?.updateConnectionStatus(.reconnecting)
            session.activate()
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        connectionQueue.async { [weak self] in self?.refreshStatus(for: session) }
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        handleIncomingData(messageData)
    }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data, replyHandler: @escaping (Data) -> Void) {
        replyHandler(Data([1]))
        handleIncomingData(messageData)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        if let type = message["type"] as? String, type == "ping" {
            replyHandler(["type": "pong", "t": message["t"] ?? 0])
            if options.diagnostics, let hz = message["watchSendHz"] as? Double {
                let now = ProcessInfo.processInfo.systemUptime
                let data = message["watchOptions"] as? Data
                stateQueue.async { [weak self] in
                    let options = data.flatMap { try? JSONDecoder().decode(PerformanceOptions.self, from: $0) }
                    self?.telemetry.recordWatchReport(sendHz: hz, options: options, at: now)
                }
            }
            return
        }
        replyHandler(["ok": true])
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if options.diagnostics, let type = message["type"] as? String, type == "rtt", let rtt = message["rtt"] as? Double {
            stateQueue.async { [weak self] in
                guard let self else { return }
                self.telemetry.recordRoundTripLatency(rttSeconds: rtt)
            }
        }
        if let profileData = message["calibrationProfile"] as? Data,
           let profile = try? PacketCodec.decodeCalibrationProfile(from: profileData) {
            UserDefaults.standard.set(profileData, forKey: Self.savedCalibrationKey)
            guard options.ui && options.diagnostics else { return }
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
            if options.ui && options.diagnostics { loadSavedCSVFiles() }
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
        DispatchQueue.global(qos: .utility).async { [weak self] in
            try? FileManager.default.removeItem(at: url)
            self?.loadSavedCSVFiles()
        }
    }

    private static func csvLogsDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent("SensorLogs", isDirectory: true)
    }
}
