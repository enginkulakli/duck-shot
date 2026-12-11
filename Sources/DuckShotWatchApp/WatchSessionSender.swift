import Foundation
import WatchConnectivity
import DuckShotCore

/// Apple Watch -> iPhone düşük gecikmeli WatchConnectivity göndericisi (v0.4.0).
/// - Hareket paketleri 41 baytlık ikili formatta ve "son-değer-kazanır" (latest-wins) ile gönderilir.
/// - `inFlightStartedAt` zaman aşımı (0.75 sn) ile ekran kararması veya anlık Bluetooth kopmasında
///   in-flight kilidinin asla takılı kalmamasını garanti eder.
/// - iPhone'dan gelen uzaktan kalibrasyon ve ayar güncellemelerini anında işler.
final class WatchSessionSender: NSObject, ObservableObject {
    @Published private(set) var connectionStatus: ConnectionStatus = .disconnected
    @Published private(set) var lastRTTMs: Double = 0

    /// iPhone'dan gelen hassasiyet/yumuşatma/titreme/hedef yardımı ayar güncellemeleri.
    var onSettingsReceived: ((AimSettings) -> Void)?
    /// iPhone'dan "Merkezle" düğmesine basıldığında Watch tarafında kalibrasyonu tetikler.
    var onRemoteCalibrateRequested: (() -> Void)?

    private var sequence: UInt64 = 0
    private let sendQueue = DispatchQueue(label: "com.duckshot.watch.sendQueue", qos: .userInteractive)

    /// Tek in-flight hareket paketi kilidi + kilitlenme önleyici zaman aşımı.
    private var isMotionInFlight = false
    private var inFlightStartedAt: Double = 0
    private let maxInFlightSeconds: Double = 0.75
    private var pendingMotionPacket: WatchPacket?
    private var lastMotionSentTime: Double = 0
    private let minMotionSendInterval: Double = 1.0 / 60.0

    private var reconnectTimer: Timer?
    private var pingTimer: Timer?

    override init() {
        super.init()
        activateSession()
        startMaintenanceTimers()
    }

    deinit {
        reconnectTimer?.invalidate()
        pingTimer?.invalidate()
    }

    func activateSession() {
        guard WCSession.isSupported() else {
            updateStatus(.unsupported)
            return
        }
        let session = WCSession.default
        session.delegate = self
        if session.activationState != .activated {
            updateStatus(.reconnecting)
            session.activate()
        } else {
            refreshStatus(for: session)
        }
    }

    /// Ekran uyandığında veya uygulama öne geldiğinde bağlantıyı ve in-flight durumunu anında toparlar.
    func ensureConnected() {
        sendQueue.async { [weak self] in
            guard let self else { return }
            self.isMotionInFlight = false
            self.pendingMotionPacket = nil
            self.inFlightStartedAt = 0
        }
        activateSession()
        sendPing()
    }

    /// Hareket paketini kuyruğa yığmadan (~60 Hz tavanla) ve 41 bayt ikili formatta iletir.
    func sendMotion(aimPoint: NormalizedPoint, gyro: Vector3, sensorHz: Double, processingMs: Double) {
        sendQueue.async { [weak self] in
            guard let self else { return }
            let now = Date().timeIntervalSince1970

            // Önceki in-flight paket zaman aşımına uğradıysa kilidi serbest bırak (donmayı önler).
            if self.isMotionInFlight && (now - self.inFlightStartedAt) > self.maxInFlightSeconds {
                self.isMotionInFlight = false
            }

            if (now - self.lastMotionSentTime) < self.minMotionSendInterval {
                return
            }

            self.sequence &+= 1
            let packet = WatchPacket(
                kind: .motion,
                sequence: self.sequence,
                sentTimestamp: now,
                sensorFrequencyHz: sensorHz,
                sensorProcessingMs: processingMs,
                aimPoint: aimPoint,
                gyro: gyro
            )

            if self.isMotionInFlight {
                self.pendingMotionPacket = packet
                return
            }

            self.lastMotionSentTime = now
            self.dispatchMotionPacket(packet, at: now)
        }
    }

