import RealityKit
import UIKit
import simd

enum Item: String, CaseIterable, Identifiable {
    case tree, snowman, bear, penguin, bunny, gift, cocoa, balloon, bell, bauble, cane, wreath, textEN, textCN
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tree: return "圣诞树"
        case .snowman: return "雪宝"
        case .bear: return "小熊"
        case .penguin: return "企鹅"
        case .bunny: return "兔兔"
        case .gift: return "礼物盒"
        case .cocoa: return "热可可"
        case .balloon: return "爱心气球"
        case .bell: return "铃铛"
        case .bauble: return "彩球"
        case .cane: return "拐杖糖"
        case .wreath: return "花环"
        case .textEN: return "Merry Xmas"
        case .textCN: return "圣诞快乐"
        }
    }
    var emoji: String {
        switch self {
        case .tree: return "🎄"
        case .snowman: return "⛄️"
        case .bear: return "🧸"
        case .penguin: return "🐧"
        case .bunny: return "🐰"
        case .gift: return "🎁"
        case .cocoa: return "☕️"
        case .balloon: return "💗"
        case .bell: return "🔔"
        case .bauble: return "🔮"
        case .cane: return "🍭"
        case .wreath: return "💐"
        case .textEN: return "✨"
        case .textCN: return "💌"
        }
    }
    /// 会掉落、能被手推动的物体
    var dynamic: Bool { [.gift, .bauble, .bell].contains(self) }
    /// 可以挂到圣诞树上
    var hangs: Bool { [.bell, .bauble, .cane].contains(self) }
    /// 可以贴在墙上
    var wallOK: Bool { [.wreath, .textCN, .textEN].contains(self) }
    /// 有表情、会跳、会看你的小可爱
    var character: Bool { [.snowman, .bear, .penguin, .bunny].contains(self) }
}

/// 圣诞树上的挂钩
final class Hook {
    let entity: Entity
    var used: Entity?
    init(entity: Entity) { self.entity = entity }
}

/// 每个放置物体的运行时信息
final class Placed {
    let root: ModelEntity
    let content = Entity()          // 所有外观都在这里：出场动画、跳、晃都改它
    let item: Item
    var anchor: AnchorEntity?
    var hooks: [Hook] = []
    var hungOn: Hook?
    var swingPivot: Entity?
    var head: Entity?
    var eyes: [(Entity, SIMD3<Float>)] = []
    var ears: [Entity] = []
    var flippers: [Entity] = []
    var bulbs: [ModelEntity] = []
    var lid: Entity?
    var surprise: Entity?
    var steam: [Entity] = []
    var bobbers: [Entity] = []
    var light: PointLight?
    var bounds = BoundingBox()

    var born: Double = 0
    var amp: Float = 0
    var pulse: Float = 0
    var phase: Float = .random(in: 0...6)
    var hopStart: Double = -10
    var spinHop = false
    var touches = 0
    var lastTouch: TimeInterval = 0
    var blinkAt: Double = .random(in: 1...4)
    var open = false
    var lidT: Float = 0
    var flash: Float = 0
    var springAng = SIMD2<Float>(0, 0)
    var springVel = SIMD2<Float>(0, 0)

    init(root: ModelEntity, item: Item) {
        self.root = root
        self.item = item
        root.addChild(content)
    }
}

enum Models {
    static let unitSphere = MeshResource.generateSphere(radius: 1)

    static func make(_ item: Item) -> Placed {
        let root = ModelEntity()
        root.name = "item:\(item.rawValue)"
        let p = Placed(root: root, item: item)
        switch item {
        case .tree: tree(p)
        case .snowman: snowman(p)
        case .bear: bear(p)
        case .penguin: penguin(p)
        case .bunny: bunny(p)
        case .gift: gift(p)
        case .cocoa: cocoa(p)
        case .balloon: balloon(p)
        case .bell: bell(p)
        case .bauble: bauble(p)
        case .cane: cane(p)
        case .wreath: wreath(p)
        case .textEN: text(p, "Merry Christmas")
        case .textCN: text(p, "圣诞快乐")
        }
        let b = root.visualBounds(relativeTo: root)
        p.bounds = b
        var shapes: [ShapeResource] = [.generateBox(size: simd_max(b.extents, SIMD3<Float>(repeating: 0.03))).offsetBy(translation: b.center)]
        if item == .tree {
            shapes = treeTiers.map { t in .generateBox(size: [t.r * 1.5, t.h, t.r * 1.5]).offsetBy(translation: [0, t.y0 + t.h / 2, 0]) }
        }
        if item == .bauble { shapes = [.generateSphere(radius: 0.045).offsetBy(translation: b.center)] }
        root.components.set(CollisionComponent(shapes: shapes, mode: item.dynamic ? .default : .trigger))
        root.enableShadows()
        return p
    }

