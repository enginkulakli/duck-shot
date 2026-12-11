import SpriteKit
import DuckShotCore

/// Yatay iPhone ekranı için SpriteKit oyun sahnesi.
/// Tamamen özgün vektör çizimler (SKShapeNode) kullanır; Nintendo Duck Hunt'a ait
/// hiçbir görsel, ses veya karakter içermez.
final class GameScene: SKScene {
    var onHUDUpdate: ((Int, Int, Int) -> Void)?
    var onPhoneTapFire: ((NormalizedPoint) -> Void)?
    var onFPSUpdate: ((Double) -> Void)?

    private var engine = GameEngine()
    private let haptics = HapticFeedbackManager()

    private var duckNodes: [UUID: SKNode] = [:]
    private var crosshairNode = SKNode()
    private var mascotContainer = SKNode()
    private var mascotBubbleLabel = SKLabelNode(fontNamed: "AvenirNext-Bold")
    private var clouds: [SKNode] = []

    private var lastUpdateTime: TimeInterval = 0
    private var currentAim: NormalizedPoint = .center
    private let aimLock = NSLock()
    private var pendingAim: NormalizedPoint?
    private var mascotShown = false

    private var fpsFrameCount: Int = 0
    private var fpsWindowStart: TimeInterval = 0

    override func didMove(to view: SKView) {
        scaleMode = .resizeFill
        backgroundColor = SKColor(red: 0.48, green: 0.78, blue: 0.98, alpha: 1.0)
        rebuildEnvironment()
        setupCrosshair()
        setupOriginalMascot()
        publishHUD()
    }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        guard size.width > 0, size.height > 0 else { return }
        rebuildEnvironment()
        positionCrosshair(at: currentAim)
        positionMascot(visible: mascotShown, animated: false)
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
        currentAim = clamped
        positionCrosshair(at: currentAim)
        animateCrosshairShot()

        let outcome = engine.fire(at: currentAim)
        switch outcome {
        case .hit(let duckID, let points, let pos):
            haptics.playHit()
            spawnHitBurst(at: scenePoint(from: pos), points: points)
            if let node = duckNodes[duckID] {
                node.removeAction(forKey: "flap")
                node.run(SKAction.repeatForever(SKAction.rotate(byAngle: .pi * 2, duration: 0.45)))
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
            node.removeFromParent()
        }
        duckNodes.removeAll()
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

        // Sensör verisini çizim karesi başına en fazla 1 kez uygula (sensör <-> çizim ayrımı).
        aimLock.lock()
        let nextAim = pendingAim
        pendingAim = nil
        aimLock.unlock()
        if let nextAim {
            currentAim = nextAim
            positionCrosshair(at: currentAim)
        }

        // Canlı FPS ölçümü (saniyede 1 kez raporlanır).
        fpsFrameCount += 1
        let fpsElapsed = currentTime - fpsWindowStart
        if fpsElapsed >= 1.0 {
            let measuredFPS = Double(fpsFrameCount) / fpsElapsed
            fpsFrameCount = 0
            fpsWindowStart = currentTime
            onFPSUpdate?(measuredFPS)
        }

        engine.update(deltaTime: dt)
        syncDucks()
        updateClouds(dt: dt)

        // Maskot süresi dolduğunda çimenlerin arkasına geri indir.
        if mascotShown && !engine.mascotTaunt.isVisible {
            mascotShown = false
            positionMascot(visible: false, animated: true)
        }
    }

    // MARK: - Sahne Katmanları (Gökyüzü, Bulutlar, Çimenlik)