    /// Ateş olayını hareket kuyruğunu beklemeden 0 ms ek gecikmeyle anında gönderir.
    func sendFire(event: FireEvent, aimPoint: NormalizedPoint, gyro: Vector3, sensorHz: Double, processingMs: Double = 0) {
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

    /// Kalibrasyon olayını iPhone'a bildirir.
    func sendCalibrate(sensorHz: Double) {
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

    /// Kaydedilen ham sensör CSV dosyasını arka plan kanalıyla iPhone'a aktarır.
    func transferCSVFile(at fileURL: URL, metadata: [String: Any] = [:]) {
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        session.transferFile(fileURL, metadata: metadata)
    }

    /// 20-tekrarlı parmak kalibrasyonu profilini iPhone Tanılama ekranına iletir.
    func sendCalibrationProfile(_ profile: PinchCalibrationProfile) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        guard let data = try? PacketCodec.encodeCalibrationProfile(profile) else { return }
        session.sendMessage(["calibrationProfile": data], replyHandler: nil, errorHandler: nil)
    }

    private func dispatchMotionPacket(_ packet: WatchPacket, at timestamp: Double) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            pendingMotionPacket = nil
            isMotionInFlight = false
            inFlightStartedAt = 0
            updateStatus(.reconnecting)
            return
        }

        guard let data = try? PacketCodec.encode(packet) else { return }
        isMotionInFlight = true
        inFlightStartedAt = timestamp

        session.sendMessageData(data, replyHandler: { [weak self] _ in
            self?.finishMotionInFlight()
        }, errorHandler: { [weak self] _ in
            self?.finishMotionInFlight()
            self?.updateStatus(.reconnecting)
        })
    }

    private func finishMotionInFlight() {
        sendQueue.async { [weak self] in
            guard let self else { return }
            if let next = self.pendingMotionPacket {
                self.pendingMotionPacket = nil
                let now = Date().timeIntervalSince1970
                self.lastMotionSentTime = now
                self.dispatchMotionPacket(next, at: now)
            } else {
                self.isMotionInFlight = false
                self.inFlightStartedAt = 0
            }
        }
    }

    private func sendImmediate(_ packet: WatchPacket) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            updateStatus(.reconnecting)
            return
        }
        guard let data = try? PacketCodec.encode(packet) else { return }
        session.sendMessageData(data, replyHandler: nil, errorHandler: { [weak self] _ in
            self?.updateStatus(.reconnecting)
        })
    }

    private func startMaintenanceTimers() {
        DispatchQueue.main.async { [weak self] in
            // Kopma durumunda her 1.5 saniyede bir hızlı yeniden bağlanma denemesi.
            self?.reconnectTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                guard let self else { return }
                let session = WCSession.default
                if session.activationState != .activated {
                    session.activate()
                }
                self.refreshStatus(for: session)
            }

            // Her 1 saniyede bir ping ile RTT/2 gecikmesi ölçümü ve canlı bağlantı doğrulaması.
            self?.pingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.sendPing()
            }
        }
    }

    private func sendPing() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        let start = Date().timeIntervalSince1970
        let payload: [String: Any] = ["type": "ping", "t": start]
        session.sendMessage(payload, replyHandler: { [weak self] _ in
            let rtt = Date().timeIntervalSince1970 - start
            DispatchQueue.main.async {
                self?.lastRTTMs = (rtt * 1000.0) / 2.0
            }
            if session.isReachable {
                session.sendMessage(["type": "rtt", "rtt": rtt], replyHandler: nil, errorHandler: nil)
            }
        }, errorHandler: { [weak self] _ in
            self?.updateStatus(.reconnecting)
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
        DispatchQueue.main.async { [weak self] in
            if self?.connectionStatus != status {
                self?.connectionStatus = status
            }
        }
    }

    private func handleControlMessage(_ message: [String: Any]) {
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
        refreshStatus(for: session)
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        refreshStatus(for: session)
        if session.isReachable {
            sendQueue.async { [weak self] in
                self?.isMotionInFlight = false
                self?.inFlightStartedAt = 0
            }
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
