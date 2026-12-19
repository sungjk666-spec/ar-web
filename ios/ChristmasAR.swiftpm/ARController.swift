import ARKit
import RealityKit
import Vision
import Combine
import SwiftUI

/// 负责 AR 会话、放置物体、手部识别与触碰、动画和特效
final class ARController: NSObject, ObservableObject, ARSessionDelegate {
    @Published var selected: Item = .tree
    @Published var message = "对准地面，慢慢左右移动手机"
    @Published var snowing = false
    @Published var lightsOn = true
    @Published var wand = false
    @Published var flash = false

    let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)

    private var didSetup = false
    private var placed: [Placed] = []
    private var subs: [Cancellable] = []
    private var time: TimeInterval = 0
    private var lastTwinkle = 0
    private var hasLiDAR = false
    private var groundFound = false
    private let sound = BellSound()
    private let haptic = UIImpactFeedbackGenerator(style: .soft)
    private let sparkles = Sparkles()
    private var snowAnchor: AnchorEntity?

    // 手指：每只手 3 个指尖（食指、拇指、中指），最多 2 只手
    private let fingerAnchor = AnchorEntity(world: .zero)
    private var fingers: [ModelEntity] = []
    private var fingerPrev: [SIMD3<Float>?] = Array(repeating: nil, count: 6)
    private var fingerVel: [SIMD3<Float>] = Array(repeating: .zero, count: 6)
    private var grabbed: [Placed?] = [nil, nil]
    private var grabOffset: [SIMD3<Float>] = [.zero, .zero]
    private let handRequest: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 2
        return r
    }()
    private let visionQueue = DispatchQueue(label: "hands", qos: .userInteractive)
    private var visionBusy = false
    private var lastVision = CACurrentMediaTime()

    // MARK: - 启动
    func setup() {
        guard !didSetup else { return }
        didSetup = true

        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .automatic
        config.isLightEstimationEnabled = true
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
            hasLiDAR = true
        }
        let both: ARConfiguration.FrameSemantics = [.sceneDepth, .personSegmentationWithDepth]
        if ARWorldTrackingConfiguration.supportsFrameSemantics(both) {
            config.frameSemantics.formUnion(both)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) {
            config.frameSemantics.insert(.personSegmentationWithDepth)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }
        if hasLiDAR {
            arView.environment.sceneUnderstanding.options = [.occlusion, .physics, .receivesLighting, .collision]
        }
        arView.renderOptions.insert(.disableMotionBlur)
        arView.session.delegate = self
        arView.session.run(config)

        arView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(onTap(_:))))
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(onLongPress(_:)))
        lp.minimumPressDuration = 0.6
        arView.addGestureRecognizer(lp)

        for _ in 0..<6 {
            let f = ModelEntity()
            f.name = "finger"
            f.components.set(CollisionComponent(shapes: [.generateSphere(radius: 0.014)]))
            f.components.set(PhysicsBodyComponent(massProperties: .default, material: .generate(friction: 0.8, restitution: 0.1), mode: .kinematic))
            f.position = [0, -100, 0]
            fingerAnchor.addChild(f)
            fingers.append(f)
        }
        arView.scene.addAnchor(fingerAnchor)
        arView.scene.addAnchor(sparkles.anchor)
        haptic.prepare()

        subs.append(arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] e in self?.update(Float(e.deltaTime)) })
    }

    // MARK: - 提示
    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        guard !groundFound else { return }
        if anchors.contains(where: { ($0 as? ARPlaneAnchor)?.alignment == .horizontal }) {
            groundFound = true
            DispatchQueue.main.async { self.say("认出地面啦！选一个，点一下地面放上去 💗", seconds: 6) }
        }
    }

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        if case .limited(let reason) = camera.trackingState {
            switch reason {
            case .excessiveMotion: say("慢一点移动手机哦")
            case .insufficientFeatures: say("这里太暗或太空了，换个地方对准")
            default: break
            }
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        say("AR 出错了：\(error.localizedDescription)")
    }

    private func say(_ s: String, seconds: Double = 4) {
        message = s
        let current = s
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if self?.message == current { self?.message = "" }
        }
    }

    // MARK: - 放置
    @objc private func onTap(_ g: UITapGestureRecognizer) {
        let pt = g.location(in: arView)
        // 底部按钮区域的点击不放东西
        if pt.y > arView.bounds.height - 210 { return }
        if let hit = arView.entity(at: pt), let p = placedFor(hit) {
            let at = arView.hitTest(pt).first?.position ?? p.root.visualBounds(relativeTo: nil).center
            interact(p, at: at, push: nil)
            return
        }
        var results = arView.raycast(from: pt, allowing: .existingPlaneGeometry, alignment: .any)
        if results.isEmpty { results = arView.raycast(from: pt, allowing: .estimatedPlane, alignment: .any) }
        guard let r = results.first else { say("没找到平面：对准地面或桌面，慢慢移动一下手机"); return }
        let t = r.worldTransform
        let pos = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        let cam = arView.cameraTransform.translation
        if simd_distance(pos, cam) < 0.35 { say("太近啦，往后退一点再放"); return }
        if r.targetAlignment == .vertical {
            guard selected.wallOK else { say("\(selected.title)要放在地面或桌面上；花环和文字可以贴墙"); return }
            var n = SIMD3<Float>(t.columns.1.x, t.columns.1.y, t.columns.1.z)
            n.y = 0
            if simd_length(n) < 0.1 { n = cam - pos; n.y = 0 }
            placeOnWall(selected, at: pos, normal: simd_normalize(n))
        } else {
            placeOnFloor(selected, at: pos)
        }
    }

    @objc private func onLongPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began else { return }
        if let hit = arView.entity(at: g.location(in: arView)), let p = placedFor(hit) {
            sparkles.burst(at: p.root.visualBounds(relativeTo: nil).center, count: 14, kinds: [.dot, .star], speed: 0.4)
            remove(p)
            sound.pop(rate: 0.8)
            say("拜拜～")
        }
    }

    private func register(_ p: Placed) {
        p.born = time
        placed.append(p)
        sound.pop(rate: .random(in: 1.1...1.4), volume: 0.35)
    }

    @discardableResult
    private func placeOnFloor(_ item: Item, at pos: SIMD3<Float>, drop: Float = 0.25, facing: SIMD3<Float>? = nil) -> Placed? {
        if item.hangs, let hook = nearestFreeHook(to: pos, within: 0.9) {
            let p = Models.make(item)
            register(p)
            hang(p, on: hook)
            say("挂到圣诞树上了，用手指碰一下试试")
            return p
        }
        let p = Models.make(item)
        let anchor = AnchorEntity(world: pos)
        let look = facing ?? arView.cameraTransform.translation
        let d = look - pos
        p.root.orientation = simd_quatf(angle: atan2(d.x, d.z), axis: [0, 1, 0])
        anchor.addChild(makeFloor())
        anchor.addChild(p.root)
        if item.dynamic {
            p.root.position.y = drop
            p.root.components.set(PhysicsBodyComponent(massProperties: .init(mass: 0.4), material: .generate(friction: 0.6, restitution: 0.25), mode: .dynamic))
        } else {
            arView.installGestures([.translation, .rotation, .scale], for: p.root)
        }
        arView.scene.addAnchor(anchor)
        p.anchor = anchor
        register(p)
        return p
    }

    private func makeFloor() -> ModelEntity {
        let floor = ModelEntity()
        floor.name = "floor"
        floor.components.set(CollisionComponent(shapes: [ShapeResource.generateBox(size: [4, 0.02, 4]).offsetBy(translation: [0, -0.01, 0])]))
        floor.components.set(PhysicsBodyComponent(massProperties: .default, material: .generate(friction: 0.7, restitution: 0.2), mode: .static))
        return floor
    }

    private func floorY(below pos: SIMD3<Float>) -> Float? {
        let q = ARRaycastQuery(origin: pos + SIMD3<Float>(0, 0.05, 0), direction: [0, -1, 0], allowing: .estimatedPlane, alignment: .horizontal)
        return arView.session.raycast(q).first.map { $0.worldTransform.columns.3.y }
    }

    private func ensureFloor(_ p: Placed) {
        guard let a = p.anchor, !a.children.contains(where: { $0.name == "floor" }) else { return }
        let pos = p.root.position(relativeTo: nil)
        let fy = floorY(below: pos) ?? (pos.y - 0.6)
        let floor = makeFloor()
        floor.position = [0, fy - a.position(relativeTo: nil).y, 0]
        a.addChild(floor)
    }

    private func placeOnWall(_ item: Item, at pos: SIMD3<Float>, normal n: SIMD3<Float>) {
        let p = Models.make(item)
        let up = SIMD3<Float>(0, 1, 0)
        let right = simd_normalize(simd_cross(up, n))
        let anchor = AnchorEntity(world: pos)
        p.root.orientation = simd_quatf(float3x3(columns: (right, up, n)))
        let b = p.root.visualBounds(relativeTo: p.root)
        p.root.position = p.root.orientation.act([0, -b.center.y, 0.005])
        anchor.addChild(p.root)
        arView.installGestures([.translation, .rotation, .scale], for: p.root)
        arView.scene.addAnchor(anchor)
        p.anchor = anchor
        register(p)
    }

    /// 一键布置：树 + 小动物 + 礼物 + 气球 + 热可可 + 文字
    func placeScene() {
        let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY * 1.05)
        var results = arView.raycast(from: center, allowing: .existingPlaneGeometry, alignment: .horizontal)
        if results.isEmpty { results = arView.raycast(from: center, allowing: .estimatedPlane, alignment: .horizontal) }
        guard let r = results.first else { say("先把镜头对准地面，等它认出地面再点"); return }
        let c = SIMD3<Float>(r.worldTransform.columns.3.x, r.worldTransform.columns.3.y, r.worldTransform.columns.3.z)
        let cam = arView.cameraTransform.translation
        if simd_distance(c, cam) < 0.9 { say("离地面中心近了点，往后退一步再点"); return }
        var fwd = c - cam; fwd.y = 0; fwd = simd_normalize(fwd)
        let right = simd_normalize(simd_cross(fwd, [0, 1, 0]))
        let at = { (x: Float, z: Float) -> SIMD3<Float> in c + right * x - fwd * z }
        guard let tree = placeOnFloor(.tree, at: at(0, -0.25), facing: cam) else { return }
        for item in [Item.bell, .bell, .bell, .bauble, .bauble, .bauble, .bauble, .bauble, .bauble, .cane, .cane] {
            if let hook = tree.hooks.filter({ $0.used == nil }).randomElement() {
                let p = Models.make(item); register(p); hang(p, on: hook)
            }
        }
        placeOnFloor(.gift, at: at(-0.3, 0.1), drop: 0.3, facing: cam)
        placeOnFloor(.gift, at: at(0.28, 0.12), drop: 0.5, facing: cam)
        placeOnFloor(.bear, at: at(-0.12, 0.35), facing: cam)
        placeOnFloor(.bunny, at: at(0.16, 0.38), facing: cam)
        placeOnFloor(.penguin, at: at(0.55, 0.2), facing: cam)
        placeOnFloor(.snowman, at: at(-0.6, 0.15), facing: cam)
        placeOnFloor(.balloon, at: at(-0.42, -0.2), facing: cam)
        placeOnFloor(.balloon, at: at(0.45, -0.25), facing: cam)
        placeOnFloor(.cocoa, at: at(0.0, 0.62), facing: cam)
        sparkles.burst(at: c + [0, 0.3, 0], count: 30, speed: 0.9, up: 0.5, size: 0.035)
        sound.sparkle()
        say("布置好啦！伸手摸摸它们，拆拆礼物 🎁")
    }

    // MARK: - 挂钩
    private func nearestFreeHook(to pos: SIMD3<Float>, within maxD: Float) -> Hook? {
        var best: Hook?
        var bd = maxD
        for p in placed where p.item == .tree {
            for h in p.hooks where h.used == nil {
                let d = simd_distance(h.entity.position(relativeTo: nil), pos)
                if d < bd { bd = d; best = h }
            }
        }
        return best
    }

    private func hang(_ p: Placed, on hook: Hook) {
        hook.used = p.root
        p.hungOn = hook
        p.root.components.remove(PhysicsBodyComponent.self)
        p.root.components.remove(PhysicsMotionComponent.self)
        p.root.removeFromParent()
        p.anchor?.removeFromParent()
        p.anchor = nil
        hook.entity.addChild(p.root)
        p.root.transform = Transform()
        if var c = p.root.components[CollisionComponent.self] { c.mode = .trigger; p.root.components.set(c) }
        p.amp = 0.35
    }

    // MARK: - 删除
    private func remove(_ p: Placed) {
        if p.item == .tree {
            for h in p.hooks { if let e = h.used, let child = placed.first(where: { $0.root === e }) { placed.removeAll { $0 === child } } }
        }
        p.hungOn?.used = nil
        p.root.removeFromParent()
        p.anchor?.removeFromParent()
        placed.removeAll { $0 === p }
        for i in 0..<grabbed.count where grabbed[i] === p { grabbed[i] = nil }
    }
    func undo() { if let last = placed.last { remove(last); sound.pop(rate: 0.8, volume: 0.3) } }
    func clearAll() { for p in placed.reversed() { remove(p) }; sparkles.clear() }

    // MARK: - 按钮
    func toggleSnow() {
        snowing.toggle()
        if snowing {
            let a = AnchorEntity(world: arView.cameraTransform.translation + [0, 1.5, 0])
            let e = Entity()
            var pe = ParticleEmitterComponent.Presets.snow
            pe.emitterShapeSize = [5, 0.1, 5]
            pe.mainEmitter.birthRate = 600
            e.components.set(pe)
            a.addChild(e)
            arView.scene.addAnchor(a)
            snowAnchor = a
        } else {
            snowAnchor?.removeFromParent()
            snowAnchor = nil
        }
    }

    func toggleLights() {
        lightsOn.toggle()
        for p in placed where p.item == .tree {
            p.light?.light.intensity = lightsOn ? 400 : 0
            if lightsOn { p.flash = 1 }
        }
        sound.sparkle(rate: lightsOn ? 1 : 0.8, volume: 0.3)
    }

    func toggleWand() {
        wand.toggle()
        say(wand ? "魔法棒开啦：伸出食指在空中画画 ✨" : "魔法棒收起来了")
    }

    func takePhoto() {
        arView.snapshot(saveToHDR: false) { [weak self] image in
            guard let self, let image else { return }
            UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
            self.flash = true
            self.sound.sparkle(rate: 1.2, volume: 0.35)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.flash = false }
            self.say("拍好啦，已存到相册 📸")
        }
    }

    // MARK: - 互动
    private func placedFor(_ e: Entity) -> Placed? {
        var cur: Entity? = e
        while let c = cur {
            if c.name == "finger" || c.name == "floor" { return nil }
            if let p = placed.first(where: { $0.root === c }) { return p }
            cur = c.parent
        }
        return nil
    }

    /// 世界坐标里的这个点是不是碰到了物体
    private func touches(_ p: Placed, _ w: SIMD3<Float>) -> Bool {
        let l = p.root.convert(position: w, from: nil)
        let pad: Float = 0.012
        switch p.item {
        case .tree:
            let r = Models.treeRadius(l.y)
            return r > 0 && simd_length(SIMD2<Float>(l.x, l.z)) < r + pad
        case .balloon:
            guard let piv = p.swingPivot, let b = piv.children.first(where: { $0.name == "balloon" }) else { return false }
            return simd_distance(b.position(relativeTo: nil), w) < 0.14
        default:
            let b = p.bounds
            return l.x > b.min.x - pad && l.x < b.max.x + pad && l.y > b.min.y - pad && l.y < b.max.y + pad && l.z > b.min.z - pad && l.z < b.max.z + pad
        }
    }

    private func headTop(_ p: Placed) -> SIMD3<Float> {
        let b = p.root.visualBounds(relativeTo: nil)
        return [b.center.x, b.max.y + 0.02, b.center.z]
    }

    private func interact(_ p: Placed, at point: SIMD3<Float>, push: SIMD3<Float>?) {
        let now = CACurrentMediaTime()
        if now - p.lastTouch < 0.45 { return }
        p.lastTouch = now
        p.touches += 1
        haptic.impactOccurred(intensity: 0.8)
        sparkles.burst(at: point, count: 8, speed: 0.35, up: 0.25, size: 0.022)
        switch p.item {
        case .tree:
            p.amp = 0.08
            p.flash = 1
            for h in p.hooks { if let e = h.used, let c = placed.first(where: { $0.root === e }) { c.amp = 0.5 } }
            let top = p.root.position(relativeTo: nil) + [0, 1.0, 0]
            sparkles.snowfall(center: top, radius: 0.3, count: 40)
            sparkles.burst(at: top, count: 10, kinds: [.star], speed: 0.3, up: 0.2, size: 0.03)
            sound.sparkle()
        case .snowman, .bear, .penguin, .bunny:
            p.hopStart = time
            p.spinHop = p.touches % 3 == 0
            sparkles.hearts(at: headTop(p), count: p.spinHop ? 10 : 5)
            sound.pop(rate: .random(in: 1.0...1.5))
        case .gift:
            p.open.toggle()
            if p.open {
                let top = headTop(p)
                sparkles.burst(at: top, count: 34, speed: 0.8, up: 0.6, size: 0.03)
                sound.sparkle(rate: 1.1)
                say("哇～打开啦！再碰一下可以盖上")
            } else {
                sound.pop(rate: 0.9)
            }
        case .cocoa:
            p.amp = 1
            sparkles.burst(at: headTop(p), count: 10, kinds: [.dot, .heart], speed: 0.15, up: 0.25, size: 0.018)
            sound.pop(rate: 1.3, volume: 0.35)
        case .balloon:
            var dir = push ?? (p.root.position(relativeTo: nil) - arView.cameraTransform.translation)
            dir.y = 0
            if simd_length(dir) < 0.001 { dir = [0, 0, -1] }
            let l = p.root.convert(direction: simd_normalize(dir), from: nil)
            p.springVel += SIMD2<Float>(l.z, -l.x) * 2.2
            sound.pop(rate: 1.7, volume: 0.35)
        case .bell:
            p.amp = 0.7
            sound.ring(rate: .random(in: 0.95...1.1))
        case .bauble, .cane:
            p.amp = 0.6
            sound.ring(rate: 1.6, volume: 0.15)
        case .wreath, .textEN, .textCN:
            p.pulse = 1
            sparkles.burst(at: point, count: 14, kinds: [.heart, .star], speed: 0.4, size: 0.026)
            sound.sparkle(rate: 1.2, volume: 0.3)
        }
        // 没挂着的动态物体会被轻轻推开
        if p.hungOn == nil, p.item.dynamic, grabbed.allSatisfy({ $0 !== p }) {
            var away = push ?? (p.root.position(relativeTo: nil) - arView.cameraTransform.translation)
            away.y = 0
            if simd_length(away) > 0.001 {
                let imp = simd_normalize(away) * 0.25 + SIMD3<Float>(0, 0.5, 0)
                p.root.applyLinearImpulse(imp * 0.35, relativeTo: nil)
            }
        }
    }

    // MARK: - 每帧
    private func update(_ dt: Float) {
        time += Double(dt)
        let t = Float(time)
        let cam = arView.cameraTransform.translation
        sparkles.update(dt, camera: cam)
        let twinkle = Int(time * 12) != lastTwinkle
        lastTwinkle = Int(time * 12)

        for p in placed {
            // 出场：弹一下长出来
            let age = Float(time - p.born)
            var s: Float = 1
            if age < 0.55 {
                let k = age / 0.55, c1: Float = 1.9
                s = 1 + (c1 + 1) * pow(k - 1, 3) + c1 * pow(k - 1, 2)
                s = max(0.01, s)
            }
            var scale = SIMD3<Float>(repeating: s)
            var offset = SIMD3<Float>(0, 0, 0)
            var rot = simd_quatf(angle: 0, axis: [0, 1, 0])

            if p.item.character {
                // 呼吸
                let breathe = 1 + 0.018 * sin(t * 2.2 + p.phase)
                scale *= SIMD3<Float>(1, breathe, 1)
                // 跳一下（有时候转个圈）
                let ht = Float(time - p.hopStart)
                if ht >= 0 && ht < 0.6 {
                    let k = ht / 0.6
                    offset.y = 0.11 * sin(.pi * k)
                    let sq = 1 - 0.16 * sin(2 * .pi * k) * (1 - k)
                    scale *= SIMD3<Float>(1 / sqrt(sq), sq, 1 / sqrt(sq))
                    if p.spinHop { rot = simd_quatf(angle: 2 * .pi * k, axis: [0, 1, 0]) }
                    for (i, f) in p.flippers.enumerated() {
                        let sgn: Float = i == 0 ? -1 : 1
                        f.orientation = simd_quatf(angle: sgn * (0.3 + 0.7 * abs(sin(k * .pi * 4))), axis: [0, 0, 1])
                    }
                } else if p.item == .penguin {
                    // 企鹅左右摇摆
                    rot = simd_quatf(angle: 0.05 * sin(t * 3 + p.phase), axis: [0, 0, 1])
                }
                // 头跟着你转
                if let head = p.head {
                    let l = p.root.convert(position: cam, from: nil) - head.position
                    let yaw = max(-0.75, min(0.75, atan2(l.x, l.z)))
                    let pitch = max(-0.3, min(0.3, -atan2(l.y - 0.1, simd_length(SIMD2<Float>(l.x, l.z))) * 0.5))
                    let target = simd_quatf(angle: yaw, axis: [0, 1, 0]) * simd_quatf(angle: pitch, axis: [1, 0, 0]) * simd_quatf(angle: 0.08 * sin(t * 1.3 + p.phase), axis: [0, 0, 1])
                    head.orientation = simd_slerp(head.orientation, target, min(1, dt * 4))
                }
                // 眨眼
                if time > p.blinkAt {
                    let bt = time - p.blinkAt
                    let closed = bt < 0.13
                    for (e, base) in p.eyes { e.scale = closed ? SIMD3<Float>(base.x, base.y * 0.12, base.z) : base }
                    if !closed { p.blinkAt = time + Double.random(in: 2...5) }
                }
                // 兔耳朵偶尔抖一下
                for (i, ear) in p.ears.enumerated() where p.item == .bunny {
                    let sgn: Float = i == 0 ? -1 : 1
                    let tw = max(0, sin(t * 0.9 + Float(i))) > 0.97 ? sin(t * 40) * 0.15 : 0
                    ear.orientation = simd_quatf(angle: -sgn * 0.18 + tw, axis: [0, 0, 1])
                }
            }

            if p.item == .tree {
                p.amp *= exp(-dt * 2.5)
                rot = simd_quatf(angle: p.amp * sin(t * 11), axis: [0, 0, 1])
            }
            if p.pulse > 0.001 {
                p.pulse *= exp(-dt * 3)
                scale *= 1 + 0.12 * p.pulse * sin(t * 18)
            }
            // 礼物盖子
            if let lid = p.lid {
                let target: Float = p.open ? 1 : 0
                p.lidT += (target - p.lidT) * min(1, dt * 6)
                let e = p.lidT
                lid.orientation = simd_quatf(angle: -1.95 * e, axis: [1, 0, 0])
                if let sur = p.surprise {
                    let ss = max(0.001, e)
                    sur.scale = SIMD3<Float>(repeating: ss)
                    sur.position.y = 0.06 + e * (0.26 + 0.015 * sin(t * 2.5))
                    sur.orientation = simd_quatf(angle: t * 1.6, axis: [0, 1, 0])
                }
            }
            // 热可可的热气和棉花糖
            if !p.steam.isEmpty {
                for (i, e) in p.steam.enumerated() {
                    let k = (t * 0.35 + Float(i) / Float(p.steam.count)).truncatingRemainder(dividingBy: 1)
                    e.position = [sin(t * 1.5 + Float(i) * 2) * 0.012, 0.12 + k * 0.14, cos(t * 1.2 + Float(i)) * 0.01]
                    e.scale = SIMD3<Float>(repeating: max(0.001, sin(k * .pi) * (0.7 + k)))
                }
                p.amp *= exp(-dt * 2)
                for (i, m) in p.bobbers.enumerated() {
                    m.position.y = 0.11 + p.amp * 0.025 * abs(sin(t * 12 + Float(i) * 1.3))
                }
            }
            // 气球：像弹簧一样摇回来
            if p.item == .balloon, let piv = p.swingPivot {
                let breeze = SIMD2<Float>(sin(t * 0.7 + p.phase), cos(t * 0.53 + p.phase)) * 0.03
                p.springVel += (-(p.springAng - breeze) * 9 - p.springVel * 1.6) * dt
                p.springAng += p.springVel * dt
                p.springAng = simd_clamp(p.springAng, SIMD2<Float>(repeating: -0.8), SIMD2<Float>(repeating: 0.8))
                piv.orientation = simd_quatf(angle: p.springAng.x, axis: [1, 0, 0]) * simd_quatf(angle: p.springAng.y, axis: [0, 0, 1])
                offset.y += 0.01 * sin(t * 1.4 + p.phase)
            } else if let piv = p.swingPivot {
                if p.hungOn != nil {
                    p.amp *= exp(-dt * 0.9)
                    let a = (p.amp + 0.025) * sin(t * 3.4 + p.phase), b = (p.amp * 0.6 + 0.015) * sin(t * 2.7 + p.phase)
                    piv.orientation = simd_quatf(angle: a, axis: [0, 0, 1]) * simd_quatf(angle: b, axis: [1, 0, 0])
                } else {
                    piv.orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
                }
            }
            // 彩灯闪烁
            if twinkle && !p.bulbs.isEmpty {
                p.flash *= 0.85
                for (i, b) in p.bulbs.enumerated() {
                    guard var m = b.model?.materials.first as? PhysicallyBasedMaterial else { continue }
                    let w = max(0, sin(t * 2.2 + Float(i) * 1.7))
                    let isStar = i == p.bulbs.count - 1
                    let on: Float = lightsOn ? 1 : 0.05
                    m.emissiveIntensity = isStar ? (0.5 + 0.4 * w + p.flash * 2) * on + 0.1 : (0.4 + 3.5 * w * w + p.flash * 4) * on
                    b.model?.materials = [m]
                }
            }
            p.content.transform = Transform(scale: scale, rotation: rot, translation: offset)
        }
    }

    // MARK: - 手部识别
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard !visionBusy else { return }
        visionBusy = true
        let image = frame.capturedImage
        let depth: CVPixelBuffer? = frame.sceneDepth?.depthMap ?? frame.estimatedDepthData
        let size = arView.bounds.size
        let display = frame.displayTransform(for: .portrait, viewportSize: size)
        let request = handRequest
        visionQueue.async { [weak self] in
            let handler = VNImageRequestHandler(cvPixelBuffer: image, orientation: .right, options: [:])
            try? handler.perform([request])
            var hands: [[(CGPoint, Float)?]] = []
            for obs in (request.results ?? []).prefix(2) {
                var tips: [(CGPoint, Float)?] = []
                for j in [VNHumanHandPoseObservation.JointName.indexTip, .thumbTip, .middleTip] {
                    guard let pt = try? obs.recognizedPoint(j), pt.confidence > 0.35 else { tips.append(nil); continue }
                    let u = pt.location.x, v = 1 - pt.location.y
                    let native = CGPoint(x: v, y: 1 - u)
                    let vn = native.applying(display)
                    let screen = CGPoint(x: vn.x * size.width, y: vn.y * size.height)
                    if let depth, let d = ARController.sampleDepth(depth, native) { tips.append((screen, d)) } else { tips.append(nil) }
                }
                hands.append(tips)
            }
            DispatchQueue.main.async {
                self?.visionBusy = false
                self?.updateFingers(hands)
            }
        }
    }

    static func sampleDepth(_ buf: CVPixelBuffer, _ p: CGPoint) -> Float? {
        CVPixelBufferLockBaseAddress(buf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buf, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buf) else { return nil }
        let w = CVPixelBufferGetWidth(buf), h = CVPixelBufferGetHeight(buf), row = CVPixelBufferGetBytesPerRow(buf)
        let fmt = CVPixelBufferGetPixelFormatType(buf)
        let cx = Int(p.x * CGFloat(w)), cy = Int(p.y * CGFloat(h))
        var best: Float = .infinity
        for dy in -2...2 {
            for dx in -2...2 {
                let x = min(max(cx + dx, 0), w - 1), y = min(max(cy + dy, 0), h - 1)
                let line = base.advanced(by: y * row)
                var v: Float = 0
                if fmt == kCVPixelFormatType_DepthFloat32 || fmt == kCVPixelFormatType_OneComponent32Float {
                    v = line.assumingMemoryBound(to: Float32.self)[x]
                } else if fmt == kCVPixelFormatType_DepthFloat16 || fmt == kCVPixelFormatType_OneComponent16Half {
                    v = Float(Float16(bitPattern: line.assumingMemoryBound(to: UInt16.self)[x]))
                } else {
                    return nil
                }
                if v.isFinite && v > 0.08 && v < 3 { best = min(best, v) }
            }
        }
        return best.isFinite ? best : nil
    }

    private func updateFingers(_ hands: [[(CGPoint, Float)?]]) {
        let now = CACurrentMediaTime()
        let dt = Float(max(now - lastVision, 0.016))
        lastVision = now
        let m = arView.cameraTransform.matrix
        let fwd = -SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        var worldTips: [[SIMD3<Float>?]] = []
        for i in 0..<6 {
            let h = i / 3, j = i % 3
            var world: SIMD3<Float>?
            if h < hands.count, let tip = hands[h][j], let ray = arView.ray(through: tip.0) {
                let cosA = max(simd_dot(ray.direction, fwd), 0.3)
                world = ray.origin + ray.direction * (tip.1 / cosA)
            }
            if j == 0 { worldTips.append([]) }
            worldTips[h].append(world)
            let f = fingers[i]
            if let world {
                if let prev = fingerPrev[i] {
                    // 平滑一下，减少抖动
                    let smoothed = prev + (world - prev) * 0.7
                    fingerVel[i] = (smoothed - prev) / dt
                    f.components.set(PhysicsMotionComponent(linearVelocity: fingerVel[i]))
                    f.position = smoothed
                    fingerPrev[i] = smoothed
                } else {
                    f.position = world
                    fingerPrev[i] = world
                    fingerVel[i] = .zero
                }
            } else {
                f.position = [0, -100, 0]
                f.components.set(PhysicsMotionComponent())
                fingerPrev[i] = nil
                fingerVel[i] = .zero
            }
        }
        // 指尖碰到东西 → 有反应；魔法棒 → 留下星光
        for i in [0, 2, 3, 5] {
            guard let w = fingerPrev[i] else { continue }
            if wand && (i == 0 || i == 3) { sparkles.trail(at: w) }
            if grabbed[i / 3] != nil { continue }
            for p in placed where touches(p, w) {
                var v = fingerVel[i]
                v.y = 0
                interact(p, at: w, push: simd_length(v) > 0.05 ? v : nil)
            }
        }
        // 捏合（拇指和食指靠近）= 拿起物体
        for h in 0..<2 {
            let tips = worldTips[h]
            guard let index = tips[0], let thumb = tips[1] else { release(h); continue }
            let pinch = (index + thumb) / 2
            if simd_distance(index, thumb) < 0.035 {
                if grabbed[h] == nil, let p = nearestGrabbable(to: pinch, within: 0.12) {
                    grab(p, hand: h, at: pinch)
                }
                if let p = grabbed[h] {
                    p.root.setPosition(pinch + grabOffset[h], relativeTo: nil)
                }
            } else {
                release(h)
            }
        }
    }

    private func nearestGrabbable(to pos: SIMD3<Float>, within maxD: Float) -> Placed? {
        var best: Placed?
        var bd = maxD
        for p in placed where p.item != .tree {
            let b = p.root.visualBounds(relativeTo: nil)
            let d = simd_distance(b.center, pos) - simd_length(b.extents) * 0.3
            if d < bd { bd = d; best = p }
        }
        return best
    }

    private func grab(_ p: Placed, hand h: Int, at pinch: SIMD3<Float>) {
        if let hook = p.hungOn {
            hook.used = nil
            p.hungOn = nil
            let world = p.root.transformMatrix(relativeTo: nil)
            p.root.removeFromParent()
            let a = AnchorEntity(world: world.columns.3.xyz)
            a.addChild(p.root)
            p.root.transform = Transform()
            arView.scene.addAnchor(a)
            p.anchor = a
        }
        if var body = p.root.components[PhysicsBodyComponent.self] {
            body.mode = .kinematic
            p.root.components.set(body)
        }
        grabOffset[h] = p.root.position(relativeTo: nil) - pinch
        grabbed[h] = p
        haptic.impactOccurred(intensity: 1)
        sound.pop(rate: 1.6, volume: 0.3)
        if p.item.character { p.hopStart = time; sparkles.hearts(at: headTop(p), count: 4) }
    }

    private func release(_ h: Int) {
        guard let p = grabbed[h] else { return }
        grabbed[h] = nil
        let pos = p.root.position(relativeTo: nil)
        if p.item.hangs, let hook = nearestFreeHook(to: pos, within: 0.15) {
            hang(p, on: hook)
            sound.ring(rate: 1.2, volume: 0.3)
            return
        }
        if p.item.dynamic {
            if var body = p.root.components[PhysicsBodyComponent.self] {
                body.mode = .dynamic
                p.root.components.set(body)
            } else {
                p.root.components.set(PhysicsBodyComponent(massProperties: .init(mass: 0.4), material: .generate(friction: 0.6, restitution: 0.25), mode: .dynamic))
            }
            if var c = p.root.components[CollisionComponent.self] { c.mode = .default; p.root.components.set(c) }
            ensureFloor(p)
        } else if let fy = floorY(below: pos) {
            // 放手后落回地面，轻轻弹一下
            p.root.setPosition([pos.x, fy, pos.z], relativeTo: nil)
            p.hopStart = time
            sound.pop(rate: 1.1, volume: 0.3)
        }
    }
}

extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3<Float>(x, y, z) }
}
