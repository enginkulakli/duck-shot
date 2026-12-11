import SpriteKit
import UIKit

/// Tüm özgün çizgi film (cartoon) görsellerini tek seferde CoreGraphics ile ön-işleyip
/// `SKTexture` olarak önbelleğe alan fabrika.
///
/// Performans avantajı:
/// - `SKShapeNode` her karede CPU'da CGPath tessellation yapar; önceden üretilmiş `SKTexture`
///   ve `SKSpriteNode` kullanımı GPU batch çizimi sağlar ve iPhone 15 Pro'da kararlı 60 FPS sunar.
/// - %100 özgün çizimlerdir; hiçbir telifli görsel içermez.
final class CartoonAssetFactory {
    static let shared = CartoonAssetFactory()

    let skyTexture: SKTexture
    let sunTexture: SKTexture
    let cloudTextures: [SKTexture]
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

    private init() {
        skyTexture = Self.renderSkyTexture()
        sunTexture = Self.renderSunTexture()
        cloudTextures = [Self.renderCloudTexture(style: 0), Self.renderCloudTexture(style: 1)]
        pineTreeTexture = Self.renderPineTreeTexture()
        oakTreeTexture = Self.renderOakTreeTexture()
        duckFlyFrames = (0..<3).map { variant in
            (0..<4).map { frame in Self.renderDuckTexture(variant: variant, wingPhase: frame, isHit: false) }
        }
        duckHitTextures = (0..<3).map { variant in
            Self.renderDuckTexture(variant: variant, wingPhase: 0, isHit: true)
        }
        foxMascotTexture = Self.renderOriginalFoxMascotTexture()
        speechBubbleTexture = Self.renderSpeechBubbleTexture()
        crosshairNormalTexture = Self.renderCrosshairTexture(locked: false)
        crosshairLockedTexture = Self.renderCrosshairTexture(locked: true)
        featherTexture = Self.renderFeatherTexture()
        hitBurstTexture = Self.renderHitBurstTexture()
        missRingTexture = Self.renderMissRingTexture()
    }

