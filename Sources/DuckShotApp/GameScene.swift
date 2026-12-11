import SpriteKit
import DuckShotCore

/// Yatay iPhone ekranı için 60 FPS optimize edilmiş, özgün çizgi film tarzı SpriteKit oyun sahnesi (v0.4.0).
///
/// Performans mimarisi:
/// - `CartoonAssetFactory` üzerinden ön yüklenmiş `SKTexture` ve `SKSpriteNode` kullanımı
///   (CPU CGPath tessellation yapan `SKShapeNode` kaldırıldı).
/// - Efekt düğümleri (tüy, vurulma parıltısı, ıskalama halkası, puan etiketi) önceden oluşturulan
///   **nesne havuzlarından (object pools)** yeniden kullanılır -> atış anında sıfır bellek tahsisi.
/// - Sensör güncellemeleri `NSLock` tamponu ile çizim döngüsünden ayrılır.
final class GameScene: SKScene {
    var onHUDUpdate: ((Int, Int, Int) -> Void)?
    var onPhoneTapFire: ((NormalizedPoint) -> Void)?
    var onFPSUpdate: ((Double) -> Void)?

    private let assets = CartoonAssetFactory.shared
    private var engine = GameEngine()
    private let haptics = HapticFeedbackManager()

    private var aimAssistEnabled: Bool = AimSettings.default.aimAssistEnabled
    private var aimAssistStrength: Double = AimSettings.default.aimAssistStrength

    private var duckNodes: [UUID: SKSpriteNode] = [:]
    private var duckVariants: [UUID: Int] = [:]
    private var crosshairSprite = SKSpriteNode()
    private var crosshairLocked: Bool = false

    private var mascotContainer = SKNode()
    private var mascotBubbleLabel = SKLabelNode(fontNamed: "AvenirNext-Heavy")
    private var clouds: [SKSpriteNode] = []

    // Nesne havuzları (sıfır runtime node tahsisi / donma önleme)
    private var featherPool: [SKSpriteNode] = []
    private var hitBurstPool: [SKSpriteNode] = []
    private var missRingPool: [SKSpriteNode] = []
    private var scoreLabelPool: [SKLabelNode] = []
    private var poolsInitialized = false

    private var lastUpdateTime: TimeInterval = 0
    private var rawAim: NormalizedPoint = .center
    private var displayedAim: NormalizedPoint = .center
    private let aimLock = NSLock()
    private var pendingAim: NormalizedPoint?
    private var mascotShown = false

    private var fpsFrameCount: Int = 0
    private var fpsWindowStart: TimeInterval = 0

    override func didMove(to view: SKView) {
        scaleMode = .resizeFill
        view.ignoresSiblingOrder = true
        view.shouldCullNonVisibleNodes = true
        view.preferredFramesPerSecond = 60

        backgroundColor = SKColor(red: 0.34, green: 0.70, blue: 0.96, alpha: 1.0)
        setupPoolsIfNeeded()
        rebuildEnvironment()
        setupCrosshair()
        setupOriginalMascot()
        publishHUD()
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        guard size.width > 0, size.height > 0 else { return }
        rebuildEnvironment()
        positionCrosshair(at: displayedAim)
        positionMascot(visible: mascotShown, animated: false)
    }

    /// iPhone ayarlarındaki hedef yardımı tercihini sahneye uygular.
    func updateAimAssist(enabled: Bool, strength: Double) {
        aimAssistEnabled = enabled
        aimAssistStrength = strength
    }

    /// Apple Watch'tan gelen güncel nişangâh konumunu çizim döngüsünü kilitlemeden tampona yazar.
    func updateAim(_ point: NormalizedPoint) {
        let clamped = point.clamped()
        aimLock.lock()
        pendingAim = clamped
        aimLock.unlock()
    }

