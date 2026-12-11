import SpriteKit
import UIKit

/// Önceden yüklenmiş ve GPU'da önbelleğe alınmış tüm çizgi film dokuları.
struct CartoonAssetBundle {
    let loadedFromAtlas: Bool
    let skyTexture: SKTexture
    let sunTexture: SKTexture
    let cloudTextures: [SKTexture]
    let hillsTexture: SKTexture
    let grassTexture: SKTexture
    let pineTreeTexture: SKTexture
    let oakTreeTexture: SKTexture
    let duckFlyFrames: [[SKTexture]]   // 3 renk varyantı x 4 kanat çırpma karesi
    let duckHitTextures: [SKTexture]   // 3 renk varyantı vurulmuş şaşkın kare
    let foxMascotTexture: SKTexture
    let speechBubbleTexture: SKTexture
    let crosshairNormalTexture: SKTexture
    let crosshairLockedTexture: SKTexture
    let featherTexture: SKTexture
    let hitBurstTexture: SKTexture
    let missRingTexture: SKTexture
}

/// Önceden derlenmiş Xcode `CartoonSprites.spriteatlas` Texture Atlas'ını asenkron olarak
/// ön yükleyen ve önbelleğe alan varlık yöneticisi (v0.4.1).
///
/// v0.4.0 -> v0.4.1 Kritik Performans Düzeltmesi:
/// - v0.4.0'da `init()` içinde 25+ adet CoreGraphics bitmap ana iş parçacığında senkron çiziliyor
///   ve her `didChangeSize` olayında dev tepe/çimen bitmapleri tekrar çiziliyordu (açılışta 1 FPS).
/// - v0.4.1'de tüm 30 çizgi film varlığı derleme zamanında paketlenen `CartoonSprites.spriteatlas`
///   içinden `SKTextureAtlas.preload` ile **asenkron** yüklenir ve tek seferde önbelleğe alınır.
/// - Çalışma anında hiçbir bitmap tekrar oluşturulmaz ve ana iş parçacığı asla bloke edilmez.
final class CartoonAssetFactory {
    static let shared = CartoonAssetFactory()

    private let lock = NSLock()
    private var cachedBundle: CartoonAssetBundle?
    private var isLoading = false
    private var pendingCompletions: [(CartoonAssetBundle) -> Void] = []

    private init() {}

    /// Önbellekte hazır varsa anında döndürür; yoksa nil döner (ana thread'i bloke etmez).
    var readyBundle: CartoonAssetBundle? {
        lock.lock()
        defer { lock.unlock() }
        return cachedBundle
    }

