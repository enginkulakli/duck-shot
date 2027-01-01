import SpriteKit
import QuartzCore
import os
import DuckShotCore

/// SpriteKit fiziği ve sahne ağacı ana iş parçacığında kalır.
/// Arka plandan gelen nişan girdisi yalnızca son konumu taşıyan tampona yazılır.
final class GameScene: SKScene {
    var onHUDUpdate: ((Int, Int, Int) -> Void)?
    var onPhoneTapFire: ((NormalizedPoint) -> Void)?
    var onFrameMetrics: ((FrameMetrics) -> Void)?
    var onStartupCompleted: ((Double, Bool) -> Void)? {
        didSet {
            // Önceden yüklenen sahne SwiftUI bağlantısından önce hazır olabilir.
            if let startup { onStartupCompleted?(startup.ms, startup.fromAtlas) }
        }
    }

    private let options = PerformanceOptions.current
    private var assets: CartoonAssetBundle?
    private var requestedAssets = false
    private var engine = GameEngine()
    private let haptics = PerformanceOptions.current.haptics ? HapticFeedbackManager() : nil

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

    // Dinamik oyun düğümleri
    private var duckNodes: [UUID: SKSpriteNode] = [:]
    private var duckVariants: [UUID: Int] = [:]
    private var staleDuckIDsBuffer: [UUID] = []
    private var duckFlapActions: [SKAction] = []
    private var fallSpinAction: SKAction?

    private var crosshairSprite: SKSpriteNode?
    private var crosshairLocked: Bool = false

    private var mascotContainer: SKNode?
    private var mascotBubbleLabel: SKLabelNode?
    private var mascotShown = false

    // Efekt düğümleri yalnızca oynatılırken sahneye eklenir.
    private var featherPool: [SKSpriteNode] = []
    private var hitBurstPool: [SKSpriteNode] = []
    private var missRingPool: [SKSpriteNode] = []
    private var scoreLabelPool: [SKLabelNode] = []

    private nonisolated let pendingAim = OSAllocatedUnfairLock<NormalizedPoint?>(initialState: nil)
    private var rawAim: NormalizedPoint = .center
    private var displayedAim: NormalizedPoint = .center

    private var lastUpdateTime: TimeInterval?
    private var lastFrameTimestamp: TimeInterval?
    private var frameMeter = FrameMeter()
    private var startup: (ms: Double, fromAtlas: Bool)?

    func resetFrameClock() {
        lastUpdateTime = nil
        lastFrameTimestamp = nil
        frameMeter.resetWindow()
    }

