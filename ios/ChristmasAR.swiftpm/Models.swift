import RealityKit
import UIKit
import simd

enum Item: String, CaseIterable, Identifiable {
    case tree, snowman, gift, bell, bauble, cane, lantern, snowballs, wreath, textCN, textEN
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tree: return "圣诞树"
        case .snowman: return "雪人"
        case .gift: return "礼物"
        case .bell: return "铃铛"
        case .bauble: return "彩球"
        case .cane: return "拐杖糖"
        case .lantern: return "提灯"
        case .snowballs: return "雪球"
        case .wreath: return "花环"
        case .textCN: return "圣诞快乐"
        case .textEN: return "Merry Christmas"
        }
    }
    /// 会掉落、能被手推动的物体
    var dynamic: Bool { [.gift, .snowballs, .bauble, .bell].contains(self) }
    /// 可以挂到圣诞树上
    var hangs: Bool { [.bell, .bauble, .cane].contains(self) }
    /// 可以贴在墙上
    var wallOK: Bool { [.wreath, .textCN, .textEN].contains(self) }
}

/// 圣诞树上的挂钩
final class Hook {
    let entity: Entity      // 挂点（树的子物体）
    var used: Entity?
    init(entity: Entity) { self.entity = entity }
}

/// 每个放置物体的运行时信息
final class Placed {
    let root: ModelEntity
    let item: Item
    var anchor: AnchorEntity?
    var hooks: [Hook] = []
    var hungOn: Hook?
    var swingPivot: Entity?        // 挂件摆动用
    var wobble: Entity?            // 雪人、树晃动用
    var amp: Float = 0
    var phase: Float = .random(in: 0...6)
    var bulbs: [ModelEntity] = []
    var lastTouch: TimeInterval = 0
    init(root: ModelEntity, item: Item) { self.root = root; self.item = item }
}

enum Models {
    static func make(_ item: Item) -> Placed {
        let root = ModelEntity()
        root.name = "item:\(item.rawValue)"
        let p = Placed(root: root, item: item)
        switch item {
        case .tree: tree(p)
        case .snowman: snowman(p)
        case .gift: gift(p)
        case .bell: bell(p)
        case .bauble: bauble(p)
        case .cane: cane(p)
        case .lantern: lantern(p)
        case .snowballs: snowballs(p)
        case .wreath: wreath(p)
        case .textCN: text(p, "圣诞快乐")
        case .textEN: text(p, "Merry Christmas")
        }
        // 碰撞外形：按包围盒生成（用于点选、手指触碰、物理）
        let b = root.visualBounds(relativeTo: root)
        var shape: ShapeResource = .generateBox(size: simd_max(b.extents, SIMD3<Float>(repeating: 0.02))).offsetBy(translation: b.center)
        if item == .bauble { shape = .generateSphere(radius: 0.045).offsetBy(translation: b.center) }
        let isTrigger = !item.dynamic
        root.components.set(CollisionComponent(shapes: [shape], mode: isTrigger ? .trigger : .default))
        root.enableShadows()
        return p
    }

