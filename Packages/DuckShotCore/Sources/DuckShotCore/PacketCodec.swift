import Foundation

/// WatchConnectivity üzerinden düşük ek yüklü veri aktarımı için
/// `WatchPacket`, `AimSettings` ve `PinchCalibrationProfile` kodlama/çözme yardımcısı.
public enum PacketCodec {
    private static let encoder = JSONEncoder()
    private static let decoder = JSONDecoder()

    public static func encode(_ packet: WatchPacket) throws -> Data {
        try encoder.encode(packet)
    }

    public static func decodePacket(from data: Data) throws -> WatchPacket {
        try decoder.decode(WatchPacket.self, from: data)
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
}
