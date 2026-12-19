import RealityKit
import UIKit
import simd

/// 爱心、星星、亮点的小粒子：碰到东西时迸出来，魔法棒画出来的星光也是它
final class Sparkles {
    enum Kind { case heart, star, dot, snow }

    private struct P {
        let e: ModelEntity
        var v: SIMD3<Float>
        var life: Float
        let maxLife: Float
        var spin: Float
        let spinSpeed: Float
        let size: Float
        let gravity: Float
        let drag: Float
        let flat: Bool
    }

    let anchor = AnchorEntity(world: .zero)
    private var ps: [P] = []
    private let maxCount = 320
    private let heart = Meshes.heart(1, depth: 0.25)
    private let star = Meshes.star(1, depth: 0.18)
    private let dot = MeshResource.generateSphere(radius: 0.5)
    private let colors: [UnlitMaterial]
    private let snowMat = UnlitMaterial(color: .white)

    init() {
        colors = [Pastel.pink, Pastel.rose, Pastel.butter, Pastel.lavender, Pastel.mint, Pastel.sky, .white].map { UnlitMaterial(color: $0) }
    }

    private func spawn(_ kind: Kind, at pos: SIMD3<Float>, v: SIMD3<Float>, size: Float, life: Float, gravity: Float, drag: Float, color: UnlitMaterial? = nil) {
        if ps.count >= maxCount, let old = ps.first { old.e.removeFromParent(); ps.removeFirst() }
        let mesh: MeshResource
        switch kind {
        case .heart: mesh = heart
        case .star: mesh = star
        case .dot, .snow: mesh = dot
        }
        let mat = kind == .snow ? snowMat : (color ?? colors.randomElement()!)
        let e = ModelEntity(mesh: mesh, materials: [mat])
        e.position = pos
        e.scale = SIMD3<Float>(repeating: size * 0.2)
        anchor.addChild(e)
        ps.append(P(e: e, v: v, life: life, maxLife: life, spin: .random(in: 0...6), spinSpeed: .random(in: -3...3), size: size, gravity: gravity, drag: drag, flat: kind == .heart || kind == .star))
    }

    /// 碰一下迸出一团
    func burst(at pos: SIMD3<Float>, count: Int = 12, kinds: [Kind] = [.heart, .star, .dot], speed: Float = 0.5, up: Float = 0.35, size: Float = 0.03) {
        for _ in 0..<count {
            var d = SIMD3<Float>(.random(in: -1...1), .random(in: -0.2...1), .random(in: -1...1))
            if simd_length(d) < 0.01 { d = [0, 1, 0] }
            let v = simd_normalize(d) * speed * .random(in: 0.4...1) + SIMD3<Float>(0, up, 0)
            spawn(kinds.randomElement()!, at: pos, v: v, size: size * .random(in: 0.6...1.2), life: .random(in: 0.9...1.6), gravity: 0.5, drag: 1.8)
        }
    }

    /// 一串爱心慢慢飘上去
    func hearts(at pos: SIMD3<Float>, count: Int = 6) {
        for i in 0..<count {
            let v = SIMD3<Float>(.random(in: -0.08...0.08), 0.18 + Float(i) * 0.03, .random(in: -0.08...0.08))
            spawn(.heart, at: pos + SIMD3<Float>(.random(in: -0.04...0.04), 0, .random(in: -0.04...0.04)), v: v, size: .random(in: 0.025...0.045), life: .random(in: 1.4...2.2), gravity: -0.05, drag: 0.6, color: colors[Int.random(in: 0...1)])
        }
    }

    /// 魔法棒：指尖留下会停在空中的星光
    func trail(at pos: SIMD3<Float>) {
        spawn(.star, at: pos, v: SIMD3<Float>(.random(in: -0.02...0.02), .random(in: 0...0.03), .random(in: -0.02...0.02)), size: .random(in: 0.012...0.022), life: 3.2, gravity: -0.004, drag: 3)
        if Bool.random() {
            spawn(.dot, at: pos + SIMD3<Float>(.random(in: -0.01...0.01), .random(in: -0.01...0.01), .random(in: -0.01...0.01)), v: .zero, size: 0.008, life: 2.4, gravity: 0, drag: 3)
        }
    }

    /// 从一个范围上方飘下来的小雪粒
    func snowfall(center: SIMD3<Float>, radius: Float, count: Int = 30) {
        for _ in 0..<count {
            let a = Float.random(in: 0...(2 * .pi)), r = Float.random(in: 0...radius)
            let p = center + SIMD3<Float>(cos(a) * r, .random(in: 0...0.15), sin(a) * r)
            spawn(.snow, at: p, v: SIMD3<Float>(0, -0.05, 0), size: .random(in: 0.008...0.014), life: .random(in: 1.5...2.5), gravity: 0.04, drag: 0.5)
        }
    }

    func update(_ dt: Float, camera: SIMD3<Float>) {
        var keep: [P] = []
        keep.reserveCapacity(ps.count)
        for var p in ps {
            p.life -= dt
            if p.life <= 0 { p.e.removeFromParent(); continue }
            p.v.y -= p.gravity * dt
            p.v *= exp(-p.drag * dt)
            var pos = p.e.position
            pos += p.v * dt
            p.e.position = pos
            p.spin += p.spinSpeed * dt
            let age = 1 - p.life / p.maxLife
            let grow = min(1, age * 8)
            let fade = min(1, p.life / (p.maxLife * 0.35))
            p.e.scale = SIMD3<Float>(repeating: max(0.001, p.size * grow * fade))
            if p.flat {
                let to = camera - pos
                if simd_length(to) > 0.001 {
                    p.e.orientation = simd_quatf(from: [0, 0, 1], to: simd_normalize(to)) * simd_quatf(angle: sin(p.spin) * 0.5, axis: [0, 0, 1])
                }
            }
            keep.append(p)
        }
        ps = keep
    }

    func clear() {
        for p in ps { p.e.removeFromParent() }
        ps.removeAll()
    }
}