    private func rebuildEnvironment() {
        children
            .filter { $0.name == "envLayer" }
            .forEach { $0.removeFromParent() }
        clouds.removeAll()

        guard size.width > 0, size.height > 0 else { return }

        // Güneş
        let sun = SKShapeNode(circleOfRadius: min(size.width, size.height) * 0.085)
        sun.name = "envLayer"
        sun.fillColor = SKColor(red: 1.0, green: 0.91, blue: 0.45, alpha: 1.0)
        sun.strokeColor = SKColor(red: 1.0, green: 0.96, blue: 0.72, alpha: 0.8)
        sun.lineWidth = 4
        sun.position = CGPoint(x: size.width * 0.88, y: size.height * 0.84)
        sun.zPosition = -20
        addChild(sun)

        // Bulutlar
        for i in 0..<3 {
            let cloud = makeCloudNode()
            cloud.name = "envLayer"
            cloud.position = CGPoint(
                x: size.width * (0.2 + CGFloat(i) * 0.32),
                y: size.height * (0.72 + CGFloat(i % 2) * 0.11)
            )
            cloud.zPosition = -15
            addChild(cloud)
            clouds.append(cloud)
        }

        let grassHeight = size.height * CGFloat(engine.grassLineY)

        // Uzak tepe katmanı
        let hillsPath = CGMutablePath()
        hillsPath.move(to: CGPoint(x: 0, y: 0))
        hillsPath.addLine(to: CGPoint(x: 0, y: grassHeight * 1.15))
        hillsPath.addQuadCurve(
            to: CGPoint(x: size.width * 0.5, y: grassHeight * 1.1),
            control: CGPoint(x: size.width * 0.25, y: grassHeight * 1.55)
        )
        hillsPath.addQuadCurve(
            to: CGPoint(x: size.width, y: grassHeight * 1.15),
            control: CGPoint(x: size.width * 0.78, y: grassHeight * 1.48)
        )
        hillsPath.addLine(to: CGPoint(x: size.width, y: 0))
        hillsPath.closeSubpath()

        let hills = SKShapeNode(path: hillsPath)
        hills.name = "envLayer"
        hills.fillColor = SKColor(red: 0.27, green: 0.65, blue: 0.31, alpha: 1.0)
        hills.strokeColor = .clear
        hills.zPosition = -5
        addChild(hills)

        // Ön çimenlik katmanı (düşen ördek ve maskot bunun arkasından çıkar/iner)
        let grassRect = SKShapeNode(rect: CGRect(x: 0, y: 0, width: size.width, height: grassHeight))
        grassRect.name = "envLayer"
        grassRect.fillColor = SKColor(red: 0.18, green: 0.54, blue: 0.23, alpha: 1.0)
        grassRect.strokeColor = SKColor(red: 0.14, green: 0.44, blue: 0.18, alpha: 1.0)
        grassRect.lineWidth = 2
        grassRect.zPosition = 20
        addChild(grassRect)
    }

    private func makeCloudNode() -> SKNode {
        let group = SKNode()
        let parts: [(CGFloat, CGFloat, CGFloat)] = [(-22, 0, 18), (0, 8, 24), (24, 0, 18)]
        for (x, y, r) in parts {
            let puff = SKShapeNode(circleOfRadius: r)
            puff.fillColor = SKColor(white: 1.0, alpha: 0.85)
            puff.strokeColor = .clear
            puff.position = CGPoint(x: x, y: y)
            group.addChild(puff)
        }
        return group
    }

    private func updateClouds(dt: TimeInterval) {
        guard size.width > 0 else { return }
        for (idx, cloud) in clouds.enumerated() {
            cloud.position.x += CGFloat(14 + idx * 5) * CGFloat(dt)
            if cloud.position.x > size.width + 60 {
                cloud.position.x = -60
            }
        }
    }

    // MARK: - Özgün Ördek Çizimi ve Senkronizasyon

    private func syncDucks() {
        let activeIDs = Set(engine.ducks.map(\.id))

        // Sahneden çıkan ördekleri kaldır.
        for (id, node) in duckNodes where !activeIDs.contains(id) {
            node.removeFromParent()
            duckNodes.removeValue(forKey: id)
        }

        // Mevcut ve yeni ördekleri güncelle.
        for duck in engine.ducks {
            let node: SKNode
            if let existing = duckNodes[duck.id] {
                node = existing
            } else {
                let created = makeOriginalDuckNode(variant: duck.colorVariant)
                created.zPosition = 10
                addChild(created)
                duckNodes[duck.id] = created
                node = created
            }

            node.position = scenePoint(from: duck.position)
            if duck.state == .flying {
                node.xScale = duck.velocityX >= 0 ? 1.0 : -1.0
            }
        }
    }

