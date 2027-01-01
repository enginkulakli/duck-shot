import Foundation

/// Sabit bir koşu boyunca aynı bileşenler açık kalır. Ayarlar cihaza özeldir.
public struct PerformanceOptions: Codable, Equatable, Sendable {
    public var watch = true
    public var sensors = true
    public var graphics = true
    public var effects = true
    public var ui = true
    public var haptics = true
    public var diagnostics = true

    public init() {}

    private static let key = "com.duckshot.performance.options.v1"

    public static func saved(in defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: key),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return saved
    }

    public func save(in defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    public static let current = saved(in: .standard).applying(ProcessInfo.processInfo.arguments)

    /// Xcode Run/Profile argümanları kalıcı tercihleri değiştirmez.
    public func applying(_ arguments: [String]) -> Self {
        var result = self
        for argument in arguments {
            switch argument {
            case "-DSDisableWatch": result.watch = false
            case "-DSDisableSensors": result.sensors = false
            case "-DSDisableGraphics": result.graphics = false
            case "-DSDisableEffects": result.effects = false
            case "-DSDisableUI": result.ui = false
            case "-DSDisableHaptics": result.haptics = false
            case "-DSDisableDiagnostics": result.diagnostics = false
            default: break
            }
        }
        return result
    }

    public var disabledNames: [String] {
        var names: [String] = []
        if !watch { names.append("Bağlantı") }
        if !sensors { names.append("Sensör") }
        if !graphics { names.append("Grafikler") }
        if !effects { names.append("Efektler") }
        if !ui { names.append("Arayüz") }
        if !haptics { names.append("Titreşim") }
        if !diagnostics { names.append("Tanılama") }
        return names
    }
}