    /// Apple Watch veya iPhone dokunmasından gelen ateş olayını işler.
    func handleFire(at point: NormalizedPoint) {
        let clamped = point.clamped()
        aimLock.lock()
        pendingAim = nil
        aimLock.unlock()

        rawAim = clamped
        let assistResult = engine.assistedAim(
            for: rawAim,
            enabled: aimAssistEnabled,
            strength: aimAssistStrength
        )
        displayedAim = assistResult.point
        positionCrosshair(at: displayedAim)
        updateCrosshairVisual(locked: assistResult.lockedDuckID != nil)
        animateCrosshairShot()

        let outcome = engine.fire(at: displayedAim)
        switch outcome {
        case .hit(let duckID, let points, let pos):
            haptics.playHit()
            let scenePos = scenePoint(from: pos)
            spawnHitBurst(at: scenePos, points: points)
            if let sprite = duckNodes[duckID] {
                let variant = duckVariants[duckID] ?? 0
                sprite.removeAction(forKey: "flap")
                sprite.texture = assets.duckHitTextures[variant % assets.duckHitTextures.count]
                let stunAndFall = SKAction.sequence([
                    SKAction.scale(to: 1.22, duration: 0.06),
                    SKAction.scale(to: 0.95, duration: 0.06),
                    SKAction.repeatForever(SKAction.rotate(byAngle: .pi * 2.2, duration: 0.42))
                ])
                sprite.run(stunAndFall, withKey: "fallSpin")
            }
        case .miss(let aimPos, let tauntMessage):
            haptics.playMiss()
            spawnMissRing(at: scenePoint(from: aimPos))
            showMascot(message: tauntMessage)
        }

        publishHUD()
    }

    /// Oyunu sıfırlar.
    func resetGame() {
        engine.reset()
        for node in duckNodes.values {
            node.removeAllActions()
            node.removeFromParent()
        }
        duckNodes.removeAll()
        duckVariants.removeAll()
        mascotShown = false
        positionMascot(visible: false, animated: false)
        publishHUD()
    }

