import SpriteKit
import os
import DuckShotCore

/// Yatay iPhone ekranı için kararlı 60 FPS hedefli, asenkron Texture Atlas tabanlı
/// SpriteKit oyun sahnesi (v0.4.1).
///
/// v0.4.0 -> v0.4.1 Kritik Performans Düzeltmeleri:
/// - Açılışta ana iş parçacığını bloke eden senkron doku çizimi kaldırıldı:
///   `CartoonAssetFactory.shared.preloadAsync` önceden hazırlanmış `CartoonSprites.spriteatlas`
///   atlasını asenkron olarak ön yükler.
/// - `didChangeSize(_:)` artık hiçbir düğümü silip yeniden yaratmaz ve yeni bitmap çizmez;
///   yalnızca mevcut çevre sprite'larının konum ve boyutunu günceller.
/// - `os_unfair_lock` + `trylock` ile render döngüsü asla kilit beklemez.
/// - `syncDucks()` içinde her karede yapılan `Set<UUID>` heap tahsisi kaldırıldı.
/// - Canlı FPS, ortalama kare süresi, en kötü kare süresi (ms) ve >20 ms FrameDrop signpost ölçülür.
final class GameScene: SKScene {
    var onHUDUpdate: ((Int, Int, Int) -> Void)?
    var onPhoneTapFire: ((NormalizedPoint) -> Void)?
    var onFrameMetricsUpdate: ((Double, Double, Double) -> Void)?
    var onStartupCompleted: ((Double, Bool) -> Void)?

    private var assets: CartoonAssetBundle?
    private var engine = GameEngine()
    private let haptics = HapticFeedbackManager()

    private var aimAssistEnabled: Bool = AimSettings.default.aimAssistEnabled
    private var aimAssistStrength: Double = AimSettings.default.aimAssistStrength

    // Çevre sprite referansları (bir kez yaratılır, didChangeSize'da yalnızca yerleşimi güncellenir)
    private var isSceneBuilt: Bool = false
    private var lastLayoutSize: CGSize = .zero
    private var skyNode: SKSpriteNode?
    private var sunNode: SKSpriteNode?
    private var hillsNode: SKSpriteNode?
    private var oakNode: SKSpriteNode?
    private var pineRightNode: SKSpriteNode?
    private var pineBackNode: SKSpriteNode?
    private var grassNode: SKSpriteNode?
    private var clouds: [SKSpriteNode] = []

    // Dinamik oyun düğümleri + sıfır-tahsisli kimlik tamponu
    private var duckNodes: [UUID: SKSpriteNode] = [:]
    private var duckVariants: [UUID: Int] = [:]
    private var activeDuckIDsBuffer: Set<UUID> = []
    private var staleDuckIDsBuffer: [UUID] = []
    private var duckFlapActions: [SKAction] = []
    private var fallSpinAction: SKAction?

    private var crosshairSprite: SKSpriteNode?
    private var crosshairLocked: Bool = false

    private var mascotContainer: SKNode?
    private var mascotBubbleLabel: SKLabelNode?
    private var mascotShown = false

    // Nesne havuzları (sıfır runtime node tahsisi / donma önleme)
    private var featherPool: [SKSpriteNode] = []
    private var hitBurstPool: [SKSpriteNode] = []
    private var missRingPool: [SKSpriteNode] = []
    private var scoreLabelPool: [SKLabelNode] = []
    private var poolsInitialized = false

    // Non-blocking sensör tamponu (os_unfair_lock + trylock -> render thread asla bloke olmaz)
    private var aimUnfairLock = os_unfair_lock()
    private var pendingAim: NormalizedPoint?
    private var rawAim: NormalizedPoint = .center
    private var displayedAim: NormalizedPoint = .center

    // Kare zamanlaması & açılış telemetrisi
    private var lastUpdateTime: TimeInterval = 0
    private var fpsFrameCount: Int = 0
    private var fpsWindowStart: TimeInterval = 0
    private var worstFrameTimeInWindowMs: Double = 0
    private var hasReportedStartup: Bool = false