    // MARK: - 小工具
    static func sp(_ c: SIMD3<Float>, _ r: Float, _ th: Float, _ ph: Float) -> SIMD3<Float> {
        let d = SIMD3<Float>(sin(th) * cos(ph), sin(ph), cos(th) * cos(ph))
        return c + d * r
    }
    static func facing(_ n: SIMD3<Float>) -> simd_quatf { simd_quatf(from: [0, 0, 1], to: simd_normalize(n)) }

    /// 椭球：用一个共享的单位球缩放出来（不要往它下面挂子物体）
    @discardableResult
    static func blob(_ r: Float, _ mat: RealityKit.Material, _ pos: SIMD3<Float>, _ parent: Entity, scale: SIMD3<Float> = [1, 1, 1], rot: simd_quatf? = nil) -> ModelEntity {
        let e = ModelEntity(mesh: unitSphere, materials: [mat])
        e.position = pos
        e.scale = scale * r
        if let rot { e.orientation = rot }
        parent.addChild(e)
        return e
    }

    /// 大眼睛（带高光）+ 腮红 + 微笑
    static func face(_ p: Placed, _ head: Entity, c: SIMD3<Float>, r: Float, eyeTh: Float = 0.36, eyeY: Float = 0.06, eyeR: Float = 0.14, mouth: Bool = true, mouthY: Float = -0.2, blushTh: Float = 0.62) {
        for s in [Float(-1), 1] {
            let n = sp(.zero, 1, s * eyeTh, eyeY)
            let pos = c + n * (r * 0.965)
            let es = SIMD3<Float>(1, 1.28, 0.6) * (eyeR * r)
            let eye = ModelEntity(mesh: unitSphere, materials: [Pastel.eye])
            eye.position = pos; eye.scale = es; eye.orientation = facing(n)
            head.addChild(eye)
            p.eyes.append((eye, es))
            let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), n)), up = simd_cross(n, right)
            let shine = ModelEntity(mesh: unitSphere, materials: [Pastel.shine])
            let ss = SIMD3<Float>(repeating: eyeR * r * 0.34)
            shine.position = pos + n * (eyeR * r * 0.45) + up * (eyeR * r * 0.5) - right * (eyeR * r * 0.32)
            shine.scale = ss
            head.addChild(shine)
            p.eyes.append((shine, ss))
            let bn = sp(.zero, 1, s * blushTh, eyeY - 0.2)
            blob(r * 0.15, Pastel.blush, c + bn * (r * 0.985), head, scale: [1.2, 0.7, 0.25], rot: facing(bn))
        }
        if mouth {
            var pts: [SIMD3<Float>] = []
            let w: Float = 0.11
            for i in 0...10 {
                let th = -w + 2 * w * Float(i) / 10
                let k = th / w
                pts.append(sp(c, r * 1.004, th, mouthY - 0.055 * (1 - k * k)))
            }
            part(Meshes.tube(pts, radius: r * 0.02, sides: 6), Pastel.eye, .zero, head)
        }
    }

    static func hemisphere(_ r: Float) -> MeshResource {
        var prof: [SIMD2<Float>] = []
        for i in 0...12 { let a = Float(i) / 12 * .pi / 2; prof.append([r * cos(a) + 0.0005, r * sin(a)]) }
        return Meshes.lathe(prof, segments: 40)
    }

    static func knitMat(_ col: UIColor) -> PhysicallyBasedMaterial { Mat.pbr(.white, rough: 0.95, texture: Mat.knit(col)) }

    /// 缎带蝴蝶结（两个小爱心当蝴蝶结的耳朵）
    static func bow(_ parent: Entity, at pos: SIMD3<Float>, size: Float, mat: RealityKit.Material) {
        let loop = Meshes.heart(size)
        for s in [Float(-1), 1] {
            let e = part(loop, mat, pos + [s * size * 0.45, 0, 0], parent)
            e.orientation = simd_quatf(angle: s * (.pi / 2 + 0.25), axis: [0, 0, 1])
        }
        blob(size * 0.2, mat, pos + [0, 0, size * 0.05], parent)
    }

    // MARK: - 圣诞树：薄荷绿的圆润层层树 + 奶油雪顶 + 珍珠串 + 小彩灯 + 星星
    struct Tier { let y0: Float; let r: Float; let h: Float }
    static let treeTiers: [Tier] = [Tier(y0: 0.16, r: 0.34, h: 0.3), Tier(y0: 0.36, r: 0.28, h: 0.27), Tier(y0: 0.54, r: 0.21, h: 0.24), Tier(y0: 0.7, r: 0.14, h: 0.22)]

    static func tierRadius(_ t: Tier, _ y: Float) -> Float? {
        guard y >= t.y0, y <= t.y0 + t.h else { return nil }
        let s = (y - t.y0 - 0.07) / (t.h - 0.07)
        if s < 0 { return t.r }
        return t.r * 0.96 * pow(max(0, 1 - s), 0.9) + 0.012
    }
    static func treeRadius(_ y: Float) -> Float {
        var r: Float = y >= 0.06 && y <= 0.2 ? 0.03 : 0
        for t in treeTiers { if let v = tierRadius(t, y) { r = max(r, v) } }
        return r
    }

    static func tree(_ p: Placed) {
        let body = p.content
        // 花盆
        let potProf: [SIMD2<Float>] = [[0.001, 0], [0.12, 0], [0.13, 0.01], [0.15, 0.11], [0.165, 0.115], [0.165, 0.135], [0.15, 0.14], [0.14, 0.13], [0.001, 0.13]]
        part(Meshes.lathe(potProf), Pastel.glossy(Pastel.pink), .zero, body)
        part(Meshes.torus(major: 0.158, minor: 0.008), Pastel.gold, [0, 0.122, 0], body)
        part(.generateCylinder(height: 0.12, radius: 0.03), Pastel.soft(Pastel.caramel), [0, 0.18, 0], body)
        // 一层层的树
        let greens = [Pastel.c(0.4, 0.7, 0.56), Pastel.c(0.45, 0.75, 0.6), Pastel.c(0.5, 0.79, 0.64), Pastel.c(0.56, 0.83, 0.68)]
        let frosting = Mat.pbr(Pastel.c(1, 0.99, 0.97), rough: 0.45, clear: 0.6)
        var drips: [SIMD3<Float>] = []
        for (i, t) in treeTiers.enumerated() {
            var prof: [SIMD2<Float>] = [[0.001, 0], [t.r * 0.9, 0], [t.r, 0.035], [t.r * 0.96, 0.07]]
            for k in 1...8 {
                let s = Float(k) / 8
                prof.append([t.r * 0.96 * pow(1 - s, 0.9) + 0.012, 0.07 + s * (t.h - 0.07)])
            }
            prof.append([0.001, t.h + 0.004])
            part(Meshes.lathe(prof, segments: 56), Pastel.soft(greens[i]), [0, t.y0, 0], body)
            // 奶油雪边 + 往下滴的小雪团
            part(Meshes.torus(major: t.r * 0.97, minor: 0.022, segU: 56, segV: 12), frosting, [0, t.y0 + 0.04, 0], body)
            let n = Int(t.r * 60)
            for k in 0..<n {
                let a = Float(k) / Float(n) * 2 * .pi + Float(i)
                let len = Float.random(in: 0.01...0.03)
                drips.append([sin(a) * t.r * 0.99, t.y0 + 0.03 - len, cos(a) * t.r * 0.99])
            }
            // 挂钩
            for k in 0..<6 {
                let a = Float(k) / 6 * 2 * .pi + Float(i) * 0.5
                let hook = Entity()
                hook.position = [sin(a) * t.r * 0.9, t.y0 + 0.012, cos(a) * t.r * 0.9]
                hook.orientation = simd_quatf(angle: a, axis: [0, 1, 0])
                body.addChild(hook)
                p.hooks.append(Hook(entity: hook))
            }
        }
        part(Meshes.sphereCloud(drips, radius: 0.016, seg: 6), frosting, .zero, body)
        // 珍珠串（螺旋绕树）
        var pearls: [SIMD3<Float>] = []
        for i in 0..<150 {
            let t = Float(i) / 150, y = 0.22 + t * 0.66
            let a = t * 2 * .pi * 3.5
            let r = treeRadius(y) + 0.008
            pearls.append([sin(a) * r, y, cos(a) * r])
        }
        part(Meshes.sphereCloud(pearls, radius: 0.0075), Pastel.pearl, .zero, body)
        // 小彩灯
        let colors: [UIColor] = [Pastel.butter, Pastel.pink, .white, Pastel.lavender, Pastel.sky]
        let bulbMesh = MeshResource.generateSphere(radius: 0.012)
        for i in 0..<36 {
            let t = Float(i) / 36, y = 0.24 + t * 0.64
            let a = Float(i) * 2.39996
            let r = treeRadius(y) + 0.006
            p.bulbs.append(part(bulbMesh, Mat.glow(colors[i % colors.count], 3), [sin(a) * r, y, cos(a) * r], body))
        }
        // 树上的小爱心和小星星
        let heart = Meshes.heart(0.05), star = Meshes.star(0.05)
        for i in 0..<10 {
            let y = Float.random(in: 0.3...0.82), a = Float(i) * 2.2 + 0.4
            let r = treeRadius(y) + 0.012
            let e = part(i % 2 == 0 ? heart : star, Pastel.glossy(i % 2 == 0 ? Pastel.rose : Pastel.butter), [sin(a) * r, y, cos(a) * r], body)
            e.orientation = simd_quatf(angle: a, axis: [0, 1, 0])
        }
        // 顶上的星星
        let top = part(Meshes.star(0.16), { var m = Pastel.gold; m.emissiveColor = .init(color: Pastel.butter); m.emissiveIntensity = 0.6; return m }(), [0, 1.0, 0], body)
        p.bulbs.append(top)
        let light = PointLight()
        light.light.color = Pastel.c(1, 0.85, 0.75)
        light.light.intensity = 400
        light.light.attenuationRadius = 1.0
        light.position = [0, 0.7, 0.3]
        body.addChild(light)
        p.light = light
    }

    // MARK: - 雪宝（粉色毛线帽 + 薄荷围巾）
    static func snowman(_ p: Placed) {
        let b = p.content
        let snow = Mat.pbr(Pastel.c(0.98, 0.98, 1), rough: 0.6, clear: 0.25)
        blob(0.17, snow, [0, 0.16, 0], b, scale: [1, 0.92, 1])
        for (i, col) in [Pastel.rose, Pastel.mint, Pastel.butter].enumerated() {
            let n = sp(.zero, 1, 0, 0.05 + Float(i) * 0.28)
            blob(0.018, Pastel.glossy(col), [0, 0.16, 0] + n * 0.165, b)
        }
        // 小树枝手 + 粉色手套
        for s in [Float(-1), 1] {
            let pts: [SIMD3<Float>] = [[s * 0.13, 0.22, 0], [s * 0.2, 0.27, 0.01], [s * 0.26, 0.31, 0.03]]
            part(Meshes.tube(pts, radius: 0.007, sides: 6), Pastel.soft(Pastel.cocoa), .zero, b)
            blob(0.028, knitMat(Pastel.pink), [s * 0.27, 0.32, 0.03], b, scale: [1, 1.1, 0.9])
        }
        // 围巾
        let scarf = knitMat(Pastel.mint)
        part(Meshes.torus(major: 0.105, minor: 0.03), scarf, [0, 0.3, 0], b)
        let tail = part(.generateBox(size: [0.055, 0.14, 0.022], cornerRadius: 0.01), scarf, [0.06, 0.23, 0.12], b)
        tail.orientation = simd_quatf(angle: 0.2, axis: [0, 0, 1])
        // 头
        let head = Entity(); head.position = [0, 0.31, 0]; b.addChild(head); p.head = head
        let hc = SIMD3<Float>(0, 0.11, 0), hr: Float = 0.13
        blob(hr, snow, hc, head)
        face(p, head, c: hc, r: hr, eyeTh: 0.33, eyeY: 0.05, eyeR: 0.13)
        let carrot = part(.generateCone(height: 0.06, radius: 0.015), Pastel.glossy(Pastel.c(1, 0.6, 0.3)), hc + sp(.zero, 1, 0, -0.08) * (hr + 0.025), head)
        carrot.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        // 毛线帽
        let hat = Entity(); hat.position = hc + [0, 0.035, -0.005]; hat.orientation = simd_quatf(angle: -0.12, axis: [1, 0, 0]); head.addChild(hat)
        part(hemisphere(0.134), knitMat(Pastel.pink), .zero, hat)
        part(Meshes.torus(major: 0.132, minor: 0.024), knitMat(Pastel.cream), [0, 0.005, 0], hat)
        blob(0.04, Mat.pbr(Pastel.cream, rough: 1), [0, 0.15, 0], hat)
    }

    // MARK: - 小熊（抱着爱心）
    static func bear(_ p: Placed) {
        let b = p.content
        let fur = Pastel.soft(Pastel.caramel), cream = Pastel.soft(Pastel.cream), pad = Pastel.soft(Pastel.pink)
        blob(0.12, fur, [0, 0.12, 0], b, scale: [1, 1.05, 0.92])
        blob(0.085, cream, [0, 0.11, 0.055], b, scale: [1, 1.1, 0.6])
        for s in [Float(-1), 1] {
            blob(0.055, fur, [s * 0.075, 0.05, 0.075], b, scale: [0.9, 0.8, 1.3])
            blob(0.03, pad, [s * 0.075, 0.05, 0.142], b, scale: [1, 1, 0.3])
            blob(0.045, fur, [s * 0.1, 0.14, 0.07], b, scale: [0.85, 0.85, 1.5], rot: simd_quatf(angle: s * 0.5, axis: [0, 1, 0]))
        }
        let heart = part(Meshes.heart(0.1), Pastel.glossy(Pastel.rose), [0, 0.13, 0.13], b)
        heart.orientation = simd_quatf(angle: -0.15, axis: [1, 0, 0])
        bow(b, at: [0, 0.225, 0.085], size: 0.045, mat: Pastel.glossy(Pastel.lavender))
        let head = Entity(); head.position = [0, 0.23, 0]; b.addChild(head); p.head = head
        let hc = SIMD3<Float>(0, 0.085, 0), hr: Float = 0.105
        blob(hr, fur, hc, head)
        for s in [Float(-1), 1] {
            let n = sp(.zero, 1, s * 0.75, 0.72)
            let ear = blob(0.04, fur, hc + n * hr * 0.95, head, scale: [1, 1, 0.65], rot: facing(n * [1, 0.2, 1] + [0, 0, 0.5]))
            p.ears.append(ear)
            blob(0.024, pad, hc + n * hr * 0.95 + [0, 0, 0.022], head, scale: [1, 1, 0.3])
        }
        let mc = hc + [0, -0.03, 0.08]
        blob(0.048, cream, mc, head, scale: [1.2, 0.85, 0.75])
        blob(0.017, Pastel.eye, mc + [0, 0.02, 0.033], head, scale: [1.3, 0.9, 0.8])
        face(p, head, c: hc, r: hr, eyeTh: 0.4, eyeY: 0.18, eyeR: 0.11, mouth: false, blushTh: 0.7)
        // 小圣诞帽
        let hat = Entity(); hat.position = hc + [0.03, 0.08, -0.01]; hat.orientation = simd_quatf(angle: -0.35, axis: [0, 0, 1]); head.addChild(hat)
        part(Meshes.torus(major: 0.06, minor: 0.016), Mat.pbr(Pastel.cream, rough: 1), .zero, hat)
        part(.generateCone(height: 0.1, radius: 0.058), Pastel.soft(Pastel.rose), [0, 0.05, 0], hat)
        blob(0.018, Mat.pbr(Pastel.cream, rough: 1), [0, 0.105, 0], hat)
    }

    // MARK: - 企鹅（粉色耳罩）
    static func penguin(_ p: Placed) {
        let b = p.content
        let dark = Pastel.soft(Pastel.navy), white = Pastel.soft(Pastel.cream), orange = Pastel.glossy(Pastel.c(1, 0.7, 0.35))
        blob(0.12, dark, [0, 0.15, 0], b, scale: [1, 1.25, 0.95])
        blob(0.1, white, [0, 0.13, 0.04], b, scale: [0.85, 1.1, 0.72])
        for s in [Float(-1), 1] {
            blob(0.034, orange, [s * 0.045, 0.012, 0.06], b, scale: [1, 0.4, 1.5])
            let f = Entity(); f.position = [s * 0.11, 0.2, 0]; b.addChild(f); p.flippers.append(f)
            blob(0.05, dark, [0, -0.04, 0], f, scale: [0.35, 1.1, 0.75])
            f.orientation = simd_quatf(angle: s * 0.3, axis: [0, 0, 1])
        }
        part(Meshes.torus(major: 0.08, minor: 0.022), knitMat(Pastel.mint), [0, 0.255, 0], b)
        let head = Entity(); head.position = [0, 0.26, 0]; b.addChild(head); p.head = head
        let hc = SIMD3<Float>(0, 0.06, 0), hr: Float = 0.095
        blob(hr, dark, hc, head)
        for s in [Float(-1), 1] {
            blob(0.052, white, hc + [s * 0.028, -0.008, 0.055], head, scale: [1, 1.05, 0.68])
        }
        face(p, head, c: hc, r: hr, eyeTh: 0.32, eyeY: 0.05, eyeR: 0.13, mouth: false, blushTh: 0.6)
        let beak = part(.generateCone(height: 0.035, radius: 0.016), orange, hc + [0, -0.015, hr + 0.008], head)
        beak.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        // 耳罩
        var band: [SIMD3<Float>] = []
        for i in 0...16 { let a = Float.pi * Float(i) / 16; band.append(hc + [cos(a) * (hr + 0.006), sin(a) * (hr + 0.006), 0]) }
        part(Meshes.tube(band, radius: 0.007, sides: 8), Pastel.glossy(Pastel.lavender), .zero, head)
        for s in [Float(-1), 1] { blob(0.034, Mat.pbr(Pastel.pink, rough: 1), hc + [s * hr, 0, 0], head, scale: [0.7, 1, 1]) }
    }

    // MARK: - 兔兔
    static func bunny(_ p: Placed) {
        let b = p.content
        let white = Pastel.soft(Pastel.c(1, 0.98, 0.97)), pink = Pastel.soft(Pastel.pink)
        blob(0.11, white, [0, 0.11, 0], b, scale: [1, 1.05, 0.95])
        blob(0.035, white, [0, 0.07, -0.1], b)
        for s in [Float(-1), 1] {
            blob(0.04, white, [s * 0.06, 0.03, 0.07], b, scale: [0.9, 0.7, 1.4])
            blob(0.035, white, [s * 0.085, 0.13, 0.07], b, scale: [0.8, 1.2, 0.8])
        }
        part(Meshes.torus(major: 0.072, minor: 0.016), knitMat(Pastel.rose), [0, 0.2, 0], b)
        let head = Entity(); head.position = [0, 0.21, 0]; b.addChild(head); p.head = head
        let hc = SIMD3<Float>(0, 0.075, 0), hr: Float = 0.1
        blob(hr, white, hc, head, scale: [1.05, 0.95, 1])
        for s in [Float(-1), 1] {
            let ear = Entity(); ear.position = hc + [s * 0.045, 0.075, -0.01]; head.addChild(ear); p.ears.append(ear)
            blob(0.03, white, [0, 0.085, 0], ear, scale: [1, 3, 0.55])
            blob(0.018, pink, [0, 0.085, 0.012], ear, scale: [1, 3.6, 0.3])
            ear.orientation = simd_quatf(angle: -s * 0.18, axis: [0, 0, 1])
        }
        bow(head, at: hc + [0.05, 0.085, 0.03], size: 0.04, mat: Pastel.glossy(Pastel.rose))
        face(p, head, c: hc, r: hr, eyeTh: 0.36, eyeY: 0.06, eyeR: 0.13, mouth: true, mouthY: -0.3, blushTh: 0.64)
        blob(0.012, Pastel.glossy(Pastel.rose), hc + sp(.zero, 1, 0, -0.12) * hr * 1.0, head, scale: [1.3, 0.9, 0.7])
    }

    // MARK: - 礼物盒（盖子能打开，里面有惊喜）
    static func gift(_ p: Placed) {
        let pal: [(UIColor, UIColor, UIColor)] = [
            (Pastel.pink, .white, Pastel.rose),
            (Pastel.mint, Pastel.cream, Pastel.rose),
            (Pastel.lavender, .white, Pastel.butter),
            (Pastel.cream, Pastel.pink, Pastel.berry),
            (Pastel.sky, .white, Pastel.pink),
        ]
        let (base, accent, ribbon) = pal.randomElement()!
        let paper = Mat.pbr(.white, rough: 0.5, clear: 0.4, texture: wrapping(base, accent, kind: Int.random(in: 0...2)))
        let rib = Mat.pbr(ribbon, rough: 0.25, metal: 0.15, clear: 1)
        let w = Float.random(in: 0.2...0.26), hb = Float.random(in: 0.13...0.18), lh: Float = 0.045
        let c = p.content
        part(.generateBox(size: [w, hb, w], cornerRadius: 0.012), paper, [0, hb / 2, 0], c)
        part(.generateBox(size: [w + 0.004, hb, 0.03]), rib, [0, hb / 2, 0], c)
        part(.generateBox(size: [0.03, hb, w + 0.004]), rib, [0, hb / 2, 0], c)
        // 盖子绕后边打开
        let lid = Entity(); lid.position = [0, hb, -w / 2 - 0.008]; c.addChild(lid); p.lid = lid
        let lc = SIMD3<Float>(0, lh / 2 - 0.01, w / 2 + 0.008)
        part(.generateBox(size: [w + 0.016, lh, w + 0.016], cornerRadius: 0.012), paper, lc, lid)
        part(.generateBox(size: [w + 0.02, lh + 0.002, 0.03]), rib, lc, lid)
        part(.generateBox(size: [0.03, lh + 0.002, w + 0.02]), rib, lc, lid)
        bow(lid, at: lc + [0, lh / 2 + 0.03, 0], size: 0.07, mat: rib)
        // 惊喜：一颗会升起来转圈的星星或爱心
        let sur = Entity(); sur.position = [0, hb * 0.5, 0]; sur.scale = [0.001, 0.001, 0.001]; c.addChild(sur); p.surprise = sur
        if Bool.random() {
            part(Meshes.heart(0.12), { var m = Pastel.glossy(Pastel.rose); m.emissiveColor = .init(color: Pastel.pink); m.emissiveIntensity = 0.5; return m }(), .zero, sur)
        } else {
            part(Meshes.star(0.13), { var m = Pastel.gold; m.emissiveColor = .init(color: Pastel.butter); m.emissiveIntensity = 0.8; return m }(), .zero, sur)
        }
    }

    static func wrapping(_ base: UIColor, _ accent: UIColor, kind: Int) -> TextureResource? {
        Mat.texture { c, s in
            base.setFill(); c.fill(CGRect(origin: .zero, size: s))
            accent.setFill()
            switch kind {
            case 0:   // 波点
                for r in 0..<8 { for k in 0..<8 {
                    c.fillEllipse(in: CGRect(x: CGFloat(k * 32 + (r % 2) * 16 + 6), y: CGFloat(r * 32 + 6), width: 12, height: 12))
                } }
            case 1:   // 小爱心
                for r in 0..<6 { for k in 0..<6 {
                    let cx = CGFloat(k * 43 + (r % 2) * 21 + 12), cy = CGFloat(r * 43 + 14), z: CGFloat = 7
                    c.beginPath()
                    c.move(to: CGPoint(x: cx, y: cy + z * 1.1))
                    c.addCurve(to: CGPoint(x: cx - z * 1.2, y: cy - z * 0.3), control1: CGPoint(x: cx - z * 0.3, y: cy + z * 0.6), control2: CGPoint(x: cx - z * 1.2, y: cy + z * 0.3))
                    c.addArc(center: CGPoint(x: cx - z * 0.6, y: cy - z * 0.35), radius: z * 0.6, startAngle: .pi, endAngle: 0, clockwise: false)
                    c.addArc(center: CGPoint(x: cx + z * 0.6, y: cy - z * 0.35), radius: z * 0.6, startAngle: .pi, endAngle: 0, clockwise: false)
                    c.addCurve(to: CGPoint(x: cx, y: cy + z * 1.1), control1: CGPoint(x: cx + z * 1.2, y: cy + z * 0.3), control2: CGPoint(x: cx + z * 0.3, y: cy + z * 0.6))
                    c.fillPath()
                } }
            default:  // 竖条纹
                for i in 0..<8 { c.fill(CGRect(x: CGFloat(i * 32 + 8), y: 0, width: 14, height: s.height)) }
            }
        }
    }

    // MARK: - 热可可（会冒热气，棉花糖会晃）
    static func cocoa(_ p: Placed) {
        let c = p.content
        part(.generateCylinder(height: 0.008, radius: 0.085), Pastel.glossy(Pastel.cream), [0, 0.004, 0], c)
        part(Meshes.torus(major: 0.084, minor: 0.004), Pastel.gold, [0, 0.008, 0], c)
        let prof: [SIMD2<Float>] = [[0.001, 0.008], [0.05, 0.008], [0.056, 0.016], [0.06, 0.1], [0.064, 0.116], [0.06, 0.12], [0.055, 0.115], [0.053, 0.1], [0.001, 0.098]]
        let mug = Mat.pbr(.white, rough: 0.25, clear: 1, texture: wrapping(Pastel.pink, .white, kind: 1))
        part(Meshes.lathe(prof), mug, .zero, c)
        let handle = part(Meshes.torus(major: 0.032, minor: 0.009), Pastel.glossy(Pastel.pink), [0.062, 0.062, 0], c)
        handle.orientation = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        part(.generateCylinder(height: 0.004, radius: 0.053), Mat.pbr(Pastel.cocoa, rough: 0.3, clear: 0.6), [0, 0.104, 0], c)
        for (i, col) in [Pastel.cream, Pastel.pink, Pastel.cream, Pastel.lavender].enumerated() {
            let a = Float(i) * 1.7
            let m = part(.generateBox(size: [0.022, 0.018, 0.022], cornerRadius: 0.007), Pastel.soft(col), [sin(a) * 0.025, 0.11, cos(a) * 0.025], c)
            m.orientation = simd_quatf(angle: a, axis: [0, 1, 0])
            p.bobbers.append(m)
        }
        var steamMat = Mat.pbr(.white, rough: 1)
        steamMat.blending = .transparent(opacity: 0.35)
        for _ in 0..<4 {
            let e = Entity(); c.addChild(e); p.steam.append(e)
            blob(0.018, steamMat, .zero, e)
        }
    }

    // MARK: - 爱心气球（底下是根会摇的绳子）
    static func balloon(_ p: Placed) {
        let c = p.content
        let col = [Pastel.rose, Pastel.pink, Pastel.lavender, Pastel.c(1, 0.55, 0.62)].randomElement()!
        part(.generateBox(size: [0.05, 0.035, 0.05], cornerRadius: 0.01), Pastel.glossy(Pastel.butter), [0, 0.0175, 0], c)
        let piv = Entity(); piv.position = [0, 0.035, 0]; c.addChild(piv); p.swingPivot = piv
        var string: [SIMD3<Float>] = []
        for i in 0...20 { let t = Float(i) / 20; string.append([sin(t * 9) * 0.01, t * 0.78, 0]) }
        part(Meshes.tube(string, radius: 0.0016, sides: 5), Mat.pbr(.white, rough: 0.6), .zero, piv)
        var m = Mat.pbr(col, rough: 0.12, clear: 1)
        m.blending = .transparent(opacity: 0.93)
        let heart = part(Meshes.heart(0.26, depth: 0.075), m, [0, 0.92, 0], piv)
        heart.name = "balloon"
        part(.generateCone(height: 0.025, radius: 0.012), Mat.pbr(col, rough: 0.3), [0, 0.79, 0], piv)
    }

    // MARK: - 挂件
    static func bell(_ p: Placed) {
        let piv = Entity(); p.content.addChild(piv); p.swingPivot = piv
        let prof: [SIMD2<Float>] = [[0.05, -0.136], [0.058, -0.142], [0.063, -0.142], [0.062, -0.138], [0.056, -0.132], [0.042, -0.118], [0.034, -0.1], [0.031, -0.08], [0.029, -0.06], [0.024, -0.045], [0.016, -0.035], [0.008, -0.031], [0.001, -0.03]]
        part(Meshes.lathe(prof), Pastel.gold, .zero, piv)
        part(.generateSphere(radius: 0.014), Pastel.gold, [0, -0.14, 0], piv)
        part(.generateBox(size: [0.008, 0.03, 0.002]), Pastel.glossy(Pastel.rose), [0, -0.012, 0], piv)
        bow(piv, at: [0, -0.04, 0.02], size: 0.04, mat: Pastel.glossy(Pastel.rose))
    }

    static func bauble(_ p: Placed) {
        let piv = Entity(); p.content.addChild(piv); p.swingPivot = piv
        let col = [Pastel.pink, Pastel.lavender, Pastel.mint, Pastel.sky, Pastel.butter, Pastel.rose].randomElement()!
        part(Meshes.torus(major: 0.006, minor: 0.0018, segU: 14, segV: 6), Pastel.gold, [0, -0.004, 0], piv)
        part(.generateCylinder(height: 0.014, radius: 0.011), Pastel.gold, [0, -0.014, 0], piv)
        part(.generateSphere(radius: 0.042), Mat.pbr(col, rough: 0.1, metal: 0.3, clear: 1), [0, -0.061, 0], piv)
        var band: [SIMD3<Float>] = []
        for i in 0..<28 { let a = Float(i) / 28 * 2 * .pi; band.append([cos(a) * 0.0425, -0.061, sin(a) * 0.0425]) }
        part(Meshes.sphereCloud(band, radius: 0.0045, seg: 5), Pastel.pearl, .zero, piv)
    }

    static func cane(_ p: Placed) {
        let piv = Entity(); p.content.addChild(piv); p.swingPivot = piv
        var pts: [SIMD3<Float>] = []
        for i in 0...14 { let a = Float.pi - Float(i) / 14 * .pi; pts.append([0.028 * cos(a), -0.028 + 0.028 * sin(a), 0]) }
        pts += [[0.028, -0.08, 0], [0.028, -0.21, 0]]
        let mat = Mat.pbr(.white, rough: 0.25, clear: 1, texture: Mat.stripes(Pastel.cream, Pastel.rose))
        part(Meshes.tube(pts, radius: 0.0085, sides: 14, uvRepeat: 3), mat, .zero, piv)
        bow(piv, at: [0.028, -0.07, 0.01], size: 0.03, mat: Pastel.glossy(Pastel.mint))
    }

    // MARK: - 花环（可以贴墙）
    static func wreath(_ p: Placed) {
        let ring = Entity(); ring.position = [0, 0.2, 0]; p.content.addChild(ring)
        let face = simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
        part(Meshes.torus(major: 0.14, minor: 0.04, segU: 56, segV: 14), Pastel.soft(Pastel.sage), .zero, ring).orientation = face
        var leaves: [SIMD3<Float>] = []
        for _ in 0..<90 {
            let a = Float.random(in: 0...(2 * .pi)), bb = Float.random(in: -1.2...1.6), r = 0.14 + cos(bb) * 0.04
            leaves.append([cos(a) * r, sin(a) * r, sin(bb) * 0.04])
        }
        part(Meshes.sphereCloud(leaves, radius: 0.017, seg: 5), Pastel.soft(Pastel.c(0.5, 0.79, 0.64)), .zero, ring)
        var pearls: [SIMD3<Float>] = []
        for _ in 0..<26 { let a = Float.random(in: 0...(2 * .pi)); pearls.append([cos(a) * 0.15, sin(a) * 0.15, 0.04]) }
        part(Meshes.sphereCloud(pearls, radius: 0.008), Pastel.pearl, .zero, ring)
        for i in 0..<6 {
            let a = Float(i) / 6 * 2 * .pi + 0.3
            part(Meshes.heart(0.04), Pastel.glossy(i % 2 == 0 ? Pastel.pink : Pastel.lavender), [cos(a) * 0.14, sin(a) * 0.14, 0.05], ring)
        }
        bow(ring, at: [0, -0.15, 0.05], size: 0.08, mat: Pastel.glossy(Pastel.rose))
    }

    // MARK: - 立体文字（圆体 + 爱心）
    static func text(_ p: Placed, _ s: String) {
        let base = UIFont.systemFont(ofSize: 0.1, weight: .heavy)
        let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: 0.1) } ?? base
        let mesh = MeshResource.generateText(s, extrusionDepth: 0.025, font: font, containerFrame: .zero, alignment: .center, lineBreakMode: .byWordWrapping)
        let t = part(mesh, Pastel.glossy(Pastel.rose), .zero, p.content)
        let b = t.visualBounds(relativeTo: p.content)
        t.position = [-b.center.x, -b.min.y + 0.03, -b.center.z]
        let w = b.extents.x
        var pearls: [SIMD3<Float>] = []
        let n = Int(w / 0.016) + 4
        for i in 0..<n { pearls.append([-w / 2 - 0.02 + Float(i) * 0.016, 0.012, 0.0]) }
        part(Meshes.sphereCloud(pearls, radius: 0.009), Pastel.pearl, .zero, p.content)
        for sgn in [Float(-1), 1] {
            let h = part(Meshes.heart(0.06), Pastel.glossy(Pastel.pink), [sgn * (w / 2 + 0.05), b.extents.y / 2 + 0.04, 0], p.content)
            h.orientation = simd_quatf(angle: sgn * 0.25, axis: [0, 0, 1])
        }
        part(Meshes.star(0.045), Pastel.gold, [w / 2 - 0.01, b.extents.y + 0.06, 0], p.content)
    }
}
