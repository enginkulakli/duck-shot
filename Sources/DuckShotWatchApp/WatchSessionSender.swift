import Foundation
import Combine
import WatchConnectivity
import DuckShotCore

/// Hareket için en son örneği saklar. Ateş ve kalibrasyon hareket onayını beklemez.
final class WatchSessionSender: NSObject, ObservableObject {
    @Published private(set) var connectionStatus: ConnectionStatus = .disconnected
    @Published private(set) var lastRTTMs: Double = 0

    var onSettingsReceived: ((AimSettings) -> Void)?
    var onRemoteCalibrateRequested: (() -> Void)?

    private let enabled = PerformanceOptions.current.watch && WCSession.isSupported()
    private let sendQueue = DispatchQueue(label: "com.duckshot.watch.sendQueue", qos: .userInteractive)
    // Bu kilit altında kodlama, WCSession çağrısı ve kuyruk bekleme yapılmaz.
    private let motionLock = NSLock()
    private var outbox = MotionOutbox()

    // Yalnızca sendQueue üzerinde erişilir.
    private var sequence: UInt64 = 0
    private var sendMeter = FrequencyMeter()
    private var lastStatus: ConnectionStatus = .disconnected
    private var reconnectTimer: DispatchSourceTimer?
    private var pingTimer: DispatchSourceTimer?
    private static let encodedOptions = try? JSONEncoder().encode(PerformanceOptions.current)

    override init() {
        super.init()
        guard enabled else {
            if PerformanceOptions.current.watch { connectionStatus = .unsupported }
            return
        }
        sendQueue.async { [weak self] in
            self?.activateSession()
            self?.startMaintenanceTimers()
        }
    }

    deinit {
        reconnectTimer?.cancel()
        pingTimer?.cancel()
    }

    private func activateSession() {
        let session = WCSession.default
        session.delegate = self
        if session.activationState != .activated {
            updateStatus(.reconnecting)
            session.activate()
        } else {
            refreshStatus(for: session)
        }
    }

    func ensureConnected() {
        guard enabled else { return }
        sendQueue.async { [weak self] in
            guard let self else { return }
            self.motionLock.withLock { self.outbox.reset() }
            self.activateSession()
            if PerformanceOptions.current.diagnostics { self.sendPing() }
        }
    }

    func sendMotion(aimPoint: NormalizedPoint, gyro: Vector3, sensorHz: Double, processingMs: Double) {
        guard enabled else { return }
        let packet = WatchPacket(
            kind: .motion, sequence: 0, sentTimestamp: Date().timeIntervalSince1970,
            sensorFrequencyHz: sensorHz, sensorProcessingMs: processingMs, aimPoint: aimPoint, gyro: gyro
        )
        let now = ProcessInfo.processInfo.systemUptime
        if motionLock.withLock({ outbox.offer(packet, at: now) }) {
            sendQueue.async { [weak self] in self?.sendLatestMotion() }
        }
    }

    func sendFire(event: FireEvent, aimPoint: NormalizedPoint, gyro: Vector3, sensorHz: Double, processingMs: Double = 0) {
        guard enabled else { return }
        sendQueue.async { [weak self] in
            guard let self else { return }
            self.sequence &+= 1
            let packet = WatchPacket(
                kind: .fire,
                sequence: self.sequence,
                sentTimestamp: Date().timeIntervalSince1970,
                sensorFrequencyHz: sensorHz,
                sensorProcessingMs: processingMs,
                aimPoint: aimPoint,
                gyro: gyro,
                fireEvent: event
            )
            self.sendImmediate(packet)
        }
    }

    func sendCalibrate(sensorHz: Double) {
        guard enabled else { return }
        sendQueue.async { [weak self] in
            guard let self else { return }
            self.sequence &+= 1
            let packet = WatchPacket(
                kind: .calibrate,
                sequence: self.sequence,
                sentTimestamp: Date().timeIntervalSince1970,
                sensorFrequencyHz: sensorHz,
                aimPoint: .center
            )
            self.sendImmediate(packet)
        }
    }

    func transferCSVFile(at fileURL: URL, metadata: [String: Any] = [:]) -> Bool {
        guard enabled, PerformanceOptions.current.diagnostics else { return false }
        let session = WCSession.default
        guard session.activationState == .activated else { return false }
        session.transferFile(fileURL, metadata: metadata)
        return true
    }

    func sendCalibrationProfile(_ profile: PinchCalibrationProfile) {
        guard enabled, PerformanceOptions.current.diagnostics else { return }
        sendQueue.async {
            let session = WCSession.default
            guard session.activationState == .activated, session.isReachable else { return }
            guard let data = try? PacketCodec.encodeCalibrationProfile(profile) else { return }
            session.sendMessage(["calibrationProfile": data], replyHandler: nil, errorHandler: nil)
        }
    }