    /// iPhone ekranına dokunarak da test ateşi yapılabilir.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, size.width > 0, size.height > 0 else { return }
        let loc = touch.location(in: self)
        let norm = NormalizedPoint(x: Double(loc.x / size.width), y: Double(loc.y / size.height)).clamped()
        onPhoneTapFire?(norm)
        handleFire(at: norm)
    }

    override func update(_ currentTime: TimeInterval) {
        if lastUpdateTime == 0 {
            lastUpdateTime = currentTime
            fpsWindowStart = currentTime
            return
        }
        let dt = currentTime - lastUpdateTime
        lastUpdateTime = currentTime

        // 1) Sensör tamponunu kare başına en fazla 1 kez oku.
        aimLock.lock()
        let nextAim = pendingAim
        pendingAim = nil
        aimLock.unlock()
        if let nextAim {
            rawAim = nextAim
        }

        // 2) Oyun fiziğini ve ördek konumlarını güncelle.
        engine.update(deltaTime: dt)
        syncDucks()
        updateClouds(dt: dt)

        // 3) Hafif hedef yardımı + nişangâh konumlandırma.
        let assist = engine.assistedAim(
            for: rawAim,
            enabled: aimAssistEnabled,
            strength: aimAssistStrength
        )
        displayedAim = assist.point
        positionCrosshair(at: displayedAim)
        updateCrosshairVisual(locked: assist.lockedDuckID != nil)

        // 4) Canlı FPS ölçümü (saniyede 1 kez raporlanır).
        fpsFrameCount += 1
        let fpsElapsed = currentTime - fpsWindowStart
        if fpsElapsed >= 1.0 {
            let measuredFPS = Double(fpsFrameCount) / fpsElapsed
            fpsFrameCount = 0
            fpsWindowStart = currentTime
            onFPSUpdate?(measuredFPS)
        }

        // 5) Maskot süresi dolduğunda çimenlerin arkasına geri indir.
        if mascotShown && !engine.mascotTaunt.isVisible {
            mascotShown = false
            positionMascot(visible: false, animated: true)
        }
    }

    // MARK: - Nesne Havuzları (60 FPS Sıfır Tahsis)

    private func setupPoolsIfNeeded() {
        guard !poolsInitialized else { return }
        poolsInitialized = true

        for _ in 0..<24 {
            let feather = SKSpriteNode(texture: assets.featherTexture, size: CGSize(width: 16, height: 8))
            feather.zPosition = 42
            feather.isHidden = true
            addChild(feather)
            featherPool.append(feather)
        }

        for _ in 0..<6 {
            let burst = SKSpriteNode(texture: assets.hitBurstTexture, size: CGSize(width: 54, height: 54))
            burst.zPosition = 44
            burst.isHidden = true
            addChild(burst)
            hitBurstPool.append(burst)
        }

        for _ in 0..<8 {
            let ring = SKSpriteNode(texture: assets.missRingTexture, size: CGSize(width: 30, height: 30))
            ring.zPosition = 40
            ring.isHidden = true
            addChild(ring)
            missRingPool.append(ring)
        }

        for _ in 0..<6 {
            let label = SKLabelNode(fontNamed: "AvenirNext-Heavy")
            label.fontSize = 23
            label.fontColor = SKColor(red: 1.0, green: 0.93, blue: 0.24, alpha: 1.0)
            label.zPosition = 46
            label.isHidden = true
            addChild(label)
            scoreLabelPool.append(label)
        }
    }

    // MARK: - Çizgi Film Sahne Katmanları (Ön Yüklenmiş Sprite Dokuları)

    private func rebuildEnvironment() {
        children
            .filter { $0.name == "envLayer" }
            .forEach { $0.removeFromParent() }
        clouds.removeAll()

        guard size.width > 0, size.height > 0 else { return }

        // 1) Gradyan gökyüzü
        let sky = SKSpriteNode(texture: assets.skyTexture, size: size)
        sky.name = "envLayer"
        sky.position = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        sky.zPosition = -30
        addChild(sky)

        // 2) Sıcak çizgi film güneşi
        let sunSize = min(size.width, size.height) * 0.28
        let sun = SKSpriteNode(texture: assets.sunTexture, size: CGSize(width: sunSize, height: sunSize))
        sun.name = "envLayer"
        sun.position = CGPoint(x: size.width * 0.87, y: size.height * 0.81)
        sun.zPosition = -22
        addChild(sun)

        // 3) Hareketli kabarık çizgi film bulutları
        for i in 0..<4 {
            let tex = assets.cloudTextures[i % assets.cloudTextures.count]
            let w: CGFloat = (i % 2 == 0) ? 112 : 88
            let h: CGFloat = (i % 2 == 0) ? 56 : 46
            let cloud = SKSpriteNode(texture: tex, size: CGSize(width: w, height: h))
            cloud.name = "envLayer"
            cloud.position = CGPoint(
                x: size.width * (0.14 + CGFloat(i) * 0.25),
                y: size.height * (0.68 + CGFloat(i % 2) * 0.14)
            )
            cloud.zPosition = -16
            addChild(cloud)
            clouds.append(cloud)
        }

        let grassHeight = size.height * CGFloat(engine.grassLineY)

        // 4) Uzak dağlar ve yumuşak tepeler
        let hillsH = max(grassHeight * 1.9, 130)
        let hillsTex = assets.makeHillsBackdropTexture(width: size.width, height: hillsH)
        let hills = SKSpriteNode(texture: hillsTex, size: CGSize(width: size.width, height: hillsH))
        hills.name = "envLayer"
        hills.anchorPoint = CGPoint(x: 0.5, y: 0.0)
        hills.position = CGPoint(x: size.width * 0.5, y: grassHeight * 0.48)
        hills.zPosition = -10
        addChild(hills)

        // 5) Çizgi film ağaçları (sol meşe + sağ çamlar)
        let oak = SKSpriteNode(texture: assets.oakTreeTexture, size: CGSize(width: 112, height: 138))
        oak.name = "envLayer"
        oak.anchorPoint = CGPoint(x: 0.5, y: 0.0)
        oak.position = CGPoint(x: size.width * 0.11, y: grassHeight * 0.72)
        oak.zPosition = -4
        addChild(oak)

        let pineRight = SKSpriteNode(texture: assets.pineTreeTexture, size: CGSize(width: 82, height: 124))
        pineRight.name = "envLayer"
        pineRight.anchorPoint = CGPoint(x: 0.5, y: 0.0)
        pineRight.position = CGPoint(x: size.width * 0.89, y: grassHeight * 0.74)
        pineRight.zPosition = -4
        addChild(pineRight)

        let pineBack = SKSpriteNode(texture: assets.pineTreeTexture, size: CGSize(width: 62, height: 94))
        pineBack.name = "envLayer"
        pineBack.anchorPoint = CGPoint(x: 0.5, y: 0.0)
        pineBack.position = CGPoint(x: size.width * 0.82, y: grassHeight * 0.80)
        pineBack.zPosition = -6
        addChild(pineBack)

        // 6) Ön çimenlik katmanı (kır çiçekleri + çimen bıçakları; düşen ördek ve tilki arkasından geçer)
        let grassTex = assets.makeGrassForegroundTexture(width: size.width, height: grassHeight + 16)
        let grass = SKSpriteNode(texture: grassTex, size: CGSize(width: size.width, height: grassHeight + 16))
        grass.name = "envLayer"
        grass.anchorPoint = CGPoint(x: 0.5, y: 0.0)
        grass.position = CGPoint(x: size.width * 0.5, y: 0)
        grass.zPosition = 20
        addChild(grass)
    }

    private func updateClouds(dt: TimeInterval) {
        guard size.width > 0 else { return }
        for (idx, cloud) in clouds.enumerated() {
            cloud.position.x += CGFloat(10 + idx * 4) * CGFloat(dt)
            if cloud.position.x > size.width + 72 {
                cloud.position.x = -72
            }
        }
    }

    // MARK: - Özgün Çizgi Film Ördekleri (4 Karelik Akıcı Kanat Animasyonu)

    private func syncDucks() {
        let activeIDs = Set(engine.ducks.map(\.id))

        for (id, node) in duckNodes where !activeIDs.contains(id) {
            node.removeAllActions()
            node.removeFromParent()
            duckNodes.removeValue(forKey: id)
            duckVariants.removeValue(forKey: id)
        }

        for duck in engine.ducks {
            let sprite: SKSpriteNode
            if let existing = duckNodes[duck.id] {
                sprite = existing
            } else {
                let variant = duck.colorVariant % assets.duckFlyFrames.count
                let frames = assets.duckFlyFrames[variant]
                let created = SKSpriteNode(texture: frames[0], size: CGSize(width: 74, height: 58))
                created.zPosition = 10
                let flapAction = SKAction.repeatForever(
                    SKAction.animate(with: frames, timePerFrame: 0.085, resize: false, restore: false)
                )
                created.run(flapAction, withKey: "flap")
                addChild(created)
                duckNodes[duck.id] = created
                duckVariants[duck.id] = variant
                sprite = created
            }

            sprite.position = scenePoint(from: duck.position)
            if duck.state == .flying {
                let facingRight: CGFloat = duck.velocityX >= 0 ? 1.0 : -1.0
                sprite.xScale = facingRight
                // Hafif doğal uçuş eğimi (yukarı çıkarken burnu kalkar)
                let tilt = CGFloat(min(max(duck.velocityY * 1.1, -0.25), 0.25))
                sprite.zRotation = tilt * facingRight
            }
        }
    }

    // MARK: - Modern Taktik Çizgi Film Nişangâh

    private func setupCrosshair() {
        crosshairSprite.removeFromParent()
        crosshairSprite = SKSpriteNode(texture: assets.crosshairNormalTexture, size: CGSize(width: 58, height: 58))
        crosshairSprite.zPosition = 50
        crosshairLocked = false
        addChild(crosshairSprite)
        positionCrosshair(at: displayedAim)
    }

    private func positionCrosshair(at point: NormalizedPoint) {
        crosshairSprite.position = scenePoint(from: point)
    }

    private func updateCrosshairVisual(locked: Bool) {
        guard crosshairLocked != locked else { return }
        crosshairLocked = locked
        crosshairSprite.texture = locked ? assets.crosshairLockedTexture : assets.crosshairNormalTexture
        let targetScale: CGFloat = locked ? 1.10 : 1.0
        crosshairSprite.run(SKAction.scale(to: targetScale, duration: 0.08), withKey: "lockScale")
    }

    private func animateCrosshairShot() {
        crosshairSprite.removeAction(forKey: "shotPulse")
        let pulse = SKAction.sequence([
            SKAction.scale(to: 1.32, duration: 0.045),
            SKAction.scale(to: crosshairLocked ? 1.10 : 1.0, duration: 0.085)
        ])
        crosshairSprite.run(pulse, withKey: "shotPulse")
    }

    // MARK: - Geliştirilmiş Özgün "Kıkırdayan Tilki" Maskotu

    private func setupOriginalMascot() {
        mascotContainer.removeFromParent()
        mascotContainer = SKNode()
        mascotContainer.zPosition = 15 // Çimenliğin (20) hemen arkasından yükselir.

        let foxSprite = SKSpriteNode(texture: assets.foxMascotTexture, size: CGSize(width: 102, height: 105))
        foxSprite.position = CGPoint(x: 0, y: 0)
        mascotContainer.addChild(foxSprite)

        let bubbleSprite = SKSpriteNode(texture: assets.speechBubbleTexture, size: CGSize(width: 196, height: 44))
        bubbleSprite.position = CGPoint(x: 0, y: 74)
        mascotContainer.addChild(bubbleSprite)

        mascotBubbleLabel = SKLabelNode(fontNamed: "AvenirNext-Heavy")
        mascotBubbleLabel.fontSize = 13.5
        mascotBubbleLabel.fontColor = SKColor(red: 0.14, green: 0.16, blue: 0.20, alpha: 1.0)
        mascotBubbleLabel.verticalAlignmentMode = .center
        mascotBubbleLabel.position = CGPoint(x: 0, y: 77)
        mascotContainer.addChild(mascotBubbleLabel)

        addChild(mascotContainer)
        positionMascot(visible: false, animated: false)
    }

    private func showMascot(message: String) {
        mascotBubbleLabel.text = message
        mascotShown = true
        positionMascot(visible: true, animated: true)
    }

    private func positionMascot(visible: Bool, animated: Bool) {
        let grassY = size.height * CGFloat(engine.grassLineY)
        let targetX = size.width * 0.5
        let targetY = visible ? (grassY + 34) : (grassY - 72)

        mascotContainer.removeAllActions()
        if animated {
            let move = SKAction.move(to: CGPoint(x: targetX, y: targetY), duration: 0.18)
            move.timingMode = .easeOut
            if visible {
                let chuckle = SKAction.sequence([
                    SKAction.group([
                        SKAction.rotate(byAngle: 0.08, duration: 0.08),
                        SKAction.moveBy(x: 0, y: 5, duration: 0.08)
                    ]),
                    SKAction.group([
                        SKAction.rotate(byAngle: -0.16, duration: 0.12),
                        SKAction.moveBy(x: 0, y: -5, duration: 0.12)
                    ]),
                    SKAction.rotate(byAngle: 0.08, duration: 0.08)
                ])
                mascotContainer.run(SKAction.sequence([move, SKAction.repeat(chuckle, count: 2)]))
            } else {
                mascotContainer.run(SKAction.group([move, SKAction.rotate(toAngle: 0, duration: 0.15)]))
            }
        } else {
            mascotContainer.position = CGPoint(x: targetX, y: targetY)
            mascotContainer.zRotation = 0
        }
    }

    // MARK: - Havuzlu Görsel Efektler (Sıfır Allocation)

    private func spawnHitBurst(at point: CGPoint, points: Int) {
        // 1) Çizgi film yıldız parıltısı (havuzdan)
        if let burst = hitBurstPool.first(where: { $0.isHidden }) {
            burst.removeAllActions()
            burst.position = point
            burst.alpha = 1.0
            burst.setScale(0.4)
            burst.zRotation = CGFloat.random(in: 0...(.pi))
            burst.isHidden = false
            burst.run(SKAction.sequence([
                SKAction.group([
                    SKAction.scale(to: 1.35, duration: 0.18),
                    SKAction.fadeOut(withDuration: 0.22)
                ]),
                SKAction.hide()
            ]))
        }

        // 2) Puan etiketi (havuzdan)
        if let label = scoreLabelPool.first(where: { $0.isHidden }) {
            label.removeAllActions()
            label.text = "+\(points)"
            label.position = point
            label.alpha = 1.0
            label.setScale(0.8)
            label.isHidden = false
            label.run(SKAction.sequence([
                SKAction.group([
                    SKAction.scale(to: 1.15, duration: 0.14),
                    SKAction.moveBy(x: 0, y: 42, duration: 0.52),
                    SKAction.fadeOut(withDuration: 0.52)
                ]),
                SKAction.hide()
            ]))
        }

        // 3) 6 adet tüy parçacığı (havuzdan)
        var spawned = 0
        for feather in featherPool where feather.isHidden {
            feather.removeAllActions()
            feather.position = point
            feather.alpha = 1.0
            feather.zRotation = CGFloat.random(in: 0...(.pi * 2))
            feather.isHidden = false

            let dx = CGFloat.random(in: -54...54)
            let dy = CGFloat.random(in: -24...52)
            feather.run(SKAction.sequence([
                SKAction.group([
                    SKAction.moveBy(x: dx, y: dy, duration: 0.46),
                    SKAction.rotate(byAngle: .pi * 1.4, duration: 0.46),
                    SKAction.fadeOut(withDuration: 0.46)
                ]),
                SKAction.hide()
            ]))
            spawned += 1
            if spawned >= 6 { break }
        }
    }

    private func spawnMissRing(at point: CGPoint) {
        guard let ring = missRingPool.first(where: { $0.isHidden }) else { return }
        ring.removeAllActions()
        ring.position = point
        ring.alpha = 0.9
        ring.setScale(0.55)
        ring.isHidden = false
        ring.run(SKAction.sequence([
            SKAction.group([
                SKAction.scale(to: 1.85, duration: 0.24),
                SKAction.fadeOut(withDuration: 0.24)
            ]),
            SKAction.hide()
        ]))
    }

    private func scenePoint(from norm: NormalizedPoint) -> CGPoint {
        CGPoint(x: CGFloat(norm.x) * size.width, y: CGFloat(norm.y) * size.height)
    }

    private func publishHUD() {
        onHUDUpdate?(engine.score, engine.hits, engine.misses)
    }
}