    override func didMove(to view: SKView) {
        scaleMode = .resizeFill
        view.ignoresSiblingOrder = true
        view.shouldCullNonVisibleNodes = true
        view.preferredFramesPerSecond = 60

        backgroundColor = SKColor(red: 0.34, green: 0.70, blue: 0.96, alpha: 1.0)
        resetFrameClock()
        publishHUD()
        guard options.graphics, !requestedAssets else { return }
        requestedAssets = true
        CartoonAssetFactory.shared.preloadAsync { [weak self] bundle in
            // Sahneyi geri çağrı içinde değiştirmek yerine ilk update içinde kur.
            self?.assets = bundle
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

    private func buildScene() {
        let signpost = PerformanceProfiler.shared.beginSceneSetup()
        staleDuckIDsBuffer.reserveCapacity(8)
        if options.effects {
            if let assets {
                duckFlapActions = assets.duckFlyFrames.map { frames in
                    SKAction.repeatForever(
                        SKAction.animate(with: frames, timePerFrame: 0.085, resize: false, restore: false)
                    )
                }
            }
            fallSpinAction = SKAction.sequence([
                SKAction.scale(to: 1.22, duration: 0.06),
                SKAction.scale(to: 0.95, duration: 0.06),
                SKAction.repeatForever(SKAction.rotate(byAngle: .pi * 2.2, duration: 0.42))
            ])
            setupPools(with: assets)
        }
        if let assets {
            buildEnvironmentOnce(with: assets)
            setupOriginalMascot(with: assets)
        }
        setupCrosshair(with: assets)
        isSceneBuilt = true
        layoutEnvironment()
        positionCrosshair(at: displayedAim)
        positionMascot(visible: mascotShown, animated: false)
        PerformanceProfiler.shared.endSceneSetup(signpost)

        if options.diagnostics {
            PerformanceProfiler.shared.markStartup("FirstSceneUpdate")
            let ms = PerformanceProfiler.shared.elapsedSinceLaunchMs()
            let fromAtlas = assets?.loadedFromAtlas ?? false
            startup = (ms, fromAtlas)
            onStartupCompleted?(ms, fromAtlas)
        }
    }

    /// iPhone ayarlarındaki hedef yardımı tercihini sahneye uygular.
    func updateAimAssist(enabled: Bool, strength: Double) {
        aimAssistEnabled = enabled
        aimAssistStrength = strength
    }

    /// Apple Watch'tan gelen güncel nişangâh konumunu çizim döngüsünü kilitlemeden tampona yazar.
    nonisolated func updateAim(_ point: NormalizedPoint) {
        let clamped = point.clamped()
        pendingAim.withLock { $0 = clamped }
    }

    /// Apple Watch veya iPhone dokunmasından gelen ateş olayını işler.
    func handleFire(at point: NormalizedPoint) {
        let clamped = point.clamped()
        // Bir konum yazılıyorsa ateşi geciktirme, sonraki karede yeni konumu al.
        _ = pendingAim.withLockIfAvailable { $0 = nil }

        rawAim = clamped
        let assistResult = engine.assistedAim(
            for: rawAim,
            enabled: aimAssistEnabled,
            strength: aimAssistStrength
        )
        displayedAim = assistResult.point
        positionCrosshair(at: displayedAim)
        updateCrosshairVisual(locked: assistResult.lockedDuckID != nil)
        if options.effects { animateCrosshairShot() }

        let outcome = engine.fire(at: displayedAim)
        switch outcome {
        case .hit(let duckID, let points, let pos):
            PerformanceProfiler.shared.emitFireEvent(isHit: true)
            haptics?.playHit()
            if options.effects { spawnHitBurst(at: scenePoint(from: pos), points: points) }
            if let sprite = duckNodes[duckID] {
                sprite.removeAction(forKey: "flap")
                if let assets, let variant = duckVariants[duckID] {
                    sprite.texture = assets.duckHitTextures[variant]
                } else {
                    sprite.color = .brown
                }
                if let spin = fallSpinAction {
                    sprite.run(spin, withKey: "fallSpin")
                }
            }
        case .miss(let aimPos, let tauntMessage):
            PerformanceProfiler.shared.emitFireEvent(isHit: false)
            haptics?.playMiss()
            if options.effects { spawnMissRing(at: scenePoint(from: aimPos)) }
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
        if options.diagnostics { onPhoneTapFire?(norm) }
        handleFire(at: norm)
    }

    override func update(_ currentTime: TimeInterval) {
        guard !options.graphics || assets != nil else { return }
        let updateStart = options.diagnostics ? CACurrentMediaTime() : 0
        defer {
            if options.diagnostics {
                PerformanceProfiler.shared.recordSceneUpdate(durationMs: (CACurrentMediaTime() - updateStart) * 1000)
            }
        }

        let needsSetup = !isSceneBuilt
        if needsSetup { buildScene() }

        // FPS hesabı yalnızca oynanabilir sahnenin gerçek update aralıklarını içerir.
        // Fizik motoru SpriteKit zamanını kullanmaya devam eder.
        if options.diagnostics {
            let now = needsSetup ? CACurrentMediaTime() : updateStart
            if let previous = lastFrameTimestamp, now - previous > 0.020 {
                PerformanceProfiler.shared.emitFrameDrop(frameTimeMs: (now - previous) * 1000)
            }
            lastFrameTimestamp = now
            if let metrics = frameMeter.record(at: now) { onFrameMetrics?(metrics) }
        }

        let previous = lastUpdateTime
        lastUpdateTime = currentTime
        guard let previous, currentTime > previous else { return }
        let dt = currentTime - previous

        let input = pendingAim.withLockIfAvailable { point -> NormalizedPoint? in
            defer { point = nil }
            return point
        }
        if let input, let nextAim = input { rawAim = nextAim }

        engine.update(deltaTime: dt)
        syncDucks()
        if options.effects { updateClouds(dt: dt) }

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

    // MARK: - Nesne havuzları

    private func setupPools(with bundle: CartoonAssetBundle?) {
        for _ in 0..<24 {
            let feather = SKSpriteNode(texture: bundle?.featherTexture, color: .white, size: CGSize(width: 16, height: 8))
            feather.zPosition = 42
            featherPool.append(feather)
        }

        for _ in 0..<6 {
            let burst = SKSpriteNode(texture: bundle?.hitBurstTexture, color: .yellow, size: CGSize(width: 54, height: 54))
            burst.zPosition = 44
            hitBurstPool.append(burst)
        }

        for _ in 0..<8 {
            let ring = SKSpriteNode(texture: bundle?.missRingTexture, color: .white, size: CGSize(width: 30, height: 30))
            ring.zPosition = 40
            missRingPool.append(ring)
        }

        for _ in 0..<6 {
            let label = SKLabelNode(fontNamed: "AvenirNext-Heavy")
            label.fontSize = 23
            label.fontColor = SKColor(red: 1.0, green: 0.93, blue: 0.24, alpha: 1.0)
            label.zPosition = 46
            scoreLabelPool.append(label)
        }
    }

    // MARK: - Çevre kurulumu ve yerleşimi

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

    // MARK: - Ördekler

    private func syncDucks() {
        for duck in engine.ducks {
            let sprite: SKSpriteNode
            if let existing = duckNodes[duck.id] {
                sprite = existing
            } else {
                let variant = duck.colorVariant % (assets?.duckFlyFrames.count ?? 1)
                let created = SKSpriteNode(
                    texture: assets?.duckFlyFrames[variant][0],
                    color: .yellow,
                    size: CGSize(width: 74, height: 58)
                )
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
                let facing: CGFloat = duck.velocityX >= 0 ? 1.0 : -1.0
                if sprite.xScale != facing { sprite.xScale = facing }
                let tilt = CGFloat(min(max(duck.velocityY * 1.1, -0.25), 0.25)) * facing
                if sprite.zRotation != tilt { sprite.zRotation = tilt }
            }
        }

        // Tüm yeni kimlikler eklendi. Yalnızca bir ördek sahneden çıktıysa tara.
        guard duckNodes.count > engine.ducks.count else { return }
        staleDuckIDsBuffer.removeAll(keepingCapacity: true)
        for id in duckNodes.keys where !engine.ducks.contains(where: { $0.id == id }) {
            staleDuckIDsBuffer.append(id)
        }
        for id in staleDuckIDsBuffer {
            if let node = duckNodes.removeValue(forKey: id) {
                node.removeAllActions()
                node.removeFromParent()
            }
            duckVariants.removeValue(forKey: id)
        }
    }

    // MARK: - Modern Taktik Çizgi Film Nişangâh

    private func setupCrosshair(with bundle: CartoonAssetBundle?) {
        let side: CGFloat = bundle == nil ? 10 : 58
        let sprite = SKSpriteNode(texture: bundle?.crosshairNormalTexture, color: .red, size: CGSize(width: side, height: side))
        sprite.zPosition = 50
        crosshairLocked = false
        addChild(sprite)
        crosshairSprite = sprite
    }

    private func positionCrosshair(at point: NormalizedPoint) {
        let target = scenePoint(from: point)
        if crosshairSprite?.position != target { crosshairSprite?.position = target }
    }

    private func updateCrosshairVisual(locked: Bool) {
        guard crosshairLocked != locked, let sprite = crosshairSprite else { return }
        crosshairLocked = locked
        if let assets {
            sprite.texture = locked ? assets.crosshairLockedTexture : assets.crosshairNormalTexture
        } else {
            sprite.color = locked ? .green : .red
        }
        guard options.effects else { return }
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
        if animated && options.effects {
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

    // MARK: - Havuzlu görsel efektler

    private func spawnHitBurst(at point: CGPoint, points: Int) {
        if let burst = hitBurstPool.first(where: { $0.parent == nil }) {
            burst.removeAllActions()
            burst.position = point
            burst.alpha = 1.0
            burst.setScale(0.4)
            burst.zRotation = CGFloat.random(in: 0...(.pi))
            addChild(burst)
            burst.run(SKAction.sequence([
                SKAction.group([
                    SKAction.scale(to: 1.35, duration: 0.18),
                    SKAction.fadeOut(withDuration: 0.22)
                ]),
                SKAction.removeFromParent()
            ]))
        }

        if let label = scoreLabelPool.first(where: { $0.parent == nil }) {
            label.removeAllActions()
            label.text = "+\(points)"
            label.position = point
            label.alpha = 1.0
            label.setScale(0.8)
            addChild(label)
            label.run(SKAction.sequence([
                SKAction.group([
                    SKAction.scale(to: 1.15, duration: 0.14),
                    SKAction.moveBy(x: 0, y: 42, duration: 0.52),
                    SKAction.fadeOut(withDuration: 0.52)
                ]),
                SKAction.removeFromParent()
            ]))
        }

        var spawned = 0
        for feather in featherPool where feather.parent == nil {
            feather.removeAllActions()
            feather.position = point
            feather.alpha = 1.0
            feather.zRotation = CGFloat.random(in: 0...(.pi * 2))
            addChild(feather)

            let dx = CGFloat.random(in: -54...54)
            let dy = CGFloat.random(in: -24...52)
            feather.run(SKAction.sequence([
                SKAction.group([
                    SKAction.moveBy(x: dx, y: dy, duration: 0.46),
                    SKAction.rotate(byAngle: .pi * 1.4, duration: 0.46),
                    SKAction.fadeOut(withDuration: 0.46)
                ]),
                SKAction.removeFromParent()
            ]))
            spawned += 1
            if spawned >= 6 { break }
        }
    }

    private func spawnMissRing(at point: CGPoint) {
        guard let ring = missRingPool.first(where: { $0.parent == nil }) else { return }
        ring.removeAllActions()
        ring.position = point
        ring.alpha = 0.9
        ring.setScale(0.55)
        addChild(ring)
        ring.run(SKAction.sequence([
            SKAction.group([
                SKAction.scale(to: 1.85, duration: 0.24),
                SKAction.fadeOut(withDuration: 0.24)
            ]),
            SKAction.removeFromParent()
        ]))
    }

    private func scenePoint(from norm: NormalizedPoint) -> CGPoint {
        CGPoint(x: CGFloat(norm.x) * size.width, y: CGFloat(norm.y) * size.height)
    }

    private func publishHUD() {
        guard options.ui else { return }
        onHUDUpdate?(engine.score, engine.hits, engine.misses)
    }
}