    private func makeOriginalDuckNode(variant: Int) -> SKNode {
        let root = SKNode()

        let bodyColors: [SKColor] = [
            SKColor(red: 0.16, green: 0.45, blue: 0.56, alpha: 1.0), // Deniz mavisi
            SKColor(red: 0.55, green: 0.36, blue: 0.22, alpha: 1.0), // Kestane
            SKColor(red: 0.84, green: 0.62, blue: 0.14, alpha: 1.0)  // Altın (150 puan)
        ]
        let bodyColor = bodyColors[variant % bodyColors.count]

        // Gövde
        let body = SKShapeNode(ellipseOf: CGSize(width: 46, height: 24))
        body.fillColor = bodyColor
        body.strokeColor = SKColor(white: 0.12, alpha: 0.6)
        body.lineWidth = 1.5
        root.addChild(body)

        // Baş
        let head = SKShapeNode(circleOfRadius: 11)
        head.fillColor = variant == 2 ? SKColor(red: 0.96, green: 0.78, blue: 0.22, alpha: 1.0) : SKColor(red: 0.13, green: 0.46, blue: 0.29, alpha: 1.0)
        head.strokeColor = SKColor(white: 0.12, alpha: 0.6)
        head.lineWidth = 1.5
        head.position = CGPoint(x: 20, y: 10)
        root.addChild(head)

        // Göz
        let eye = SKShapeNode(circleOfRadius: 2.3)
        eye.fillColor = .white
        eye.strokeColor = .black
        eye.lineWidth = 1
        eye.position = CGPoint(x: 24, y: 12)
        root.addChild(eye)

        // Gaga
        let beakPath = CGMutablePath()
        beakPath.move(to: CGPoint(x: 29, y: 12))
        beakPath.addLine(to: CGPoint(x: 41, y: 9))
        beakPath.addLine(to: CGPoint(x: 29, y: 6))
        beakPath.closeSubpath()
        let beak = SKShapeNode(path: beakPath)
        beak.fillColor = SKColor(red: 0.98, green: 0.58, blue: 0.12, alpha: 1.0)
        beak.strokeColor = .clear
        root.addChild(beak)

        // Hareketli kanat
        let wingPath = CGMutablePath()
        wingPath.move(to: CGPoint(x: -6, y: 2))
        wingPath.addQuadCurve(to: CGPoint(x: -14, y: 24), control: CGPoint(x: 8, y: 18))
        wingPath.addQuadCurve(to: CGPoint(x: 10, y: 2), control: CGPoint(x: 4, y: 12))
        wingPath.closeSubpath()
        let wing = SKShapeNode(path: wingPath)
        wing.fillColor = SKColor(white: 0.95, alpha: 0.9)
        wing.strokeColor = SKColor(white: 0.2, alpha: 0.5)
        wing.lineWidth = 1.2
        root.addChild(wing)

        let flapUp = SKAction.scaleY(to: 1.15, duration: 0.14)
        let flapDown = SKAction.scaleY(to: -0.65, duration: 0.14)
        wing.run(SKAction.repeatForever(SKAction.sequence([flapUp, flapDown])), withKey: "flap")

        return root
    }

    // MARK: - Nişangâh

