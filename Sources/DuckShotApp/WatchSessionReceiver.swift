import Foundation
import WatchConnectivity
import DuckShotCore

/// iPhone tarafındaki WatchConnectivity alıcısı.
/// Apple Watch'tan gelen gerçek zamanlı nişangâh ve ateş paketlerini işler,
/// eski paketleri eler, gecikme/frekans telemetrisini tutar ve kopmalarda
/// oturumu otomatik olarak yeniden bağlar.
final class WatchSessionReceiver: NSObject, ObservableObject {
    @Published private(set) var diagnostics: DiagnosticsSnapshot = .empty
    @Published private(set) var currentAim: NormalizedPoint = .center
    @Published var aimSettings: AimSettings = .default {
        didSet {
            sendSettingsToWatch(aimSettings)
        }
    }

    var onAimUpdated: ((NormalizedPoint) -> Void)?
    var onFireReceived: ((FireEvent, NormalizedPoint) -> Void)?
    var onCalibrateReceived: (() -> Void)?

    private var telemetry = TelemetryTracker(maxPacketAgeSeconds: 0.25)
    private let stateQueue = DispatchQueue(label: "com.duckshot.ios.telemetryQueue", qos: .userInteractive)
    private var reconnectTimer: Timer?

    override init() {
        super.init()
        activateSession()
        startReconnectMonitor()
    }

    deinit {
        reconnectTimer?.invalidate()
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
            self.publishSnapshot()
        }
    }

    /// Tanılama sayaçlarını sıfırlar.
    func resetDiagnosticsCounters() {
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.telemetry.resetCounters()
            self.publishSnapshot()
        }
    }

    /// iPhone üzerinden test ateşi yapıldığında tanılama ekranına da kaydeder.
    func recordLocalPhoneFire(at point: NormalizedPoint) {
        let event = FireEvent(source: .phoneTap, timestamp: Date().timeIntervalSince1970, impulseStrength: 0)
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.telemetry.recordFireEvent(event)
            self.publishSnapshot()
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
            self?.reconnectTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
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
        if !session.isPaired {
            updateConnectionStatus(.notPaired)
        } else if !session.isWatchAppInstalled {
            updateConnectionStatus(.watchAppNotInstalled)
        } else if session.activationState == .activated && session.isReachable {
            updateConnectionStatus(.connected)
            sendSettingsToWatch(aimSettings)
        } else if session.activationState == .activated {
            updateConnectionStatus(.reconnecting)
        } else {
            updateConnectionStatus(.disconnected)
        }
    }

    private func updateConnectionStatus(_ status: ConnectionStatus) {
        stateQueue.async { [weak self] in
            guard let self else { return }
            self.telemetry.setConnectionStatus(status)
            self.publishSnapshot()
        }
    }

    private func handleIncomingData(_ data: Data) {
        guard let packet = try? PacketCodec.decodePacket(from: data) else { return }
        let now = Date().timeIntervalSince1970

        stateQueue.async { [weak self] in
            guard let self else { return }
            let accepted = self.telemetry.recordIncomingPacket(packet, receivedAt: now)
            self.publishSnapshot()

            guard accepted else { return }

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                switch packet.kind {
                case .motion:
                    if let aim = packet.aimPoint {
                        self.currentAim = aim
                        self.onAimUpdated?(aim)
                    }
                case .fire:
                    let aim = packet.aimPoint ?? self.currentAim
                    self.currentAim = aim
                    if let event = packet.fireEvent {
                        self.onFireReceived?(event, aim)
                    }
                case .calibrate:
                    self.currentAim = .center
                    self.onAimUpdated?(.center)
                    self.onCalibrateReceived?()
                case .ping:
                    break
                }
            }
        }
    }

    private func publishSnapshot() {
        let snap = telemetry.snapshot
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
        updateConnectionStatus(.reconnecting)
    }

    func sessionDidDeactivate(_ session: WCSession) {
        updateConnectionStatus(.reconnecting)
        // Bağlantı koptuğunda veya saat değiştiğinde otomatik yeniden etkinleştir.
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
                self.publishSnapshot()
            }
        }
    }
}