    private func sendLatestMotion() {
        let now = ProcessInfo.processInfo.systemUptime
        let next = sequence &+ 1
        guard let packet = motionLock.withLock({ outbox.take(sequence: next, at: now) }) else { return }
        sequence = next
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable,
              let data = try? PacketCodec.encode(packet) else {
            finishMotion(sequence: next, failed: true)
            return
        }

        recordSend()
        session.sendMessageData(data, replyHandler: { [weak self] _ in
            self?.finishMotion(sequence: next, failed: false)
        }, errorHandler: { [weak self] _ in
            self?.finishMotion(sequence: next, failed: true)
        })
    }

    private func finishMotion(sequence: UInt64, failed: Bool) {
        sendQueue.async { [weak self] in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let result = self.motionLock.withLock { self.outbox.finish(sequence: sequence, at: now) }
            guard result != .stale else { return }
            if failed { self.updateStatus(.reconnecting) }
            if result == .sendLatest { self.sendLatestMotion() }
        }
    }

    private func sendImmediate(_ packet: WatchPacket) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            updateStatus(.reconnecting)
            return
        }
        guard let data = try? PacketCodec.encode(packet) else { return }
        recordSend()
        session.sendMessageData(data, replyHandler: nil, errorHandler: { [weak self] _ in
            self?.sendQueue.async { [weak self] in self?.updateStatus(.reconnecting) }
        })
    }

    /// Hareket, ateş ve merkezleme için sendMessageData çağrılarını sayar.
    /// Sensör örnekleri, kontrol mesajları ve yanıtlar bu sayaca dahil değildir.
    private func recordSend() {
        guard PerformanceOptions.current.diagnostics else { return }
        sendMeter.recordSample(at: ProcessInfo.processInfo.systemUptime)
    }

    private func startMaintenanceTimers() {
        let reconnect = DispatchSource.makeTimerSource(queue: sendQueue)
        reconnect.schedule(deadline: .now() + 1.5, repeating: 1.5)
        reconnect.setEventHandler { [weak self] in
            let session = WCSession.default
            if session.activationState != .activated { session.activate() }
            self?.refreshStatus(for: session)
        }
        reconnectTimer = reconnect
        reconnect.resume()

        guard PerformanceOptions.current.diagnostics else { return }
        let ping = DispatchSource.makeTimerSource(queue: sendQueue)
        ping.schedule(deadline: .now() + 1.0, repeating: 1.0)
        ping.setEventHandler { [weak self] in self?.sendPing() }
        pingTimer = ping
        ping.resume()
    }

    private func sendPing() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        let start = ProcessInfo.processInfo.systemUptime
        var payload: [String: Any] = ["type": "ping", "t": start, "watchSendHz": sendMeter.frequency(at: start)]
        payload["watchOptions"] = Self.encodedOptions
        session.sendMessage(payload, replyHandler: { [weak self] _ in
            let rtt = ProcessInfo.processInfo.systemUptime - start
            if PerformanceOptions.current.ui {
                DispatchQueue.main.async { [weak self] in self?.lastRTTMs = rtt * 500.0 }
            }
            if session.isReachable {
                session.sendMessage(["type": "rtt", "rtt": rtt], replyHandler: nil, errorHandler: nil)
            }
        }, errorHandler: { [weak self] _ in
            self?.sendQueue.async { [weak self] in self?.updateStatus(.reconnecting) }
        })
    }

    private func refreshStatus(for session: WCSession) {
        if session.activationState == .activated && session.isReachable {
            updateStatus(.connected)
        } else if session.activationState == .activated {
            updateStatus(.reconnecting)
        } else {
            updateStatus(.disconnected)
        }
    }

    private func updateStatus(_ status: ConnectionStatus) {
        guard PerformanceOptions.current.ui, status != lastStatus else { return }
        lastStatus = status
        DispatchQueue.main.async { [weak self] in self?.connectionStatus = status }
    }

    private func handleControlMessage(_ message: [String: Any]) {
        guard PerformanceOptions.current.sensors else { return }
        if let settingsData = message["settings"] as? Data,
           let settings = try? PacketCodec.decodeSettings(from: settingsData) {
            DispatchQueue.main.async { [weak self] in
                self?.onSettingsReceived?(settings)
            }
        }
        if let type = message["type"] as? String, type == "calibrateRequest" {
            DispatchQueue.main.async { [weak self] in
                self?.onRemoteCalibrateRequested?()
            }
        }
    }
}

extension WatchSessionSender: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        sendQueue.async { [weak self] in self?.refreshStatus(for: session) }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        sendQueue.async { [weak self] in
            guard let self else { return }
            self.motionLock.withLock { self.outbox.reset() }
            self.refreshStatus(for: session)
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        if let type = message["type"] as? String, type == "ping" {
            replyHandler(["type": "pong", "t": message["t"] ?? 0])
            return
        }
        handleControlMessage(message)
        replyHandler(["ok": true])
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handleControlMessage(message)
    }
}