    private func setupCrosshair() {
        crosshairNode.removeFromParent()
        crosshairNode = SKNode()
        crosshairNode.zPosition = 50

        let outer = SKShapeNode(circleOfRadius: 22)
        outer.strokeColor = SKColor(red: 0.95, green: 0.16, blue: 0.16, alpha: 0.95)
        outer.lineWidth = 2.5
        outer.fillColor = SKColor(red: 1.0, green: 0.2, blue: 0.2, alpha: 0.08)
        crosshairNode.addChild(outer)

        let hLine = SKShapeNode(rectOf: CGSize(width: 54, height: 2))
        hLine.fillColor = outer.strokeColor
        hLine.strokeColor = .clear
        crosshairNode.addChild(hLine)

        let vLine = SKShapeNode(rectOf: CGSize(width: 2, height: 54))
        vLine.fillColor = outer.strokeColor
        vLine.strokeColor = .clear
        crosshairNode.addChild(vLine)

        let dot = SKShapeNode(circleOfRadius: 3)
        dot.fillColor = .yellow
        dot.strokeColor = .clear
        crosshairNode.addChild(dot)

        addChild(crosshairNode)
        positionCrosshair(at: currentAim)
    }

    private func positionCrosshair(at point: NormalizedPoint) {
        crosshairNode.position = scenePoint(from: point)
    }

    private func animateCrosshairShot() {
        crosshairNode.removeAction(forKey: "shotPulse")
        let pulse = SKAction.sequence([
            SKAction.scale(to: 1.35, duration: 0.05),
            SKAction.scale(to: 1.0, duration: 0.09)
        ])
        crosshairNode.run(pulse, withKey: "shotPulse")
    }

    // MARK: - Özgün Çizgi Karakter ("Kıkırdayan Tilki" - Iskalama Tepkisi)

    private func setupOriginalMascot() {
        mascotContainer.removeFromParent()
        mascotContainer = SKNode()
        mascotContainer.zPosition = 15 // Çimenlik (20) arkasında, gökyüzü (-20) önünde.

        // Tilki başı (özgün geometrik tasarım)
        let head = SKShapeNode(circleOfRadius: 26)
        head.fillColor = SKColor(red: 0.93, green: 0.45, blue: 0.14, alpha: 1.0)
        head.strokeColor = SKColor(red: 0.45, green: 0.18, blue: 0.05, alpha: 1.0)
        head.lineWidth = 2
        mascotContainer.addChild(head)

        // Beyaz yanak vurguları
        let cheek = SKShapeNode(ellipseOf: CGSize(width: 34, height: 18))
        cheek.fillColor = SKColor(white: 0.98, alpha: 1.0)
        cheek.strokeColor = .clear
        cheek.position = CGPoint(x: 0, y: -9)
        mascotContainer.addChild(cheek)

        // Sol ve sağ üçgen tilki kulakları
        for side in [-1.0, 1.0] {
            let earPath = CGMutablePath()
            earPath.move(to: CGPoint(x: side * 8, y: 18))
            earPath.addLine(to: CGPoint(x: side * 24, y: 40))
            earPath.addLine(to: CGPoint(x: side * 24, y: 12))
            earPath.closeSubpath()
            let ear = SKShapeNode(path: earPath)
            ear.fillColor = head.fillColor
            ear.strokeColor = head.strokeColor
            ear.lineWidth = 2
            mascotContainer.addChild(ear)
        }

        // Minik yeşil keşif şapkası (tamamen özgün silüet)
        let hat = SKShapeNode(rectOf: CGSize(width: 30, height: 10), cornerRadius: 4)
        hat.fillColor = SKColor(red: 0.14, green: 0.48, blue: 0.28, alpha: 1.0)
        hat.strokeColor = .clear
        hat.position = CGPoint(x: 0, y: 24)
        mascotContainer.addChild(hat)

        // Gülümseyen kısık gözler (^ ^)
        for side in [-1.0, 1.0] {
            let eyePath = CGMutablePath()
            eyePath.move(to: CGPoint(x: side * 12 - 5, y: 4))
            eyePath.addQuadCurve(to: CGPoint(x: side * 12 + 5, y: 4), control: CGPoint(x: side * 12, y: 11))
            let eye = SKShapeNode(path: eyePath)
            eye.strokeColor = .black
            eye.lineWidth = 2.4
            mascotContainer.addChild(eye)
        }

        // Burun
        let nose = SKShapeNode(circleOfRadius: 3.5)
        nose.fillColor = .black
        nose.strokeColor = .clear
        nose.position = CGPoint(x: 0, y: -4)
        mascotContainer.addChild(nose)

        // Konuşma balonu
        let bubble = SKShapeNode(rectOf: CGSize(width: 175, height: 34), cornerRadius: 12)
        bubble.fillColor = .white
        bubble.strokeColor = SKColor(white: 0.2, alpha: 0.8)
        bubble.lineWidth = 1.5
        bubble.position = CGPoint(x: 0, y: 60)
        mascotContainer.addChild(bubble)

        mascotBubbleLabel = SKLabelNode(fontNamed: "AvenirNext-Bold")
        mascotBubbleLabel.fontSize = 13
        mascotBubbleLabel.fontColor = .black
        mascotBubbleLabel.verticalAlignmentMode = .center
        mascotBubbleLabel.position = CGPoint(x: 0, y: 60)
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
        let targetY = visible ? (grassY + 26) : (grassY - 56)

        mascotContainer.removeAllActions()
        if animated {
            let move = SKAction.move(to: CGPoint(x: targetX, y: targetY), duration: 0.2)
            move.timingMode = .easeOut
            if visible {
                let wiggle = SKAction.sequence([
                    SKAction.rotate(byAngle: 0.08, duration: 0.09),
                    SKAction.rotate(byAngle: -0.16, duration: 0.14),
                    SKAction.rotate(byAngle: 0.08, duration: 0.09)
                ])
                mascotContainer.run(SKAction.sequence([move, SKAction.repeat(wiggle, count: 2)]))
            } else {
                mascotContainer.run(move)
            }
        } else {
            mascotContainer.position = CGPoint(x: targetX, y: targetY)
            mascotContainer.zRotation = 0
        }
    }