    // MARK: 圣诞树：几百根枝条的冷杉 + 灯串 + 金色彩带 + 星星
    static func tree(_ p: Placed) {
        let body = Entity(); p.root.addChild(body); p.wobble = body
        part(.generateCylinder(height: 0.035, radius: 0.46), Mat.pbr(UIColor(red: 0.7, green: 0.07, blue: 0.18, alpha: 1), rough: 0.85), [0, 0.0175, 0], body)
        part(Meshes.torus(major: 0.46, minor: 0.025), Mat.snow, [0, 0.03, 0], body)
        part(.generateCylinder(height: 0.32, radius: 0.045), Mat.bark, [0, 0.16, 0], body)
        part(.generateCone(height: 1.08, radius: 0.3), Mat.pbr(UIColor(red: 0.04, green: 0.14, blue: 0.075, alpha: 1), rough: 1), [0, 0.84, 0], body)
        let branchMesh = MeshResource.generateCone(height: 1, radius: 0.05)
        let greens = (0..<5).map { i in Mat.pbr(UIColor(hue: 0.36 + CGFloat(i) * 0.012, saturation: 0.55, brightness: 0.22 + CGFloat(i) * 0.05, alpha: 1), rough: 0.8) }
        let levels = 9
        for L in 0..<levels {
            let f = Float(L) / Float(levels - 1)
            let y = 0.3 + f * 1.05, r = 0.64 * (1 - f) + 0.06
            let n = Int(8 + r * 34)
            for k in 0..<n {
                let a = Float(k) / Float(n) * 2 * .pi + Float(L) * 0.41 + .random(in: 0...0.25)
                let len = r * .random(in: 0.85...1.15), droop = 0.3 + f * 0.25 + .random(in: 0...0.15)
                let dir = SIMD3<Float>(sin(a) * cos(droop), -sin(droop), cos(a) * cos(droop))
                let br = part(branchMesh, greens.randomElement()!, [0, y, 0] + dir * len / 2, body)
                br.orientation = simd_quatf(from: [0, 1, 0], to: dir)
                let th: Float = 1.1 + r * 2.2
                br.scale = [th, len, th]
                if L >= 1 && L <= 6 && k % 3 == 0 {
                    let hook = Entity()
                    hook.position = [0, y, 0] + dir * len * 0.82 + [0, -0.012, 0]
                    hook.orientation = simd_quatf(angle: a, axis: [0, 1, 0])
                    body.addChild(hook)
                    p.hooks.append(Hook(entity: hook))
                }
            }
        }
        // 金色彩带
        var gp: [SIMD3<Float>] = []
        for i in 0...200 {
            let t = Float(i) / 200, y = 0.36 + t * 0.95
            let r = (0.64 * (1 - (y - 0.22) / 1.05) + 0.06) * 0.62, a = t * 2 * .pi * 4.2
            gp.append([sin(a) * r, y, cos(a) * r])
        }
        part(Meshes.tube(gp, radius: 0.006, sides: 6), Mat.gold, .zero, body)
        // 灯串
        let colors: [UIColor] = [UIColor(red: 1, green: 0.82, blue: 0.48, alpha: 1), UIColor(red: 1, green: 0.35, blue: 0.35, alpha: 1), .white, UIColor(red: 0.5, green: 0.78, blue: 1, alpha: 1)]
        let bulbMesh = MeshResource.generateSphere(radius: 0.011)
        for i in 0..<48 {
            let t = Float(i) / 48, y = 0.34 + t * 0.98
            let r = (0.64 * (1 - (y - 0.22) / 1.05) + 0.06) * 0.72, a = Float(i) * 2.39996
            let b = part(bulbMesh, Mat.glow(colors[i % colors.count], 3), [sin(a) * r, y, cos(a) * r], body)
            p.bulbs.append(b)
        }
        // 星星：发光的芯 + 五个尖角
        let star = Entity(); star.position = [0, 1.44, 0]; body.addChild(star)
        part(.generateSphere(radius: 0.025), Mat.glow(UIColor(red: 1, green: 0.8, blue: 0.35, alpha: 1), 4), .zero, star)
        for i in 0..<5 {
            let a = Float(i) / 5 * 2 * .pi
            let d = SIMD3<Float>(sin(a), cos(a), 0)
            let spike = part(.generateCone(height: 0.07, radius: 0.022), Mat.gold, d * 0.045, star)
            spike.orientation = simd_quatf(from: [0, 1, 0], to: d)
        }
        part(.generateCone(height: 0.16, radius: 0.045), greens[2], [0, 1.33, 0], body)
        let light = PointLight()
        light.light.color = UIColor(red: 1, green: 0.85, blue: 0.6, alpha: 1)
        light.light.intensity = 600
        light.light.attenuationRadius = 1.2
        light.position = [0, 0.9, 0.3]
        body.addChild(light)
    }

