import Foundation

/// Ördek durumu: uçuyor veya vurulup düşüyor.
public enum DuckState: Equatable, Sendable {
    case flying
    case falling
}

/// Normalize [0, 1] x [0, 1] oyun alanında yaşayan bir ördek varlığı.
public struct DuckEntity: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var position: NormalizedPoint
    /// Saniyedeki normalize hız vektörü.
    public var velocityX: Double
    public var velocityY: Double
    /// Normalize çarpışma yarıçapı.
    public var hitRadius: Double
    public var state: DuckState
    /// Ördeğin görsel renk varyantı (0, 1, 2).
    public var colorVariant: Int
    /// Vurulduğunda kazandırdığı puan.
    public var points: Int

    public init(
        id: UUID = UUID(),
        position: NormalizedPoint,
        velocityX: Double,
        velocityY: Double,
        hitRadius: Double = 0.068,
        state: DuckState = .flying,
        colorVariant: Int = 0,
        points: Int = 100
    ) {
        self.id = id
        self.position = position
        self.velocityX = velocityX
        self.velocityY = velocityY
        self.hitRadius = hitRadius
        self.state = state
        self.colorVariant = colorVariant
        self.points = points
    }
}

/// Bir atışın sonucu.
public enum ShotOutcome: Equatable, Sendable {
    case hit(duckID: UUID, pointsAwarded: Int, hitPosition: NormalizedPoint)
    case miss(aimPosition: NormalizedPoint, tauntMessage: String)
}

/// Iskalama durumunda ekranda beliren özgün "Kıkırdayan Tilki" maskotunun durumu.
public struct MascotTauntState: Equatable, Sendable {
    public var isVisible: Bool
    public var message: String
    public var remainingSeconds: Double

    public static let hidden = MascotTauntState(isVisible: false, message: "", remainingSeconds: 0)

    public init(isVisible: Bool, message: String, remainingSeconds: Double) {
        self.isVisible = isVisible
        self.message = message
        self.remainingSeconds = remainingSeconds
    }
}

/// Saf Swift oyun mantığı motoru (SpriteKit'ten bağımsız birim test edilebilir).
public struct GameEngine: Sendable {
    public private(set) var ducks: [DuckEntity] = []
    public private(set) var score: Int = 0
    public private(set) var hits: Int = 0
    public private(set) var misses: Int = 0
    public private(set) var mascotTaunt: MascotTauntState = .hidden

    /// Çimenlik üst sınırı (normalize y). Ördekler bunun üstünde uçar,
    /// vurulunca bunun altına düşüp sahneden çıkar.
    public let grassLineY: Double = 0.24
    public let maxActiveDucks: Int = 3

    private var spawnCooldown: Double = 0.4
    private var tauntIndex: Int = 0

    private let tauntMessages: [String] = [
        "Haha! Iskaladın!",
        "Ördek çoktan uçtu!",
        "Nişangâhı kalibre et!",
        "Bir dahaki sefere!"
    ]

    public init() {}

    /// Oyunu başlangıç durumuna döndürür.
    public mutating func reset() {
        ducks.removeAll()
        score = 0
        hits = 0
        misses = 0
        mascotTaunt = .hidden
        spawnCooldown = 0.2
    }

    /// Oyun fiziğini `dt` saniye ilerletir.
    public mutating func update(deltaTime dt: Double) {
        let clampedDT = min(max(dt, 0.0), 0.1)

        // Maskot alay süresini azalt.
        if mascotTaunt.isVisible {
            mascotTaunt.remainingSeconds -= clampedDT
            if mascotTaunt.remainingSeconds <= 0 {
                mascotTaunt = .hidden
            }
        }

        // Ördekleri hareket ettir.
        for index in ducks.indices {
            switch ducks[index].state {
            case .flying:
                ducks[index].position.x += ducks[index].velocityX * clampedDT
                ducks[index].position.y += ducks[index].velocityY * clampedDT

                // Gökyüzü dikey sınırlarından (çimenlik üstü – üst kenar) yumuşak sekme.
                if ducks[index].position.y > 0.90 {
                    ducks[index].position.y = 0.90
                    ducks[index].velocityY = -abs(ducks[index].velocityY)
                } else if ducks[index].position.y < grassLineY + 0.08 {
                    ducks[index].position.y = grassLineY + 0.08
                    ducks[index].velocityY = abs(ducks[index].velocityY)
                }

                // Yatay sınırda ters yöne dön (ördek ekranda kalır ve rastgele yön değiştirir).
                if ducks[index].position.x > 0.96 {
                    ducks[index].position.x = 0.96
                    ducks[index].velocityX = -abs(ducks[index].velocityX)
                } else if ducks[index].position.x < 0.04 {
                    ducks[index].position.x = 0.04
                    ducks[index].velocityX = abs(ducks[index].velocityX)
                }

            case .falling:
                // Yerçekimi ile hızlı düşüş.
                ducks[index].velocityY -= 1.8 * clampedDT
                ducks[index].position.y += ducks[index].velocityY * clampedDT
            }
        }

        // Çimenliğin altına düşen vurulmuş ördekleri temizle.
        ducks.removeAll { $0.state == .falling && $0.position.y < grassLineY - 0.12 }

        // Yeni ördek doğurma zamanlayıcısı.
        let flyingCount = ducks.filter { $0.state == .flying }.count
        if flyingCount < maxActiveDucks {
            spawnCooldown -= clampedDT
            if spawnCooldown <= 0 {
                spawnRandomDuck()
                spawnCooldown = Double.random(in: 0.7...1.5)
            }
        }
    }