    override func didMove(to view: SKView) {
        scaleMode = .resizeFill
        view.ignoresSiblingOrder = true
        view.shouldCullNonVisibleNodes = true
        view.preferredFramesPerSecond = 60

        backgroundColor = SKColor(red: 0.34, green: 0.70, blue: 0.96, alpha: 1.0)
        activeDuckIDsBuffer.reserveCapacity(8)
        staleDuckIDsBuffer.reserveCapacity(8)
        publishHUD()

        if let ready = CartoonAssetFactory.shared.readyBundle {
            applyAssetsAndBuildIfNeeded(ready)
        } else {
            CartoonAssetFactory.shared.preloadAsync { [weak self] bundle in
                self?.applyAssetsAndBuildIfNeeded(bundle)
            }
        }
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        guard size.width > 0, size.height > 0 else { return }
        guard abs(size.width - lastLayoutSize.width) > 2 || abs(size.height - lastLayoutSize.height) > 2 else {
            return
        }
        guard isSceneBuilt else { return }
        layoutEnvironment()
        positionCrosshair(at: displayedAim)
        positionMascot(visible: mascotShown, animated: false)
    }

    private func applyAssetsAndBuildIfNeeded(_ bundle: CartoonAssetBundle) {
        guard !isSceneBuilt else { return }
        let signpost = PerformanceProfiler.shared.beginSceneSetup()

        assets = bundle
        duckFlapActions = bundle.duckFlyFrames.map { frames in
            SKAction.repeatForever(
                SKAction.animate(with: frames, timePerFrame: 0.085, resize: false, restore: false)
            )
        }
        fallSpinAction = SKAction.sequence([
            SKAction.scale(to: 1.22, duration: 0.06),
            SKAction.scale(to: 0.95, duration: 0.06),
            SKAction.repeatForever(SKAction.rotate(byAngle: .pi * 2.2, duration: 0.42))
        ])

        setupPoolsIfNeeded(with: bundle)
        buildEnvironmentOnce(with: bundle)
        setupCrosshair(with: bundle)
        setupOriginalMascot(with: bundle)
        isSceneBuilt = true
        layoutEnvironment()
        positionCrosshair(at: displayedAim)
        positionMascot(visible: mascotShown, animated: false)

        PerformanceProfiler.shared.endSceneSetup(signpost)

        if !hasReportedStartup {
            hasReportedStartup = true
            let startupMs = PerformanceProfiler.shared.elapsedSinceLaunchMs()
            onStartupCompleted?(startupMs, bundle.loadedFromAtlas)
        }
    }

    /// iPhone ayarlarındaki hedef yardımı tercihini sahneye uygular.
    func updateAimAssist(enabled: Bool, strength: Double) {
        aimAssistEnabled = enabled
        aimAssistStrength = strength
    }

    /// Apple Watch'tan gelen güncel nişangâh konumunu çizim döngüsünü kilitlemeden tampona yazar.
    func updateAim(_ point: NormalizedPoint) {
        let clamped = point.clamped()
        os_unfair_lock_lock(&aimUnfairLock)
        pendingAim = clamped
        os_unfair_lock_unlock(&aimUnfairLock)
    }

