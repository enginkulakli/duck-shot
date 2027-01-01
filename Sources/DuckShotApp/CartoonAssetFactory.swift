import SpriteKit
import UIKit

/// Birlikte yüklenen çizgi film dokuları.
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

/// Önbelleğe ve bekleyen isteklere yalnızca ana kuyruk erişir.
/// Atlasın yüklenmesini SpriteKit yönetir, sahne sonuç hazır olana dek beklemez.
@MainActor
final class CartoonAssetFactory {
    static let shared = CartoonAssetFactory()

    private var cachedBundle: CartoonAssetBundle?
    private var pendingCompletions: [(CartoonAssetBundle) -> Void] = []

    private init() {}

    func preloadAsync(completion: @escaping (CartoonAssetBundle) -> Void) {
        if let cachedBundle {
            completion(cachedBundle)
            return
        }
        pendingCompletions.append(completion)
        guard pendingCompletions.count == 1 else { return }

        let signpost = PerformanceProfiler.shared.beginAtlasPreload()
        SKTextureAtlas.preloadTextureAtlasesNamed(["CartoonSprites"]) { error, atlases in
            if error == nil, let atlas = atlases.first, !atlas.textureNames.isEmpty {
                let bundle = Self.buildBundle(from: atlas)
                PerformanceProfiler.shared.endAtlasPreload(signpost, fromAtlas: true)
                DispatchQueue.main.async { self.finishLoading(bundle) }
            } else {
                DispatchQueue.global(qos: .userInitiated).async {
                    let fallback = Self.buildLightweightFallbackBundle()
                    SKTexture.preload(Self.collectTextures(from: fallback)) {
                        PerformanceProfiler.shared.endAtlasPreload(signpost, fromAtlas: false)
                        DispatchQueue.main.async { self.finishLoading(fallback) }
                    }
                }
            }
        }
    }

    private func finishLoading(_ bundle: CartoonAssetBundle) {
        cachedBundle = bundle
        let callbacks = pendingCompletions
        pendingCompletions.removeAll()
        for callback in callbacks { callback(bundle) }
    }

    private nonisolated static func buildBundle(from atlas: SKTextureAtlas) -> CartoonAssetBundle {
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

    private nonisolated static func collectTextures(from b: CartoonAssetBundle) -> [SKTexture] {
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
    private nonisolated static func buildLightweightFallbackBundle() -> CartoonAssetBundle {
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
