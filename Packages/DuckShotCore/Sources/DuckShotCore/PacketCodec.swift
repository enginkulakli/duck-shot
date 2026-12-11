import Foundation

/// WatchConnectivity üzerinden ultra-düşük ek yüklü veri aktarımı için
/// `WatchPacket`, `AimSettings` ve `PinchCalibrationProfile` kodlayıcısı (v0.4.0).
///
/// Performans optimizasyonu:
/// - Yüksek frekanslı `.motion` paketleri ~220 baytlık JSON yerine **41 baytlık sabit ikili (binary)**
///   formatta (`0xD5` başlık baytı ile) kodlanır -> Bluetooth LE / WatchConnectivity yükünü ~%80
///   azaltır ve JSONEncoder/JSONDecoder CPU/bellek tahsislerini ortadan kaldırır.
/// - Geriye dönük uyumluluk korunur: `decodePacket` hem ikili hem JSON paketleri şeffafça çözer.
public enum PacketCodec {
    private static let binaryMotionMagic: UInt8 = 0xD5
    private static let binaryMotionByteCount = 41

    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    public static func encode(_ packet: WatchPacket) throws -> Data {
        if packet.kind == .motion, packet.fireEvent == nil {
            return encodeBinaryMotion(packet)
        }
        return try encoder.encode(packet)
    }

    public static func decodePacket(from data: Data) throws -> WatchPacket {
        if data.count == binaryMotionByteCount, data.first == binaryMotionMagic {
            return decodeBinaryMotion(from: data)
        }
        return try decoder.decode(WatchPacket.self, from: data)
    }

    public static func encodeSettings(_ settings: AimSettings) throws -> Data {
        try encoder.encode(settings)
    }

    public static func decodeSettings(from data: Data) throws -> AimSettings {
        try decoder.decode(AimSettings.self, from: data)
    }

    public static func encodeCalibrationProfile(_ profile: PinchCalibrationProfile) throws -> Data {
        try encoder.encode(profile)
    }

    public static func decodeCalibrationProfile(from data: Data) throws -> PinchCalibrationProfile {
        try decoder.decode(PinchCalibrationProfile.self, from: data)
    }

    // MARK: - 41 Baytlık Kompakt İkili Hareket Paketi

    private static func encodeBinaryMotion(_ packet: WatchPacket) -> Data {
        var data = Data(capacity: binaryMotionByteCount)
        data.append(binaryMotionMagic) // 1 bayt
        appendUInt32(UInt32(truncatingIfNeeded: packet.sequence), to: &data) // 4 bayt
        appendDouble(packet.sentTimestamp, to: &data) // 8 bayt
        appendFloat(Float(packet.sensorFrequencyHz), to: &data) // 4 bayt
        appendFloat(Float(packet.sensorProcessingMs ?? 0), to: &data) // 4 bayt
        appendFloat(Float(packet.aimPoint?.x ?? 0.5), to: &data) // 4 bayt
        appendFloat(Float(packet.aimPoint?.y ?? 0.5), to: &data) // 4 bayt
        appendFloat(Float(packet.gyro?.x ?? 0), to: &data) // 4 bayt
        appendFloat(Float(packet.gyro?.y ?? 0), to: &data) // 4 bayt
        appendFloat(Float(packet.gyro?.z ?? 0), to: &data) // 4 bayt
        return data
    }

    private static func decodeBinaryMotion(from data: Data) -> WatchPacket {
        let seq = UInt64(readUInt32(from: data, offset: 1))
        let ts = readDouble(from: data, offset: 5)
        let hz = Double(readFloat(from: data, offset: 13))
        let procMs = Double(readFloat(from: data, offset: 17))
        let aimX = Double(readFloat(from: data, offset: 21))
        let aimY = Double(readFloat(from: data, offset: 25))
        let gx = Double(readFloat(from: data, offset: 29))
        let gy = Double(readFloat(from: data, offset: 33))
        let gz = Double(readFloat(from: data, offset: 37))

        return WatchPacket(
            kind: .motion,
            sequence: seq,
            sentTimestamp: ts,
            sensorFrequencyHz: hz,
            sensorProcessingMs: procMs,
            aimPoint: NormalizedPoint(x: aimX, y: aimY),
            gyro: Vector3(x: gx, y: gy, z: gz)
        )
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendFloat(_ value: Float, to data: inout Data) {
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }

    private static func appendDouble(_ value: Double, to data: inout Data) {
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }

    private static func readUInt32(from data: Data, offset: Int) -> UInt32 {
        var raw: UInt32 = 0
        _ = withUnsafeMutableBytes(of: &raw) { dst in
            data.copyBytes(to: dst, from: offset..<(offset + 4))
        }
        return UInt32(littleEndian: raw)
    }

    private static func readFloat(from data: Data, offset: Int) -> Float {
        let bits = readUInt32(from: data, offset: offset)
        return Float(bitPattern: bits)
    }

    private static func readDouble(from data: Data, offset: Int) -> Double {
        var raw: UInt64 = 0
        _ = withUnsafeMutableBytes(of: &raw) { dst in
            data.copyBytes(to: dst, from: offset..<(offset + 8))
        }
        return Double(bitPattern: UInt64(littleEndian: raw))
    }
}