    /// Apple Watch veya iPhone dokunmasından gelen ateş olayını işler.
    func handleFire(at point: NormalizedPoint) {
        let clamped = point.clamped()
        os_unfair_lock_lock(&aimUnfairLock)
        pendingAim = nil
        os_unfair_lock_unlock(&aimUnfairLock)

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
            PerformanceProfiler.shared.emitFireEvent(isHit: true)
            haptics.playHit()
            let scenePos = scenePoint(from: pos)
            spawnHitBurst(at: scenePos, points: points)
            if let sprite = duckNodes[duckID], let bundle = assets {
                let variant = duckVariants[duckID] ?? 0
                sprite.removeAction(forKey: "flap")
                sprite.texture = bundle.duckHitTextures[variant % bundle.duckHitTextures.count]
                if let spin = fallSpinAction {
                    sprite.run(spin, withKey: "fallSpin")
                }
            }
        case .miss(let aimPos, let tauntMessage):
            PerformanceProfiler.shared.emitFireEvent(isHit: false)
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
        duckNodes.removeAll(keepingCapacity: true)
        duckVariants.removeAll(keepingCapacity: true)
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

        // Kare süresi ve >20 ms kasma (FrameDrop) izleme.
        let frameMs = dt * 1000.0
        if frameMs > worstFrameTimeInWindowMs {
            worstFrameTimeInWindowMs = frameMs
        }
        if frameMs > 20.0 && fpsFrameCount > 3 {
            PerformanceProfiler.shared.emitFrameDrop(frameTimeMs: frameMs)
        }

        // 1) Non-blocking trylock ile sensör tamponunu oku (render thread asla beklemez).
        if os_unfair_lock_trylock(&aimUnfairLock) {
            if let nextAim = pendingAim {
                rawAim = nextAim
                pendingAim = nil
            }
            os_unfair_lock_unlock(&aimUnfairLock)
        }

        // 2) Sahne henüz asenkron ön yükleniyorsa hafifçe yalnızca FPS ölç.
        if isSceneBuilt {
            engine.update(deltaTime: dt)
            syncDucks()
            updateClouds(dt: dt)

            let assist = engine.assistedAim(
                for: rawAim,
                enabled: aimAssistEnabled,
                strength: aimAssistStrength
            )
            displayedAim = assist.point
            positionCrosshair(at: displayedAim)
            updateCrosshairVisual(locked: assist.lockedDuckID != nil)

            if mascotShown && !engine.mascotTaunt.isVisible {
                mascotShown = false
                positionMascot(visible: false, animated: true)
            }
        }

        // 3) Canlı FPS ve kare süresi raporlaması (saniyede 1 kez).
        fpsFrameCount += 1
        let fpsElapsed = currentTime - fpsWindowStart
        if fpsElapsed >= 1.0 {
            let measuredFPS = Double(fpsFrameCount) / fpsElapsed
            let avgFrameMs = (fpsElapsed / Double(max(1, fpsFrameCount))) * 1000.0
            let worstMs = worstFrameTimeInWindowMs
            fpsFrameCount = 0
            fpsWindowStart = currentTime
            worstFrameTimeInWindowMs = 0
            onFrameMetricsUpdate?(measuredFPS, avgFrameMs, worstMs)
        }
    }

    // MARK: - Nesne Havuzları (60 FPS Sıfır Tahsis)