    /// Rastgele kenardan, rastgele yönde uçan yeni bir ördek oluşturur.
    @discardableResult
    public mutating func spawnRandomDuck() -> DuckEntity {
        let fromLeft = Bool.random()
        let startX = fromLeft ? 0.06 : 0.94
        let startY = Double.random(in: (grassLineY + 0.14)...0.84)
        let speedX = Double.random(in: 0.16...0.30) * (fromLeft ? 1.0 : -1.0)
        let speedY = Double.random(in: -0.14...0.14)
        let variant = Int.random(in: 0...2)
        let points = variant == 2 ? 150 : 100

        let duck = DuckEntity(
            position: NormalizedPoint(x: startX, y: startY),
            velocityX: speedX,
            velocityY: speedY,
            hitRadius: 0.072,
            state: .flying,
            colorVariant: variant,
            points: points
        )
        ducks.append(duck)
        return duck
    }

    /// Testler veya özel senaryolar için deterministik ördek ekler.
    public mutating func addDuck(_ duck: DuckEntity) {
        ducks.append(duck)
    }

    /// Belirtilen normalize nişangâh noktasına ateş eder; isabet veya ıskalama sonucunu döndürür.
    public mutating func fire(at aim: NormalizedPoint) -> ShotOutcome {
        // En yakın uçan ördeği kontrol et.
        var bestIndex: Int?
        var bestDistance = Double.greatestFiniteMagnitude

        for (index, duck) in ducks.enumerated() where duck.state == .flying {
            let dx = duck.position.x - aim.x
            let dy = duck.position.y - aim.y
            let dist = (dx * dx + dy * dy).squareRoot()
            if dist <= duck.hitRadius && dist < bestDistance {
                bestDistance = dist
                bestIndex = index
            }
        }

        if let hitIdx = bestIndex {
            ducks[hitIdx].state = .falling
            ducks[hitIdx].velocityX = 0
            ducks[hitIdx].velocityY = -0.25
            let points = ducks[hitIdx].points
            let id = ducks[hitIdx].id
            let pos = ducks[hitIdx].position
            score += points
            hits += 1
            return .hit(duckID: id, pointsAwarded: points, hitPosition: pos)
        } else {
            misses += 1
            let message = tauntMessages[tauntIndex % tauntMessages.count]
            tauntIndex += 1
            mascotTaunt = MascotTauntState(
                isVisible: true,
                message: message,
                remainingSeconds: 1.7
            )
            return .miss(aimPosition: aim, tauntMessage: message)
        }
    }

    /// Hafif hedef yardımı: nişangâh uçan bir ördeğe yakınsa (`assistRadius` içinde),
    /// nişangâhı nazikçe ördeğe doğru çeker ve kilitlenilen ördeğin ID'sini döndürür.
    public func assistedAim(
        for rawAim: NormalizedPoint,
        enabled: Bool,
        strength: Double
    ) -> (point: NormalizedPoint, lockedDuckID: UUID?) {
        let clampedRaw = rawAim.clamped()
        guard enabled, strength > 0.01 else {
            return (clampedRaw, nil)
        }

        let clampedStrength = min(max(strength, 0.0), 0.65)
        let assistRadius = 0.145
        var bestDuck: DuckEntity?
        var bestDist = Double.greatestFiniteMagnitude

        for duck in ducks where duck.state == .flying {
            let dx = duck.position.x - clampedRaw.x
            let dy = duck.position.y - clampedRaw.y
            let dist = (dx * dx + dy * dy).squareRoot()
            if dist <= assistRadius && dist < bestDist {
                bestDist = dist
                bestDuck = duck
            }
        }

        guard let target = bestDuck else {
            return (clampedRaw, nil)
        }

        // Yaklaştıkça yumuşak artan manyetik çekim faktörü (ani sıçrama yapmaz).
        let proximity = max(0.0, 1.0 - (bestDist / assistRadius))
        let pull = proximity * clampedStrength
        let assisted = NormalizedPoint(
            x: clampedRaw.x + (target.position.x - clampedRaw.x) * pull,
            y: clampedRaw.y + (target.position.y - clampedRaw.y) * pull
        ).clamped()
        return (assisted, target.id)
    }

    /// İsabet yüzdesi (0–100).
    public var accuracyPercent: Double {
        let total = hits + misses
        guard total > 0 else { return 0 }
        return (Double(hits) / Double(total)) * 100.0
    }
}