    /// Ekran genişliğine uygun katmanlı çimenlik ve kır çiçekleri dokusu üretir.
    func makeGrassForegroundTexture(width: CGFloat, height: CGFloat) -> SKTexture {
        let w = max(width, 320)
        let h = max(height, 60)
        return Self.renderTexture(size: CGSize(width: w, height: h)) { ctx, rect in
            // Ana zengin yeşil gradyan
            let colors = [
                UIColor(red: 0.25, green: 0.69, blue: 0.26, alpha: 1.0).cgColor,
                UIColor(red: 0.13, green: 0.45, blue: 0.17, alpha: 1.0).cgColor
            ]
            let space = CGColorSpaceCreateDeviceRGB()
            if let grad = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 1]) {
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: 0, y: 14),
                    end: CGPoint(x: 0, y: rect.height),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }

            // Üst kenarda çizgi film çimen bıçakları (dalgalı silüet)
            let bladePath = UIBezierPath()
            bladePath.move(to: CGPoint(x: 0, y: rect.height))
            bladePath.addLine(to: CGPoint(x: 0, y: 20))
            let step: CGFloat = 18
            var x: CGFloat = 0
            var idx = 0
            while x < rect.width + step {
                let tipY: CGFloat = (idx % 3 == 0) ? 4 : ((idx % 2 == 0) ? 10 : 7)
                bladePath.addQuadCurve(
                    to: CGPoint(x: x + step * 0.5, y: tipY),
                    controlPoint: CGPoint(x: x + step * 0.2, y: tipY + 6)
                )
                bladePath.addQuadCurve(
                    to: CGPoint(x: x + step, y: 20),
                    controlPoint: CGPoint(x: x + step * 0.8, y: tipY + 8)
                )
                x += step
                idx += 1
            }
            bladePath.addLine(to: CGPoint(x: rect.width, y: rect.height))
            bladePath.close()

            UIColor(red: 0.22, green: 0.64, blue: 0.24, alpha: 1.0).setFill()
            bladePath.fill()
            UIColor(red: 0.11, green: 0.36, blue: 0.13, alpha: 0.85).setStroke()
            bladePath.lineWidth = 2.0
            bladePath.stroke()

            // Koyu ön çimen tutamları ve minik kır çiçekleri
            var fx: CGFloat = 34
            var flowerIdx = 0
            while fx < rect.width - 24 {
                let fy = rect.height * (0.42 + CGFloat((flowerIdx * 17) % 35) / 100.0)
                // Çimen tutamı
                let tuft = UIBezierPath()
                tuft.move(to: CGPoint(x: fx - 6, y: fy + 10))
                tuft.addQuadCurve(to: CGPoint(x: fx - 12, y: fy - 4), controlPoint: CGPoint(x: fx - 6, y: fy))
                tuft.move(to: CGPoint(x: fx, y: fy + 10))
                tuft.addQuadCurve(to: CGPoint(x: fx + 2, y: fy - 8), controlPoint: CGPoint(x: fx + 1, y: fy))
                tuft.move(to: CGPoint(x: fx + 6, y: fy + 10))
                tuft.addQuadCurve(to: CGPoint(x: fx + 13, y: fy - 3), controlPoint: CGPoint(x: fx + 9, y: fy + 1))
                UIColor(red: 0.10, green: 0.38, blue: 0.13, alpha: 0.75).setStroke()
                tuft.lineWidth = 2.2
                tuft.lineCapStyle = .round
                tuft.stroke()

                // Her 2 tutamda bir minik çizgi film çiçeği
                if flowerIdx % 2 == 0 {
                    let petalColor = (flowerIdx % 4 == 0)
                        ? UIColor(red: 1.0, green: 0.94, blue: 0.45, alpha: 1.0)
                        : UIColor(white: 0.99, alpha: 0.95)
                    petalColor.setFill()
                    for angle in stride(from: 0.0, to: Double.pi * 2.0, by: Double.pi / 2.5) {
                        let px = fx + CGFloat(cos(angle)) * 4.5
                        let py = fy - 4 + CGFloat(sin(angle)) * 4.5
                        ctx.fillEllipse(in: CGRect(x: px - 2.6, y: py - 2.6, width: 5.2, height: 5.2))
                    }
                    UIColor(red: 0.98, green: 0.65, blue: 0.12, alpha: 1.0).setFill()
                    ctx.fillEllipse(in: CGRect(x: fx - 2.5, y: fy - 6.5, width: 5.0, height: 5.0))
                }

                fx += 68
                flowerIdx += 1
            }
        }
    }

    /// Uzak dağlar ve yumuşak tepelerden oluşan çizgi film arka plan katmanı.
    func makeHillsBackdropTexture(width: CGFloat, height: CGFloat) -> SKTexture {
        let w = max(width, 320)
        let h = max(height, 120)
        return Self.renderTexture(size: CGSize(width: w, height: h)) { _, rect in
            // Uzak mavi-yeşil dağ silüeti
            let mountain = UIBezierPath()
            mountain.move(to: CGPoint(x: 0, y: rect.height))
            mountain.addLine(to: CGPoint(x: 0, y: rect.height * 0.56))
            mountain.addQuadCurve(
                to: CGPoint(x: rect.width * 0.28, y: rect.height * 0.48),
                controlPoint: CGPoint(x: rect.width * 0.14, y: rect.height * 0.10)
            )
            mountain.addQuadCurve(
                to: CGPoint(x: rect.width * 0.64, y: rect.height * 0.52),
                controlPoint: CGPoint(x: rect.width * 0.46, y: rect.height * 0.06)
            )
            mountain.addQuadCurve(
                to: CGPoint(x: rect.width, y: rect.height * 0.44),
                controlPoint: CGPoint(x: rect.width * 0.84, y: rect.height * 0.14)
            )
            mountain.addLine(to: CGPoint(x: rect.width, y: rect.height))
            mountain.close()
            UIColor(red: 0.44, green: 0.72, blue: 0.74, alpha: 0.72).setFill()
            mountain.fill()

            // Orta katman yuvarlak yeşil tepeler
            let hill = UIBezierPath()
            hill.move(to: CGPoint(x: 0, y: rect.height))
            hill.addLine(to: CGPoint(x: 0, y: rect.height * 0.66))
            hill.addQuadCurve(
                to: CGPoint(x: rect.width * 0.46, y: rect.height * 0.68),
                controlPoint: CGPoint(x: rect.width * 0.22, y: rect.height * 0.30)
            )
            hill.addQuadCurve(
                to: CGPoint(x: rect.width, y: rect.height * 0.62),
                controlPoint: CGPoint(x: rect.width * 0.75, y: rect.height * 0.26)
            )
            hill.addLine(to: CGPoint(x: rect.width, y: rect.height))
            hill.close()
            UIColor(red: 0.34, green: 0.74, blue: 0.36, alpha: 1.0).setFill()
            hill.fill()
            UIColor(red: 0.22, green: 0.54, blue: 0.24, alpha: 0.7).setStroke()
            hill.lineWidth = 2.5
            hill.stroke()
        }
    }

    // MARK: - Statik Ön Yüklenen Çizgi Film Dokuları

    private static func renderTexture(
        size: CGSize,
        scale: CGFloat = 2.0,
        draw: (CGContext, CGRect) -> Void
    ) -> SKTexture {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { rendererCtx in
            let rect = CGRect(origin: .zero, size: size)
            draw(rendererCtx.cgContext, rect)
        }
        let tex = SKTexture(image: image)
        tex.filteringMode = .linear
        return tex
    }

    private static func renderSkyTexture() -> SKTexture {
        renderTexture(size: CGSize(width: 64, height: 256), scale: 1.0) { ctx, rect in
            let colors = [
                UIColor(red: 0.22, green: 0.59, blue: 0.94, alpha: 1.0).cgColor,
                UIColor(red: 0.52, green: 0.82, blue: 0.99, alpha: 1.0).cgColor,
                UIColor(red: 0.86, green: 0.95, blue: 1.00, alpha: 1.0).cgColor
            ]
            let space = CGColorSpaceCreateDeviceRGB()
            if let grad = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0.0, 0.58, 1.0]) {
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: 0, y: rect.height),
                    options: []
                )
            }
        }
    }

    private static func renderSunTexture() -> SKTexture {
        renderTexture(size: CGSize(width: 120, height: 120)) { ctx, rect in
            let center = CGPoint(x: rect.midX, y: rect.midY)
            // Dış sıcak hale
            UIColor(red: 1.0, green: 0.94, blue: 0.55, alpha: 0.28).setFill()
            ctx.fillEllipse(in: rect.insetBy(dx: 4, dy: 4))
            UIColor(red: 1.0, green: 0.92, blue: 0.42, alpha: 0.48).setFill()
            ctx.fillEllipse(in: rect.insetBy(dx: 16, dy: 16))
            // Ana güneş diski
            UIColor(red: 1.0, green: 0.86, blue: 0.24, alpha: 1.0).setFill()
            ctx.fillEllipse(in: rect.insetBy(dx: 28, dy: 28))
            UIColor(red: 0.96, green: 0.68, blue: 0.10, alpha: 0.9).setStroke()
            ctx.setLineWidth(2.5)
            ctx.strokeEllipse(in: rect.insetBy(dx: 28, dy: 28))
            // Parlak çizgi film yansıması
            UIColor(white: 1.0, alpha: 0.55).setFill()
            ctx.fillEllipse(in: CGRect(x: center.x - 16, y: center.y - 18, width: 16, height: 10))
        }
    }

    private static func renderCloudTexture(style: Int) -> SKTexture {
        let size = style == 0 ? CGSize(width: 128, height: 64) : CGSize(width: 104, height: 54)
        return renderTexture(size: size) { ctx, rect in
            // Alt mavi-gri yumuşak gölge
            UIColor(red: 0.80, green: 0.90, blue: 0.97, alpha: 0.92).setFill()
            let base = UIBezierPath(
                roundedRect: CGRect(x: 12, y: rect.height * 0.44, width: rect.width - 24, height: rect.height * 0.42),
                cornerRadius: 14
            )
            base.fill()

            // Kabarık beyaz bulut küreleri
            let puffs: [CGRect] = style == 0
                ? [
                    CGRect(x: 10, y: 20, width: 38, height: 34),
                    CGRect(x: 34, y: 8, width: 50, height: 46),
                    CGRect(x: 72, y: 18, width: 42, height: 36)
                ]
                : [
                    CGRect(x: 10, y: 16, width: 34, height: 30),
                    CGRect(x: 32, y: 6, width: 42, height: 38),
                    CGRect(x: 62, y: 16, width: 32, height: 28)
                ]
            UIColor(white: 1.0, alpha: 0.96).setFill()
            for p in puffs {
                ctx.fillEllipse(in: p)
            }
            // Üst parlak kenar vurgusu
            UIColor(red: 0.65, green: 0.80, blue: 0.92, alpha: 0.45).setStroke()
            ctx.setLineWidth(1.6)
            base.stroke()
        }
    }

    private static func renderPineTreeTexture() -> SKTexture {
        renderTexture(size: CGSize(width: 96, height: 144)) { _, rect in
            let ink = UIColor(red: 0.10, green: 0.22, blue: 0.12, alpha: 0.92)

            // Gövde
            let trunk = UIBezierPath(
                roundedRect: CGRect(x: rect.midX - 9, y: rect.height - 38, width: 18, height: 36),
                cornerRadius: 4
            )
            UIColor(red: 0.47, green: 0.29, blue: 0.16, alpha: 1.0).setFill()
            trunk.fill()
            ink.setStroke()
            trunk.lineWidth = 2.2
            trunk.stroke()

            // 3 katmanlı çizgi film çam yaprakları
            let tiers: [(CGFloat, CGFloat, CGFloat, UIColor)] = [
                (rect.height - 32, 44, 46, UIColor(red: 0.14, green: 0.46, blue: 0.22, alpha: 1.0)),
                (rect.height - 62, 36, 44, UIColor(red: 0.18, green: 0.56, blue: 0.26, alpha: 1.0)),
                (rect.height - 92, 26, 42, UIColor(red: 0.24, green: 0.66, blue: 0.30, alpha: 1.0))
            ]
            for (baseY, halfW, h, color) in tiers {
                let p = UIBezierPath()
                p.move(to: CGPoint(x: rect.midX, y: baseY - h))
                p.addQuadCurve(
                    to: CGPoint(x: rect.midX + halfW, y: baseY),
                    controlPoint: CGPoint(x: rect.midX + halfW * 0.5, y: baseY - h * 0.35)
                )
                p.addQuadCurve(
                    to: CGPoint(x: rect.midX - halfW, y: baseY),
                    controlPoint: CGPoint(x: rect.midX, y: baseY + 6)
                )
                p.addQuadCurve(
                    to: CGPoint(x: rect.midX, y: baseY - h),
                    controlPoint: CGPoint(x: rect.midX - halfW * 0.5, y: baseY - h * 0.35)
                )
                p.close()
                color.setFill()
                p.fill()
                ink.setStroke()
                p.lineWidth = 2.4
                p.stroke()
            }
        }
    }

    private static func renderOakTreeTexture() -> SKTexture {
        renderTexture(size: CGSize(width: 120, height: 148)) { ctx, rect in
            let ink = UIColor(red: 0.14, green: 0.24, blue: 0.12, alpha: 0.9)

            // Gövde ve dallar
            let trunk = UIBezierPath()
            trunk.move(to: CGPoint(x: rect.midX - 12, y: rect.height - 2))
            trunk.addQuadCurve(to: CGPoint(x: rect.midX - 8, y: rect.height - 64), controlPoint: CGPoint(x: rect.midX - 9, y: rect.height - 32))
            trunk.addLine(to: CGPoint(x: rect.midX + 8, y: rect.height - 64))
            trunk.addQuadCurve(to: CGPoint(x: rect.midX + 12, y: rect.height - 2), controlPoint: CGPoint(x: rect.midX + 9, y: rect.height - 32))
            trunk.close()
            UIColor(red: 0.52, green: 0.33, blue: 0.18, alpha: 1.0).setFill()
            trunk.fill()
            ink.setStroke()
            trunk.lineWidth = 2.4
            trunk.stroke()

            // Koyu arka yaprak gölgesi
            UIColor(red: 0.15, green: 0.49, blue: 0.21, alpha: 1.0).setFill()
            let backCircles = [
                CGRect(x: 12, y: 34, width: 52, height: 50),
                CGRect(x: 56, y: 34, width: 52, height: 50),
                CGRect(x: 32, y: 12, width: 56, height: 54)
            ]
            for c in backCircles {
                ctx.fillEllipse(in: c)
                ink.setStroke()
                ctx.setLineWidth(2.4)
                ctx.strokeEllipse(in: c)
            }

            // Ön parlak yaprak vurguları
            UIColor(red: 0.28, green: 0.69, blue: 0.30, alpha: 1.0).setFill()
            ctx.fillEllipse(in: CGRect(x: 20, y: 36, width: 42, height: 38))
            ctx.fillEllipse(in: CGRect(x: 56, y: 36, width: 42, height: 38))
            ctx.fillEllipse(in: CGRect(x: 36, y: 16, width: 46, height: 42))

            UIColor(red: 0.46, green: 0.82, blue: 0.38, alpha: 0.7).setFill()
            ctx.fillEllipse(in: CGRect(x: 42, y: 20, width: 24, height: 16))
        }
    }

    /// Özgün çizgi film ördeği (4 kare kanat çırpma + şaşkın vurulma karesi).
    private static func renderDuckTexture(variant: Int, wingPhase: Int, isHit: Bool) -> SKTexture {
        renderTexture(size: CGSize(width: 96, height: 76)) { ctx, _ in
            let ink = UIColor(red: 0.11, green: 0.13, blue: 0.16, alpha: 1.0)

            let bodyPalette: [(body: UIColor, belly: UIColor, head: UIColor, wing: UIColor)] = [
                // 0: Klasik Yeşilbaş çizgi film ördeği
                (
                    UIColor(red: 0.26, green: 0.56, blue: 0.68, alpha: 1.0),
                    UIColor(red: 0.82, green: 0.90, blue: 0.94, alpha: 1.0),
                    UIColor(red: 0.11, green: 0.55, blue: 0.34, alpha: 1.0),
                    UIColor(red: 0.18, green: 0.42, blue: 0.55, alpha: 1.0)
                ),
                // 1: Kestane orman ördeği
                (
                    UIColor(red: 0.64, green: 0.38, blue: 0.22, alpha: 1.0),
                    UIColor(red: 0.95, green: 0.86, blue: 0.74, alpha: 1.0),
                    UIColor(red: 0.45, green: 0.22, blue: 0.14, alpha: 1.0),
                    UIColor(red: 0.50, green: 0.27, blue: 0.15, alpha: 1.0)
                ),
                // 2: Altın bonus ördek (+150 puan)
                (
                    UIColor(red: 0.95, green: 0.72, blue: 0.16, alpha: 1.0),
                    UIColor(red: 1.00, green: 0.95, blue: 0.72, alpha: 1.0),
                    UIColor(red: 0.99, green: 0.82, blue: 0.20, alpha: 1.0),
                    UIColor(red: 0.82, green: 0.54, blue: 0.08, alpha: 1.0)
                )
            ]
            let pal = bodyPalette[variant % bodyPalette.count]

            // Arka kanat (derinlik için)
            if !isHit {
                let backWingY: CGFloat = [14, 24, 48, 28][wingPhase % 4]
                let backWing = UIBezierPath()
                backWing.move(to: CGPoint(x: 42, y: 36))
                backWing.addQuadCurve(to: CGPoint(x: 24, y: backWingY), controlPoint: CGPoint(x: 40, y: (36 + backWingY) * 0.5))
                backWing.addQuadCurve(to: CGPoint(x: 54, y: 36), controlPoint: CGPoint(x: 46, y: backWingY + 6))
                backWing.close()
                pal.wing.withAlphaComponent(0.75).setFill()
                backWing.fill()
                ink.setStroke()
                backWing.lineWidth = 2.0
                backWing.stroke()
            }

            // Kuyruk tüyleri
            let tail = UIBezierPath()
            tail.move(to: CGPoint(x: 24, y: 40))
            tail.addLine(to: CGPoint(x: 8, y: 32))
            tail.addLine(to: CGPoint(x: 15, y: 42))
            tail.addLine(to: CGPoint(x: 10, y: 49))
            tail.addLine(to: CGPoint(x: 26, y: 48))
            tail.close()
            pal.body.setFill()
            tail.fill()
            ink.setStroke()
            tail.lineWidth = 2.2
            tail.stroke()

            // Gövde
            let bodyRect = CGRect(x: 20, y: 30, width: 48, height: 26)
            let body = UIBezierPath(ovalIn: bodyRect)
            pal.body.setFill()
            body.fill()

            // Parlak karın vurgusu
            let belly = UIBezierPath(ovalIn: CGRect(x: 28, y: 42, width: 34, height: 12))
            pal.belly.setFill()
            belly.fill()

            ink.setStroke()
            body.lineWidth = 2.5
            body.stroke()

            // Beyaz boyun halkası
            let collar = UIBezierPath(roundedRect: CGRect(x: 58, y: 32, width: 7, height: 13), cornerRadius: 3)
            UIColor.white.setFill()
            collar.fill()
            ink.setStroke()
            collar.lineWidth = 1.6
            collar.stroke()

            // Baş
            let headRect = CGRect(x: 55, y: 18, width: 24, height: 22)
            let head = UIBezierPath(ovalIn: headRect)
            pal.head.setFill()
            head.fill()
            ink.setStroke()
            head.lineWidth = 2.4
            head.stroke()

            // Gaga
            let beak = UIBezierPath()
            beak.move(to: CGPoint(x: 76, y: 27))
            beak.addQuadCurve(to: CGPoint(x: 92, y: isHit ? 24 : 29), controlPoint: CGPoint(x: 86, y: 24))
            beak.addQuadCurve(to: CGPoint(x: 76, y: 35), controlPoint: CGPoint(x: 87, y: 35))
            beak.close()
            UIColor(red: 1.0, green: 0.60, blue: 0.12, alpha: 1.0).setFill()
            beak.fill()
            ink.setStroke()
            beak.lineWidth = 2.1
            beak.stroke()

            // Gözler (uçarken canlı, vurulunca çizgi film çarpı/şaşkın göz)
            if isHit {
                UIColor.white.setFill()
                ctx.fillEllipse(in: CGRect(x: 64, y: 22, width: 10, height: 10))
                ink.setStroke()
                ctx.setLineWidth(2.0)
                ctx.strokeEllipse(in: CGRect(x: 64, y: 22, width: 10, height: 10))
                let xMark = UIBezierPath()
                xMark.move(to: CGPoint(x: 66.5, y: 24.5))
                xMark.addLine(to: CGPoint(x: 71.5, y: 29.5))
                xMark.move(to: CGPoint(x: 71.5, y: 24.5))
                xMark.addLine(to: CGPoint(x: 66.5, y: 29.5))
                xMark.lineWidth = 2.0
                xMark.stroke()
            } else {
                UIColor.white.setFill()
                ctx.fillEllipse(in: CGRect(x: 65, y: 23, width: 8.5, height: 8.5))
                ink.setFill()
                ctx.fillEllipse(in: CGRect(x: 68.5, y: 25, width: 4.0, height: 4.0))
                UIColor.white.setFill()
                ctx.fillEllipse(in: CGRect(x: 70.0, y: 25.6, width: 1.6, height: 1.6))
                ink.setStroke()
                ctx.setLineWidth(1.5)
                ctx.strokeEllipse(in: CGRect(x: 65, y: 23, width: 8.5, height: 8.5))
            }

            // Ön kanat (4 aşamalı akıcı kanat çırpma)
            let wingPath = UIBezierPath()
            if isHit {
                // Şaşkın açılmış kanat
                wingPath.move(to: CGPoint(x: 36, y: 40))
                wingPath.addQuadCurve(to: CGPoint(x: 18, y: 14), controlPoint: CGPoint(x: 24, y: 28))
                wingPath.addQuadCurve(to: CGPoint(x: 49, y: 38), controlPoint: CGPoint(x: 38, y: 18))
                wingPath.close()
            } else {
                let tipY: CGFloat = [10, 26, 62, 34][wingPhase % 4]
                let ctrlY: CGFloat = [14, 24, 58, 30][wingPhase % 4]
                wingPath.move(to: CGPoint(x: 34, y: 40))
                wingPath.addQuadCurve(to: CGPoint(x: 20, y: tipY), controlPoint: CGPoint(x: 26, y: ctrlY))
                wingPath.addQuadCurve(to: CGPoint(x: 52, y: 40), controlPoint: CGPoint(x: 42, y: tipY + (tipY < 40 ? 8 : -8)))
                wingPath.close()
            }
            pal.wing.setFill()
            wingPath.fill()
            ink.setStroke()
            wingPath.lineWidth = 2.4
            wingPath.lineJoinStyle = .round
            wingPath.stroke()
        }
    }

    /// Özgün çizgi film karakteri: Yeşil keşif şapkalı ve kırmızı fularlı "Kıkırdayan Tilki".
    private static func renderOriginalFoxMascotTexture() -> SKTexture {
        renderTexture(size: CGSize(width: 132, height: 136)) { ctx, rect in
            let ink = UIColor(red: 0.15, green: 0.09, blue: 0.06, alpha: 1.0)
            let fur = UIColor(red: 0.95, green: 0.46, blue: 0.14, alpha: 1.0)
            let furDark = UIColor(red: 0.80, green: 0.34, blue: 0.09, alpha: 1.0)
            let cream = UIColor(red: 0.99, green: 0.96, blue: 0.90, alpha: 1.0)

            // Kabarık tilki kuyruğu (sağ arkada)
            let tail = UIBezierPath()
            tail.move(to: CGPoint(x: 84, y: 118))
            tail.addQuadCurve(to: CGPoint(x: 122, y: 78), controlPoint: CGPoint(x: 120, y: 112))
            tail.addQuadCurve(to: CGPoint(x: 92, y: 90), controlPoint: CGPoint(x: 108, y: 66))
            tail.close()
            fur.setFill()
            tail.fill()
            ink.setStroke()
            tail.lineWidth = 2.6
            tail.stroke()

            // Kuyruk beyaz ucu
            let tailTip = UIBezierPath(ovalIn: CGRect(x: 105, y: 72, width: 17, height: 14))
            cream.setFill()
            tailTip.fill()

            // Gövde
            let body = UIBezierPath(ovalIn: CGRect(x: 34, y: 80, width: 64, height: 54))
            furDark.setFill()
            body.fill()
            ink.setStroke()
            body.lineWidth = 2.8
            body.stroke()

            // Kırmızı keşif fular
            let scarf = UIBezierPath(roundedRect: CGRect(x: 40, y: 82, width: 52, height: 14), cornerRadius: 7)
            UIColor(red: 0.88, green: 0.19, blue: 0.21, alpha: 1.0).setFill()
            scarf.fill()
            ink.setStroke()
            scarf.lineWidth = 2.4
            scarf.stroke()

            // Kulaklar
            for side in [-1.0, 1.0] {
                let cx = rect.midX
                let ear = UIBezierPath()
                ear.move(to: CGPoint(x: cx + side * 12, y: 42))
                ear.addLine(to: CGPoint(x: cx + side * 36, y: 14))
                ear.addLine(to: CGPoint(x: cx + side * 34, y: 54))
                ear.close()
                fur.setFill()
                ear.fill()
                ink.setStroke()
                ear.lineWidth = 2.8
                ear.lineJoinStyle = .round
                ear.stroke()

                // İç kulak kremi
                let inner = UIBezierPath()
                inner.move(to: CGPoint(x: cx + side * 18, y: 40))
                inner.addLine(to: CGPoint(x: cx + side * 31, y: 24))
                inner.addLine(to: CGPoint(x: cx + side * 29, y: 46))
                inner.close()
                cream.setFill()
                inner.fill()
            }

            // Baş (yumuşak geniş tilki silüeti)
            let head = UIBezierPath(ovalIn: CGRect(x: 28, y: 32, width: 76, height: 60))
            fur.setFill()
            head.fill()

            // Yanak krem maskesi
            let cheek = UIBezierPath(ovalIn: CGRect(x: 34, y: 56, width: 64, height: 34))
            cream.setFill()
            cheek.fill()

            ink.setStroke()
            head.lineWidth = 2.8
            head.stroke()

            // Yeşil keşif şapkası
            let hatCrown = UIBezierPath(roundedRect: CGRect(x: 42, y: 20, width: 48, height: 20), cornerRadius: 8)
            UIColor(red: 0.15, green: 0.56, blue: 0.30, alpha: 1.0).setFill()
            hatCrown.fill()
            ink.setStroke()
            hatCrown.lineWidth = 2.5
            hatCrown.stroke()

            let hatBrim = UIBezierPath(roundedRect: CGRect(x: 36, y: 34, width: 60, height: 7), cornerRadius: 3.5)
            UIColor(red: 0.10, green: 0.42, blue: 0.22, alpha: 1.0).setFill()
            hatBrim.fill()
            ink.setStroke()
            hatBrim.lineWidth = 2.0
            hatBrim.stroke()

            // Kurnaz kıkırdayan gözler (^ ^)
            for side in [-1.0, 1.0] {
                let ex = rect.midX + side * 15
                let eye = UIBezierPath()
                eye.move(to: CGPoint(x: ex - 7, y: 58))
                eye.addQuadCurve(to: CGPoint(x: ex + 7, y: 58), controlPoint: CGPoint(x: ex, y: 48))
                ink.setStroke()
                eye.lineWidth = 3.2
                eye.lineCapStyle = .round
                eye.stroke()
            }

            // Sevimli pembe yanak parıltısı
            UIColor(red: 1.0, green: 0.56, blue: 0.56, alpha: 0.45).setFill()
            ctx.fillEllipse(in: CGRect(x: 38, y: 63, width: 12, height: 7))
            ctx.fillEllipse(in: CGRect(x: 82, y: 63, width: 12, height: 7))

            // Burun ve muzip gülümseme
            ink.setFill()
            ctx.fillEllipse(in: CGRect(x: rect.midX - 6, y: 63, width: 12, height: 9))
            UIColor(white: 1.0, alpha: 0.5).setFill()
            ctx.fillEllipse(in: CGRect(x: rect.midX - 3, y: 64.5, width: 4, height: 2.5))

            let smile = UIBezierPath()
            smile.move(to: CGPoint(x: rect.midX - 11, y: 74))
            smile.addQuadCurve(to: CGPoint(x: rect.midX + 11, y: 74), controlPoint: CGPoint(x: rect.midX, y: 85))
            ink.setStroke()
            smile.lineWidth = 2.6
            smile.lineCapStyle = .round
            smile.stroke()

            // Kıkırdayan patiler (çimen üstünde tutunan)
            for px in [40.0, 76.0] {
                let paw = UIBezierPath(ovalIn: CGRect(x: px, y: 98, width: 18, height: 15))
                cream.setFill()
                paw.fill()
                ink.setStroke()
                paw.lineWidth = 2.2
                paw.stroke()
            }
        }
    }

    private static func renderSpeechBubbleTexture() -> SKTexture {
        renderTexture(size: CGSize(width: 210, height: 48)) { _, _ in
            let bubble = UIBezierPath(roundedRect: CGRect(x: 4, y: 4, width: 202, height: 34), cornerRadius: 15)
            // Alt küçük konuşma oku
            bubble.move(to: CGPoint(x: 96, y: 38))
            bubble.addLine(to: CGPoint(x: 105, y: 46))
            bubble.addLine(to: CGPoint(x: 114, y: 38))
            UIColor(white: 1.0, alpha: 0.96).setFill()
            bubble.fill()
            UIColor(red: 0.15, green: 0.18, blue: 0.22, alpha: 0.9).setStroke()
            bubble.lineWidth = 2.4
            bubble.lineJoinStyle = .round
            bubble.stroke()
        }
    }

    private static func renderCrosshairTexture(locked: Bool) -> SKTexture {
        renderTexture(size: CGSize(width: 74, height: 74)) { ctx, rect in
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let accent = locked
                ? UIColor(red: 0.15, green: 0.92, blue: 0.42, alpha: 0.98)
                : UIColor(red: 0.96, green: 0.20, blue: 0.22, alpha: 0.95)

            // Dış koyu kontrast gölge (parlak gökyüzünde bile net görünsün)
            UIColor(white: 0.0, alpha: 0.42).setStroke()
            ctx.setLineWidth(5.5)
            ctx.strokeEllipse(in: rect.insetBy(dx: 13, dy: 13))

            // Ana halka
            accent.setStroke()
            ctx.setLineWidth(3.0)
            ctx.strokeEllipse(in: rect.insetBy(dx: 13, dy: 13))

            // İç hafif hedef dolgu
            accent.withAlphaComponent(locked ? 0.16 : 0.07).setFill()
            ctx.fillEllipse(in: rect.insetBy(dx: 14, dy: 14))

            // 4 yönlü nişan çentikleri (ortası açık, ördeği kapatmaz)
            let ticks: [(CGPoint, CGPoint)] = [
                (CGPoint(x: center.x, y: 4), CGPoint(x: center.x, y: 20)),
                (CGPoint(x: center.x, y: rect.height - 4), CGPoint(x: center.x, y: rect.height - 20)),
                (CGPoint(x: 4, y: center.y), CGPoint(x: 20, y: center.y)),
                (CGPoint(x: rect.width - 4, y: center.y), CGPoint(x: rect.width - 20, y: center.y))
            ]
            for (p1, p2) in ticks {
                let path = UIBezierPath()
                path.move(to: p1)
                path.addLine(to: p2)
                UIColor(white: 0.0, alpha: 0.45).setStroke()
                path.lineWidth = 5.0
                path.lineCapStyle = .round
                path.stroke()

                accent.setStroke()
                path.lineWidth = 2.6
                path.stroke()
            }

            // Merkez nişan noktası
            UIColor(red: 1.0, green: 0.92, blue: 0.25, alpha: 1.0).setFill()
            ctx.fillEllipse(in: CGRect(x: center.x - 3.5, y: center.y - 3.5, width: 7, height: 7))
            UIColor.black.withAlphaComponent(0.6).setStroke()
            ctx.setLineWidth(1.2)
            ctx.strokeEllipse(in: CGRect(x: center.x - 3.5, y: center.y - 3.5, width: 7, height: 7))
        }
    }

    private static func renderFeatherTexture() -> SKTexture {
        renderTexture(size: CGSize(width: 24, height: 12)) { _, _ in
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 2, y: 6))
            p.addQuadCurve(to: CGPoint(x: 22, y: 6), controlPoint: CGPoint(x: 12, y: 0))
            p.addQuadCurve(to: CGPoint(x: 2, y: 6), controlPoint: CGPoint(x: 12, y: 12))
            p.close()
            UIColor(white: 0.98, alpha: 0.95).setFill()
            p.fill()
            UIColor(red: 0.2, green: 0.25, blue: 0.3, alpha: 0.6).setStroke()
            p.lineWidth = 1.2
            p.stroke()
        }
    }

    private static func renderHitBurstTexture() -> SKTexture {
        renderTexture(size: CGSize(width: 68, height: 68)) { _, rect in
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let star = UIBezierPath()
            let points = 10
            for i in 0..<(points * 2) {
                let r: CGFloat = (i % 2 == 0) ? 30 : 14
                let angle = (CGFloat(i) * .pi) / CGFloat(points)
                let pt = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
                if i == 0 { star.move(to: pt) } else { star.addLine(to: pt) }
            }
            star.close()
            UIColor(red: 1.0, green: 0.88, blue: 0.20, alpha: 0.95).setFill()
            star.fill()
            UIColor(red: 0.96, green: 0.36, blue: 0.10, alpha: 0.95).setStroke()
            star.lineWidth = 2.6
            star.lineJoinStyle = .round
            star.stroke()
        }
    }

    private static func renderMissRingTexture() -> SKTexture {
        renderTexture(size: CGSize(width: 44, height: 44)) { ctx, rect in
            UIColor(white: 1.0, alpha: 0.9).setStroke()
            ctx.setLineWidth(3.0)
            ctx.strokeEllipse(in: rect.insetBy(dx: 5, dy: 5))
        }
    }
}