    /// Texture Atlas'ı asenkron ön yükler ve tamamlandığında ana iş parçacığında bildirir.
    func preloadAsync(completion: @escaping (CartoonAssetBundle) -> Void) {
        lock.lock()
        if let cached = cachedBundle {
            lock.unlock()
            DispatchQueue.main.async { completion(cached) }
            return
        }
        pendingCompletions.append(completion)
        if isLoading {
            lock.unlock()
            return
        }
        isLoading = true
        lock.unlock()

        let signpost = PerformanceProfiler.shared.beginAtlasPreload()

        // Atlas kontrolü ve ön yükleme arka planda başlatılır.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let atlas = SKTextureAtlas(named: "CartoonSprites")
            let hasAtlasAssets = !atlas.textureNames.isEmpty

            if hasAtlasAssets {
                atlas.preload { [weak self] in
                    let bundle = Self.buildBundle(from: atlas)
                    PerformanceProfiler.shared.endAtlasPreload(signpost, fromAtlas: true)
                    self?.finishLoading(bundle: bundle)
                }
            } else {
                // Yedek güvenlik ağı (yalnızca atlas bulunamazsa arka planda 1 kez hafif doku üretir).
                let fallback = Self.buildLightweightFallbackBundle()
                let allTextures = Self.collectTextures(from: fallback)
                SKTexture.preload(allTextures) { [weak self] in
                    PerformanceProfiler.shared.endAtlasPreload(signpost, fromAtlas: false)
                    self?.finishLoading(bundle: fallback)
                }
            }
        }
    }

    private func finishLoading(bundle: CartoonAssetBundle) {
        lock.lock()
        cachedBundle = bundle
        isLoading = false
        let callbacks = pendingCompletions
        pendingCompletions.removeAll()
        lock.unlock()

        DispatchQueue.main.async {
            for cb in callbacks {
                cb(bundle)
            }
        }
    }

    private static func buildBundle(from atlas: SKTextureAtlas) -> CartoonAssetBundle {
        func tex(_ name: String) -> SKTexture {
            let t = atlas.textureNamed(name)
            t.filteringMode = .linear
            return t
        }

        let duckFlyFrames: [[SKTexture]] = (0..<3).map { v in
            (0..<4).map { p in tex("duck_\(v)_fly_\(p)") }
        }
        let duckHitTextures: [SKTexture] = (0..<3).map { v in
            tex("duck_\(v)_hit")
        }

        return CartoonAssetBundle(
            loadedFromAtlas: true,
            skyTexture: tex("sky_gradient"),
            sunTexture: tex("sun_glow"),
            cloudTextures: [tex("cloud_0"), tex("cloud_1")],
            hillsTexture: tex("hills_backdrop"),
            grassTexture: tex("grass_foreground"),
            pineTreeTexture: tex("pine_tree"),
            oakTreeTexture: tex("oak_tree"),
            duckFlyFrames: duckFlyFrames,
            duckHitTextures: duckHitTextures,
            foxMascotTexture: tex("fox_mascot"),
            speechBubbleTexture: tex("speech_bubble"),
            crosshairNormalTexture: tex("crosshair_normal"),
            crosshairLockedTexture: tex("crosshair_locked"),
            featherTexture: tex("feather"),
            hitBurstTexture: tex("hit_burst"),
            missRingTexture: tex("miss_ring")
        )
    }

    private static func collectTextures(from b: CartoonAssetBundle) -> [SKTexture] {
        var list: [SKTexture] = [
            b.skyTexture, b.sunTexture, b.hillsTexture, b.grassTexture,
            b.pineTreeTexture, b.oakTreeTexture, b.foxMascotTexture,
            b.speechBubbleTexture, b.crosshairNormalTexture, b.crosshairLockedTexture,
            b.featherTexture, b.hitBurstTexture, b.missRingTexture
        ]
        list.append(contentsOf: b.cloudTextures)
        list.append(contentsOf: b.duckHitTextures)
        for frames in b.duckFlyFrames {
            list.append(contentsOf: frames)
        }
        return list
    }

    /// Yalnızca `.spriteatlas` eksikse arka plan thread'inde çalışan hafif yedek üretici.
    private static func buildLightweightFallbackBundle() -> CartoonAssetBundle {
        func solid(_ color: UIColor, size: CGSize, circle: Bool = false) -> SKTexture {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            let renderer = UIGraphicsImageRenderer(size: size, format: format)
            let img = renderer.image { ctx in
                color.setFill()
                if circle {
                    ctx.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
                } else {
                    ctx.cgContext.fill(CGRect(origin: .zero, size: size))
                }
            }
            return SKTexture(image: img)
        }

        let d0 = solid(.systemTeal, size: CGSize(width: 48, height: 36), circle: true)
        let d1 = solid(.brown, size: CGSize(width: 48, height: 36), circle: true)
        let d2 = solid(.systemYellow, size: CGSize(width: 48, height: 36), circle: true)
        return CartoonAssetBundle(
            loadedFromAtlas: false,
            skyTexture: solid(UIColor(red: 0.42, green: 0.76, blue: 0.98, alpha: 1), size: CGSize(width: 16, height: 64)),
            sunTexture: solid(.yellow, size: CGSize(width: 48, height: 48), circle: true),
            cloudTextures: [solid(.white, size: CGSize(width: 64, height: 32), circle: true)],
            hillsTexture: solid(UIColor(red: 0.32, green: 0.72, blue: 0.34, alpha: 1), size: CGSize(width: 64, height: 32)),
            grassTexture: solid(UIColor(red: 0.18, green: 0.56, blue: 0.22, alpha: 1), size: CGSize(width: 64, height: 32)),
            pineTreeTexture: solid(UIColor(red: 0.14, green: 0.48, blue: 0.22, alpha: 1), size: CGSize(width: 32, height: 48)),
            oakTreeTexture: solid(UIColor(red: 0.22, green: 0.62, blue: 0.26, alpha: 1), size: CGSize(width: 40, height: 48), circle: true),
            duckFlyFrames: [[d0, d0, d0, d0], [d1, d1, d1, d1], [d2, d2, d2, d2]],
            duckHitTextures: [d0, d1, d2],
            foxMascotTexture: solid(.orange, size: CGSize(width: 48, height: 48), circle: true),
            speechBubbleTexture: solid(.white, size: CGSize(width: 120, height: 30)),
            crosshairNormalTexture: solid(.red, size: CGSize(width: 32, height: 32), circle: true),
            crosshairLockedTexture: solid(.green, size: CGSize(width: 32, height: 32), circle: true),
            featherTexture: solid(.white, size: CGSize(width: 10, height: 6), circle: true),
            hitBurstTexture: solid(.yellow, size: CGSize(width: 32, height: 32), circle: true),
            missRingTexture: solid(.white, size: CGSize(width: 24, height: 24), circle: true)
        )
    }
}