    // MARK: - Görsel Efektler

    private func spawnHitBurst(at point: CGPoint, points: Int) {
        let label = SKLabelNode(fontNamed: "AvenirNext-Heavy")
        label.text = "+\(points)"
        label.fontSize = 22
        label.fontColor = SKColor(red: 1.0, green: 0.92, blue: 0.25, alpha: 1.0)
        label.position = point
        label.zPosition = 45
        addChild(label)

        label.run(SKAction.sequence([
            SKAction.group([
                SKAction.moveBy(x: 0, y: 38, duration: 0.55),
                SKAction.fadeOut(withDuration: 0.55)
            ]),
            SKAction.removeFromParent()
        ]))

        // Tüy parçacıkları
        for _ in 0..<6 {
            let feather = SKShapeNode(ellipseOf: CGSize(width: 8, height: 4))
            feather.fillColor = .white
            feather.strokeColor = .clear
            feather.position = point
            feather.zPosition = 40
            addChild(feather)

            let dx = CGFloat.random(in: -45...45)
            let dy = CGFloat.random(in: -25...45)
            feather.run(SKAction.sequence([
                SKAction.group([
                    SKAction.moveBy(x: dx, y: dy, duration: 0.45),
                    SKAction.rotate(byAngle: .pi, duration: 0.45),
                    SKAction.fadeOut(withDuration: 0.45)
                ]),
                SKAction.removeFromParent()
            ]))
        }
    }

    private func spawnMissRing(at point: CGPoint) {
        let ring = SKShapeNode(circleOfRadius: 10)
        ring.strokeColor = SKColor(white: 1.0, alpha: 0.85)
        ring.lineWidth = 2
        ring.fillColor = .clear
        ring.position = point
        ring.zPosition = 40
        addChild(ring)

        ring.run(SKAction.sequence([
            SKAction.group([
                SKAction.scale(to: 2.2, duration: 0.25),
                SKAction.fadeOut(withDuration: 0.25)
            ]),
            SKAction.removeFromParent()
        ]))
    }

    private func scenePoint(from norm: NormalizedPoint) -> CGPoint {
        CGPoint(x: CGFloat(norm.x) * size.width, y: CGFloat(norm.y) * size.height)
    }

    private func publishHUD() {
        onHUDUpdate?(engine.score, engine.hits, engine.misses)
    }
}