    private func setupPoolsIfNeeded(with bundle: CartoonAssetBundle) {
        guard !poolsInitialized else { return }
        poolsInitialized = true

        for _ in 0..<24 {
            let feather = SKSpriteNode(texture: bundle.featherTexture, size: CGSize(width: 16, height: 8))
            feather.zPosition = 42
            feather.isHidden = true
            addChild(feather)
            featherPool.append(feather)
        }

        for _ in 0..<6 {
            let burst = SKSpriteNode(texture: bundle.hitBurstTexture, size: CGSize(width: 54, height: 54))
            burst.zPosition = 44
            burst.isHidden = true
            addChild(burst)
            hitBurstPool.append(burst)
        }

        for _ in 0..<8 {
            let ring = SKSpriteNode(texture: bundle.missRingTexture, size: CGSize(width: 30, height: 30))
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

    // MARK: - Tek Seferlik Çevre Kurulumu ve Sıfır-Maliyetli Yeniden Yerleşim

    private func buildEnvironmentOnce(with bundle: CartoonAssetBundle) {
        let sky = SKSpriteNode(texture: bundle.skyTexture)
        sky.zPosition = -30
        addChild(sky)
        skyNode = sky

        let sun = SKSpriteNode(texture: bundle.sunTexture)
        sun.zPosition = -22
        addChild(sun)
        sunNode = sun

        clouds.removeAll(keepingCapacity: true)
        for i in 0..<4 {
            let tex = bundle.cloudTextures[i % bundle.cloudTextures.count]
            let w: CGFloat = (i % 2 == 0) ? 112 : 88
            let h: CGFloat = (i % 2 == 0) ? 56 : 46
            let cloud = SKSpriteNode(texture: tex, size: CGSize(width: w, height: h))
            cloud.zPosition = -16
            addChild(cloud)
            clouds.append(cloud)
        }

        let hills = SKSpriteNode(texture: bundle.hillsTexture)
        hills.anchorPoint = CGPoint(x: 0.5, y: 0.0)
        hills.zPosition = -10
        addChild(hills)
        hillsNode = hills

        let oak = SKSpriteNode(texture: bundle.oakTreeTexture, size: CGSize(width: 112, height: 138))
        oak.anchorPoint = CGPoint(x: 0.5, y: 0.0)
        oak.zPosition = -4
        addChild(oak)
        oakNode = oak

        let pineRight = SKSpriteNode(texture: bundle.pineTreeTexture, size: CGSize(width: 82, height: 124))
        pineRight.anchorPoint = CGPoint(x: 0.5, y: 0.0)
        pineRight.zPosition = -4
        addChild(pineRight)
        pineRightNode = pineRight

        let pineBack = SKSpriteNode(texture: bundle.pineTreeTexture, size: CGSize(width: 62, height: 94))
        pineBack.anchorPoint = CGPoint(x: 0.5, y: 0.0)
        pineBack.zPosition = -6
        addChild(pineBack)
        pineBackNode = pineBack

        let grass = SKSpriteNode(texture: bundle.grassTexture)
        grass.anchorPoint = CGPoint(x: 0.5, y: 0.0)
        grass.zPosition = 20
        addChild(grass)
        grassNode = grass
    }

    /// Mevcut çevre sprite'larını yalnızca yeniden boyutlandırır/konumlandırır (0 doku çizimi, 0 node tahsisi).
    private func layoutEnvironment() {
        guard size.width > 0, size.height > 0 else { return }
        lastLayoutSize = size

        skyNode?.size = size
        skyNode?.position = CGPoint(x: size.width * 0.5, y: size.height * 0.5)

        let sunDim = min(size.width, size.height) * 0.28
        sunNode?.size = CGSize(width: sunDim, height: sunDim)
        sunNode?.position = CGPoint(x: size.width * 0.87, y: size.height * 0.81)

        for (i, cloud) in clouds.enumerated() {
            cloud.position = CGPoint(
                x: size.width * (0.14 + CGFloat(i) * 0.25),
                y: size.height * (0.68 + CGFloat(i % 2) * 0.14)
            )
        }

        let grassHeight = size.height * CGFloat(engine.grassLineY)

        let hillsH = max(grassHeight * 1.9, 130)
        hillsNode?.size = CGSize(width: size.width, height: hillsH)
        hillsNode?.position = CGPoint(x: size.width * 0.5, y: grassHeight * 0.48)

        oakNode?.position = CGPoint(x: size.width * 0.11, y: grassHeight * 0.72)
        pineRightNode?.position = CGPoint(x: size.width * 0.89, y: grassHeight * 0.74)
        pineBackNode?.position = CGPoint(x: size.width * 0.82, y: grassHeight * 0.80)

        grassNode?.size = CGSize(width: size.width, height: grassHeight + 16)
        grassNode?.position = CGPoint(x: size.width * 0.5, y: 0)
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

    // MARK: - Özgün Çizgi Film Ördekleri (Sıfır Kare İçi Tahsis)

    private func syncDucks() {
        guard let bundle = assets else { return }

        activeDuckIDsBuffer.removeAll(keepingCapacity: true)
        for duck in engine.ducks {
            activeDuckIDsBuffer.insert(duck.id)
        }

        staleDuckIDsBuffer.removeAll(keepingCapacity: true)
        for id in duckNodes.keys where !activeDuckIDsBuffer.contains(id) {
            staleDuckIDsBuffer.append(id)
        }
        for id in staleDuckIDsBuffer {
            if let node = duckNodes.removeValue(forKey: id) {
                node.removeAllActions()
                node.removeFromParent()
            }
            duckVariants.removeValue(forKey: id)
        }

        for duck in engine.ducks {
            let sprite: SKSpriteNode
            if let existing = duckNodes[duck.id] {
                sprite = existing
            } else {
                let variant = duck.colorVariant % bundle.duckFlyFrames.count
                let frames = bundle.duckFlyFrames[variant]
                let created = SKSpriteNode(texture: frames[0], size: CGSize(width: 74, height: 58))
                created.zPosition = 10
                if variant < duckFlapActions.count {
                    created.run(duckFlapActions[variant], withKey: "flap")
                }
                addChild(created)
                duckNodes[duck.id] = created
                duckVariants[duck.id] = variant
                sprite = created
            }

            sprite.position = scenePoint(from: duck.position)
            if duck.state == .flying {
                let facingRight: CGFloat = duck.velocityX >= 0 ? 1.0 : -1.0
                sprite.xScale = facingRight
                let tilt = CGFloat(min(max(duck.velocityY * 1.1, -0.25), 0.25))
                sprite.zRotation = tilt * facingRight
            }
        }
    }

    // MARK: - Modern Taktik Çizgi Film Nişangâh

    private func setupCrosshair(with bundle: CartoonAssetBundle) {
        crosshairSprite?.removeFromParent()
        let sprite = SKSpriteNode(texture: bundle.crosshairNormalTexture, size: CGSize(width: 58, height: 58))
        sprite.zPosition = 50
        crosshairLocked = false
        addChild(sprite)
        crosshairSprite = sprite
    }

    private func positionCrosshair(at point: NormalizedPoint) {
        crosshairSprite?.position = scenePoint(from: point)
    }

    private func updateCrosshairVisual(locked: Bool) {
        guard crosshairLocked != locked, let sprite = crosshairSprite, let bundle = assets else { return }
        crosshairLocked = locked
        sprite.texture = locked ? bundle.crosshairLockedTexture : bundle.crosshairNormalTexture
        let targetScale: CGFloat = locked ? 1.10 : 1.0
        sprite.run(SKAction.scale(to: targetScale, duration: 0.08), withKey: "lockScale")
    }

    private func animateCrosshairShot() {
        guard let sprite = crosshairSprite else { return }
        sprite.removeAction(forKey: "shotPulse")
        let pulse = SKAction.sequence([
            SKAction.scale(to: 1.32, duration: 0.045),
            SKAction.scale(to: crosshairLocked ? 1.10 : 1.0, duration: 0.085)
        ])
        sprite.run(pulse, withKey: "shotPulse")
    }

    // MARK: - Geliştirilmiş Özgün "Kıkırdayan Tilki" Maskotu

    private func setupOriginalMascot(with bundle: CartoonAssetBundle) {
        mascotContainer?.removeFromParent()
        let container = SKNode()
        container.zPosition = 15

        let foxSprite = SKSpriteNode(texture: bundle.foxMascotTexture, size: CGSize(width: 102, height: 105))
        foxSprite.position = CGPoint(x: 0, y: 0)
        container.addChild(foxSprite)

        let bubbleSprite = SKSpriteNode(texture: bundle.speechBubbleTexture, size: CGSize(width: 196, height: 44))
        bubbleSprite.position = CGPoint(x: 0, y: 74)
        container.addChild(bubbleSprite)

        let label = SKLabelNode(fontNamed: "AvenirNext-Heavy")
        label.fontSize = 13.5
        label.fontColor = SKColor(red: 0.14, green: 0.16, blue: 0.20, alpha: 1.0)
        label.verticalAlignmentMode = .center
        label.position = CGPoint(x: 0, y: 77)
        container.addChild(label)

        addChild(container)
        mascotContainer = container
        mascotBubbleLabel = label
    }

    private func showMascot(message: String) {
        mascotBubbleLabel?.text = message
        mascotShown = true
        positionMascot(visible: true, animated: true)
    }

    private func positionMascot(visible: Bool, animated: Bool) {
        guard let container = mascotContainer else { return }
        let grassY = size.height * CGFloat(engine.grassLineY)
        let targetX = size.width * 0.5
        let targetY = visible ? (grassY + 34) : (grassY - 72)

        container.removeAllActions()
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
                container.run(SKAction.sequence([move, SKAction.repeat(chuckle, count: 2)]))
            } else {
                container.run(SKAction.group([move, SKAction.rotate(toAngle: 0, duration: 0.15)]))
            }
        } else {
            container.position = CGPoint(x: targetX, y: targetY)
            container.zRotation = 0
        }
    }

    // MARK: - Havuzlu Görsel Efektler (Sıfır Allocation)

    private func spawnHitBurst(at point: CGPoint, points: Int) {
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
