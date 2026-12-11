import Foundation
import WatchConnectivity
import DuckShotCore

/// Apple Watch -> iPhone düşük gecikmeli WatchConnectivity göndericisi.
/// Hareket paketleri için "son-değer-kazanır" (latest-wins) mekanizması kullanarak
/// eski paketlerin kuyrukta birikmesini engeller.
final class WatchSessionSender: NSObject, ObservableObject {
    @Published private(set) var connectionStatus: ConnectionStatus = .disconnected
    @Published private(set) var lastRTTMs: Double = 0

    /// iPhone'dan gelen hassasiyet/yumuşatma/titreme ayar güncellemeleri için geri çağırım.
    var onSettingsReceived: ((AimSettings) -> Void)?

    private var sequence: UInt64 = 0
    private let sendQueue = DispatchQueue(label: "com.duckshot.watch.sendQueue", qos: .userInteractive)

    /// Tek in-flight hareket paketi kilidi: eski paketlerin birikmesini önler.
    private var isMotionInFlight = false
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

    /// Hareket paketini kuyruğa yığmadan ve gereksiz sıklıkta (en fazla ~60 Hz) göndermeden
    /// yalnızca en güncel örneği iletir.
    func sendMotion(aimPoint: NormalizedPoint, gyro: Vector3, sensorHz: Double, processingMs: Double) {
        sendQueue.async { [weak self] in
            guard let self else { return }
            let now = Date().timeIntervalSince1970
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
                // Önceki paket henüz ulaşmadıysa yalnızca en son veriyi sakla (birikmeyi engelle).
                self.pendingMotionPacket = packet
                return
            }

            self.lastMotionSentTime = now
            self.dispatchMotionPacket(packet)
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

    /// Kaydedilen ham sensör CSV dosyasını arka plan kanalıyla (gerçek zamanlı nişangâh akışını
    /// etkilemeden) iPhone'a aktarır.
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

    private func dispatchMotionPacket(_ packet: WatchPacket) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            pendingMotionPacket = nil
            isMotionInFlight = false
            updateStatus(.reconnecting)
            return
        }

        guard let data = try? PacketCodec.encode(packet) else { return }
        isMotionInFlight = true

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
                self.dispatchMotionPacket(next)
            } else {
                self.isMotionInFlight = false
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
            // Kopma durumunda her 2 saniyede bir yeniden bağlanma denemesi.
            self?.reconnectTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                guard let self else { return }
                let session = WCSession.default
                if session.activationState != .activated {
                    session.activate()
                }
                self.refreshStatus(for: session)
            }

            // Her 1 saniyede bir ping ile RTT/2 gecikmesi ölçümü.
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
            // Ölçülen RTT değerini iPhone tanılama ekranına da bildir.
            if session.isReachable {
                session.sendMessage(["type": "rtt", "rtt": rtt], replyHandler: nil, errorHandler: nil)
            }
        }, errorHandler: nil)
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
}

extension WatchSessionSender: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        refreshStatus(for: session)
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        refreshStatus(for: session)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        if let type = message["type"] as? String, type == "ping" {
            replyHandler(["type": "pong", "t": message["t"] ?? 0])
            return
        }
        if let settingsData = message["settings"] as? Data,
           let settings = try? PacketCodec.decodeSettings(from: settingsData) {
            DispatchQueue.main.async { [weak self] in
                self?.onSettingsReceived?(settings)
            }
        }
        replyHandler(["ok": true])
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let settingsData = message["settings"] as? Data,
           let settings = try? PacketCodec.decodeSettings(from: settingsData) {
            DispatchQueue.main.async { [weak self] in
                self?.onSettingsReceived?(settings)
            }
        }
    }
}