    // MARK: 雪人
    static func snowman(_ p: Placed) {
        let body = Entity(); p.root.addChild(body); p.wobble = body
        let b1 = part(.generateSphere(radius: 0.3), Mat.snow, [0, 0.27, 0], body); b1.scale = [1, 0.9, 1]
        part(.generateSphere(radius: 0.22), Mat.snow, [0, 0.68, 0], body)
        part(.generateSphere(radius: 0.155), Mat.snow, [0, 0.98, 0], body)
        let coal = MeshResource.generateSphere(radius: 0.016)
        for x in [-0.052, 0.052] as [Float] { part(coal, Mat.coal, [x, 1.03, 0.135], body) }
        for i in 0..<5 {
            let a = -0.5 + Float(i) * 0.25
            let m = part(.generateSphere(radius: 0.009), Mat.coal, [sin(a) * 0.07, 0.935 - cos(a) * 0.015, 0.142 - abs(a) * 0.02], body)
            m.scale = [1, 0.8, 1]
        }
        for d in [0, 0.09, 0.18] as [Float] { part(coal, Mat.coal, [0, 0.58 + d, 0.215 - abs(d - 0.09) * 0.2], body) }
        let carrot = part(.generateCone(height: 0.13, radius: 0.024), Mat.pbr(UIColor(red: 1, green: 0.48, blue: 0.1, alpha: 1), rough: 0.55), [0, 0.985, 0.215], body)
        carrot.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        let scarfMat = Mat.pbr(.white, rough: 0.95, texture: Mat.knit(UIColor(red: 0.76, green: 0.07, blue: 0.18, alpha: 1)))
        part(Meshes.torus(major: 0.165, minor: 0.042), scarfMat, [0, 0.86, 0], body)
        let tail = part(.generateBox(size: [0.075, 0.26, 0.025], cornerRadius: 0.008), scarfMat, [0.11, 0.73, 0.15], body)
        tail.orientation = simd_quatf(angle: 0.22, axis: [0, 0, 1])
        for s in [-1, 1] as [Float] {
            let pts: [SIMD3<Float>] = [[0, 0, 0], [s * 0.12, 0.08, 0.01], [s * 0.24, 0.14, -0.01], [s * 0.34, 0.24, 0.01]]
            part(Meshes.tube(pts, radius: 0.009, sides: 6), Mat.bark, [s * 0.19, 0.74, 0], body)
            part(Meshes.tube([[s * 0.24, 0.14, -0.01], [s * 0.3, 0.12, 0.02], [s * 0.36, 0.13, 0.02]], radius: 0.005, sides: 5), Mat.bark, [s * 0.19, 0.74, 0], body)
        }
        // 圣诞帽
        let hat = Entity(); hat.position = [0, 1.11, 0]; body.addChild(hat)
        part(Meshes.torus(major: 0.13, minor: 0.036), Mat.snow, [0, 0.03, 0], hat)
        let cone = part(.generateCone(height: 0.3, radius: 0.125), Mat.pbr(UIColor(red: 0.69, green: 0.06, blue: 0.16, alpha: 1), rough: 0.9), [0.03, 0.18, 0], hat)
        cone.orientation = simd_quatf(angle: -0.3, axis: [0, 0, 1])
        part(.generateSphere(radius: 0.035), Mat.snow, [0.1, 0.32, 0], hat)
    }

