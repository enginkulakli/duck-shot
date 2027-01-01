/// Hareket için tek bekleyen örnek ve tek gönderim işi. Ateş ve kalibrasyon bu
/// tamponu kullanmaz. Çağıran, geçişleri aynı kilitle korur ve monoton zamanı sağlar.
public struct MotionOutbox: Sendable {
    public enum Completion: Equatable, Sendable {
        case stale, idle, sendLatest
    }

    private var pending: WatchPacket?
    private var scheduled = false
    private var inFlightSequence: UInt64?
    private var lastStart = -Double.infinity

    public init() {}

    /// Yalnızca true sonucunda gönderim kuyruğuna bir iş eklenir.
    public mutating func offer(_ packet: WatchPacket, at now: Double) -> Bool {
        guard packet.kind == .motion else { return false }
        pending = packet
        return scheduleIfReady(at: now)
    }

    /// Kuyruk çalışana kadar gelen örnekler de en güncel paket seçiminde hesaba katılır.
    public mutating func take(sequence: UInt64, at now: Double) -> WatchPacket? {
        guard scheduled, var packet = pending else { return nil }
        scheduled = false
        pending = nil
        inFlightSequence = sequence
        lastStart = now
        packet.sequence = sequence
        return packet
    }

    public mutating func finish(sequence: UInt64, at now: Double) -> Completion {
        guard inFlightSequence == sequence else { return .stale }
        inFlightSequence = nil
        return scheduleIfReady(at: now) ? .sendLatest : .idle
    }

    public mutating func reset() {
        self = MotionOutbox()
    }

    private mutating func scheduleIfReady(at now: Double) -> Bool {
        guard pending != nil, !scheduled else { return false }
        let minimumInterval = inFlightSequence == nil ? 1.0 / 60.0 : 0.75
        guard now - lastStart >= minimumInterval else { return false }
        // Zaman aşımına uğrayan paketin gecikmiş yanıtı yeni paketi açamaz.
        inFlightSequence = nil
        scheduled = true
        return true
    }
}