    // MARK: 礼物
    static func gift(_ p: Placed) {
        let pal: [(UIColor, UIColor)] = [
            (UIColor(red: 0.7, green: 0.06, blue: 0.16, alpha: 1), UIColor(red: 0.96, green: 0.89, blue: 0.71, alpha: 1)),
            (UIColor(red: 0.07, green: 0.34, blue: 0.23, alpha: 1), UIColor(red: 0.91, green: 0.77, blue: 0.42, alpha: 1)),
            (UIColor(red: 0.11, green: 0.31, blue: 0.66, alpha: 1), .white),
            (UIColor(red: 0.96, green: 0.95, blue: 0.92, alpha: 1), UIColor(red: 0.7, green: 0.06, blue: 0.16, alpha: 1)),
            (UIColor(red: 0.36, green: 0.16, blue: 0.53, alpha: 1), UIColor(red: 0.95, green: 0.76, blue: 0.31, alpha: 1)),
        ]
        let (base, accent) = pal.randomElement()!
        let paper = Mat.pbr(.white, rough: 0.45, clear: 0.3, texture: Mat.wrappingPaper(base, accent, kind: Int.random(in: 0...2)))
        let rib = Mat.pbr(accent == .white ? UIColor(red: 0.78, green: 0.06, blue: 0.18, alpha: 1) : UIColor(red: 0.9, green: 0.76, blue: 0.35, alpha: 1), rough: 0.28, metal: 0.25, clear: 0.8)
        let w = Float.random(in: 0.22...0.32), h = Float.random(in: 0.16...0.26)
        let r = p.root
        part(.generateBox(size: [w, h * 0.8, w], cornerRadius: 0.006), paper, [0, h * 0.4, 0], r)
        part(.generateBox(size: [w + 0.012, h * 0.26, w + 0.012], cornerRadius: 0.008), paper, [0, h * 0.87, 0], r)
        part(.generateBox(size: [w + 0.016, h + 0.004, 0.035]), rib, [0, h / 2, 0], r)
        part(.generateBox(size: [0.035, h + 0.004, w + 0.016]), rib, [0, h / 2, 0], r)
        for s in [-1, 1] as [Float] {
            let loop = part(Meshes.torus(major: 0.04, minor: 0.012, segU: 32, segV: 10), rib, [s * 0.038, h + 0.028, 0], r)
            loop.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0]) * simd_quatf(angle: s * 0.45, axis: [0, 1, 0])
            loop.scale = [1, 1.6, 0.6]
        }
        part(.generateSphere(radius: 0.018), rib, [0, h + 0.018, 0], r)
    }

    // MARK: 铃铛（挂点在原点，铃身在下面）
    static func bell(_ p: Placed) {
        let piv = Entity(); p.root.addChild(piv); p.swingPivot = piv
        let prof: [SIMD2<Float>] = [[0.05, -0.136], [0.058, -0.142], [0.063, -0.142], [0.062, -0.138], [0.056, -0.132], [0.042, -0.118], [0.034, -0.1], [0.031, -0.08], [0.029, -0.06], [0.024, -0.045], [0.016, -0.035], [0.008, -0.031], [0.001, -0.03]]
        part(Meshes.lathe(prof), Mat.gold, .zero, piv)
        part(.generateSphere(radius: 0.014), Mat.gold, [0, -0.14, 0], piv)
        part(.generateBox(size: [0.008, 0.03, 0.002]), Mat.red, [0, -0.012, 0], piv)
        holly(piv, y: -0.045)
    }

    static func holly(_ parent: Entity, y: Float) {
        let leaf = Mat.pbr(UIColor(red: 0.12, green: 0.42, blue: 0.21, alpha: 1), rough: 0.35, clear: 0.8)
        for s in [-1, 1] as [Float] {
            let l = part(.generateSphere(radius: 0.02), leaf, [s * 0.022, y, 0.012], parent)
            l.scale = [1.4, 0.35, 0.6]
            l.orientation = simd_quatf(angle: s * 0.5, axis: [0, 0, 1])
        }
        let berry = Mat.pbr(UIColor(red: 0.78, green: 0.06, blue: 0.18, alpha: 1), rough: 0.2, clear: 1)
        for (x, dy) in [(0, 0.006), (0.01, -0.004), (-0.01, -0.004)] as [(Float, Float)] {
            part(.generateSphere(radius: 0.007), berry, [x, y + dy, 0.02], parent)
        }
    }

    // MARK: 彩球
    static func bauble(_ p: Placed) {
        let piv = Entity(); p.root.addChild(piv); p.swingPivot = piv
        let cols: [UIColor] = [UIColor(red: 0.7, green: 0.06, blue: 0.16, alpha: 1), UIColor(red: 0.85, green: 0.64, blue: 0.25, alpha: 1), UIColor(red: 0.11, green: 0.31, blue: 0.66, alpha: 1), UIColor(white: 0.92, alpha: 1), UIColor(red: 0.42, green: 0.16, blue: 0.6, alpha: 1), UIColor(red: 0.07, green: 0.44, blue: 0.29, alpha: 1)]
        part(Meshes.torus(major: 0.006, minor: 0.0018, segU: 14, segV: 6), Mat.gold, [0, -0.004, 0], piv)
        part(.generateCylinder(height: 0.014, radius: 0.011), Mat.pbr(UIColor(white: 0.85, alpha: 1), rough: 0.25, metal: 1), [0, -0.014, 0], piv)
        part(.generateSphere(radius: 0.042), Mat.pbr(cols.randomElement()!, rough: 0.08, metal: 0.75, clear: 1), [0, -0.061, 0], piv)
    }

    // MARK: 拐杖糖
    static func cane(_ p: Placed) {
        let piv = Entity(); p.root.addChild(piv); p.swingPivot = piv
        var pts: [SIMD3<Float>] = []
        for i in 0...14 { let a = Float.pi - Float(i) / 14 * .pi; pts.append([0.028 * cos(a), -0.028 + 0.028 * sin(a), 0]) }
        pts += [[0.028, -0.08, 0], [0.028, -0.21, 0]]
        let mat = Mat.pbr(.white, rough: 0.25, clear: 1, texture: Mat.stripes(UIColor(red: 0.98, green: 0.97, blue: 0.95, alpha: 1), UIColor(red: 0.78, green: 0.06, blue: 0.18, alpha: 1)))
        part(Meshes.tube(pts, radius: 0.0085, sides: 14, uvRepeat: 3), mat, .zero, piv)
    }

    // MARK: 提灯（真的会照亮周围）
    static func lantern(_ p: Placed) {
        let r = p.root, metal = Mat.pbr(UIColor(white: 0.12, alpha: 1), rough: 0.35, metal: 0.9)
        part(.generateBox(size: [0.17, 0.03, 0.17], cornerRadius: 0.006), metal, [0, 0.015, 0], r)
        for (a, b) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(Float, Float)] { part(.generateBox(size: [0.012, 0.2, 0.012]), metal, [a * 0.072, 0.13, b * 0.072], r) }
        var glass = PhysicallyBasedMaterial(); glass.baseColor = .init(tint: UIColor(red: 1, green: 0.97, blue: 0.86, alpha: 0.15)); glass.roughness = 0.02; glass.blending = .transparent(opacity: 0.15)
        part(.generateBox(size: [0.14, 0.2, 0.14]), glass, [0, 0.13, 0], r)
        part(.generateCone(height: 0.08, radius: 0.13), metal, [0, 0.27, 0], r).orientation = simd_quatf(angle: .pi / 4, axis: [0, 1, 0])
        part(.generateCylinder(height: 0.07, radius: 0.02), Mat.pbr(UIColor(red: 1, green: 0.95, blue: 0.82, alpha: 1), rough: 0.6), [0, 0.065, 0], r)
        let flame = part(.generateSphere(radius: 0.012), Mat.glow(UIColor(red: 1, green: 0.76, blue: 0.35, alpha: 1), 6), [0, 0.113, 0], r)
        flame.scale = [1, 1.8, 1]
        let light = PointLight()
        light.light.color = UIColor(red: 1, green: 0.7, blue: 0.35, alpha: 1)
        light.light.intensity = 800
        light.light.attenuationRadius = 1.5
        light.position = [0, 0.14, 0]
        r.addChild(light)
        p.bulbs = [flame]
    }

    static func snowballs(_ p: Placed) {
        for (x, y, z, rr) in [(0, 0.07, 0, 0.07), (0.13, 0.06, 0.02, 0.06), (0.06, 0.06, 0.11, 0.06), (0.06, 0.17, 0.04, 0.065)] as [(Float, Float, Float, Float)] {
            part(.generateSphere(radius: rr), Mat.snow, [x, y, z], p.root)
        }
    }

    // MARK: 花环（可以贴墙）
    static func wreath(_ p: Placed) {
        let ring = Entity(); ring.position = [0, 0.21, 0]; p.root.addChild(ring)
        // 花环在 xy 平面（正面朝 +z）
        let face = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        part(Meshes.torus(major: 0.15, minor: 0.035), Mat.pbr(UIColor(red: 0.05, green: 0.2, blue: 0.1, alpha: 1), rough: 0.9), .zero, ring).orientation = face
        let needle = MeshResource.generateCone(height: 0.09, radius: 0.012)
        let greens = (0..<4).map { i in Mat.pbr(UIColor(hue: 0.35 + CGFloat(i) * 0.015, saturation: 0.55, brightness: 0.25 + CGFloat(i) * 0.06, alpha: 1), rough: 0.8) }
        for _ in 0..<120 {
            let a = Float.random(in: 0...(2 * .pi)), b = Float.random(in: 0...(2 * .pi)), r = 0.15 + cos(b) * 0.03
            let pos = SIMD3<Float>(cos(a) * r, sin(a) * r, sin(b) * 0.03)
            let dir = simd_normalize(SIMD3<Float>(cos(a + 1.2), sin(a + 1.2), Float.random(in: -0.3...0.6)))
            let n = part(needle, greens.randomElement()!, pos + dir * 0.045, ring)
            n.orientation = simd_quatf(from: [0, 1, 0], to: dir)
        }
        let berry = Mat.pbr(UIColor(red: 0.78, green: 0.06, blue: 0.18, alpha: 1), rough: 0.15, clear: 1)
        for _ in 0..<16 { let a = Float.random(in: 0...(2 * .pi)); part(.generateSphere(radius: 0.011), berry, [cos(a) * 0.16, sin(a) * 0.16, 0.035], ring) }
        for s in [-1, 1] as [Float] {
            let bow = part(Meshes.torus(major: 0.035, minor: 0.013, segU: 24, segV: 10), Mat.red, [s * 0.035, -0.15, 0.045], ring)
            bow.orientation = face * simd_quatf(angle: s * 0.5, axis: [0, 1, 0]); bow.scale = [1, 1, 0.6]
        }
    }

    // MARK: 立体文字
    static func text(_ p: Placed, _ s: String) {
        let mesh = MeshResource.generateText(s, extrusionDepth: 0.03, font: .systemFont(ofSize: 0.12, weight: .heavy), containerFrame: .zero, alignment: .center, lineBreakMode: .byWordWrapping)
        let t = part(mesh, Mat.pbr(UIColor(red: 0.75, green: 0.06, blue: 0.16, alpha: 1), rough: 0.25, metal: 0.1, clear: 1), .zero, p.root)
        let b = t.visualBounds(relativeTo: p.root)
        t.position = [-b.center.x, -b.min.y + 0.02, -b.center.z]
        // 金色底座
        part(.generateBox(size: [b.extents.x + 0.06, 0.02, 0.08], cornerRadius: 0.006), Mat.gold, [0, 0.01, 0], p.root)
    }
}
