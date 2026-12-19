import ARKit
import RealityKit
import Vision
import Combine
import SwiftUI

/// 负责 AR 会话、放置物体、手部识别与触碰、物理和动画
final class ARController: NSObject, ObservableObject, ARSessionDelegate, ARCoachingOverlayViewDelegate {
    @Published var selected: Item = .tree
    @Published var message = "慢慢移动手机，让它认出地面"
    @Published var snowing = false

    let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)

    private var didSetup = false
    private var placed: [Placed] = []
    private var subs: [Cancellable] = []
    private var time: TimeInterval = 0
    private var lastTwinkle = 0
    private var hasLiDAR = false
    private let sound = BellSound()
    private var snowAnchor: AnchorEntity?

    // 手指：每只手 3 个指尖（食指、拇指、中指），最多 2 只手
    private let fingerAnchor = AnchorEntity(world: .zero)
    private var fingers: [ModelEntity] = []
    private var fingerPrev: [SIMD3<Float>?] = Array(repeating: nil, count: 6)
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
        config.environmentTexturing = .automatic          // 用真实环境生成反射和光照
        config.isLightEstimationEnabled = true
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh               // 激光雷达：重建房间网格
            hasLiDAR = true
        }
        // 深度：激光雷达机型用场景深度，其他机型用人像深度（手也算人像）
        let both: ARConfiguration.FrameSemantics = [.sceneDepth, .personSegmentationWithDepth]
        if ARWorldTrackingConfiguration.supportsFrameSemantics(both) {
            config.frameSemantics.formUnion(both)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) {
            config.frameSemantics.insert(.personSegmentationWithDepth)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }

        if hasLiDAR {
            // 真实物体能挡住虚拟物体，虚拟物体能落在真实桌面上、被真实灯光照亮
            arView.environment.sceneUnderstanding.options = [.occlusion, .physics, .receivesLighting, .collision]
        }
        arView.renderOptions.insert(.disableMotionBlur)
        arView.session.delegate = self
        arView.session.run(config)

        let coach = ARCoachingOverlayView()
        coach.session = arView.session
        coach.goal = .horizontalPlane
        coach.activatesAutomatically = true
        coach.delegate = self
        coach.translatesAutoresizingMaskIntoConstraints = false
        arView.addSubview(coach)
        NSLayoutConstraint.activate([
            coach.topAnchor.constraint(equalTo: arView.topAnchor), coach.bottomAnchor.constraint(equalTo: arView.bottomAnchor),
            coach.leadingAnchor.constraint(equalTo: arView.leadingAnchor), coach.trailingAnchor.constraint(equalTo: arView.trailingAnchor),
        ])

        arView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(onTap(_:))))
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(onLongPress(_:)))
        lp.minimumPressDuration = 0.6
        arView.addGestureRecognizer(lp)

        // 指尖碰撞体（看不见，跟着真实手指移动）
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

        subs.append(arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] e in self?.update(Float(e.deltaTime)) })
        subs.append(arView.scene.subscribe(to: CollisionEvents.Began.self) { [weak self] e in self?.collided(e.entityA, e.entityB) })
    }

    func coachingOverlayViewDidDeactivate(_ coachingOverlayView: ARCoachingOverlayView) {
        say(hasLiDAR ? "点一下地面或桌面放东西。伸手进去可以碰它们，捏住能拿起来" : "点一下地面或桌面放东西。伸手进去可以碰它们")
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        say("AR 出错了：\(error.localizedDescription)")
    }

    private func say(_ s: String) {
        message = s
        let current = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            if self?.message == current { self?.message = "" }
        }
    }

    // MARK: - 放置
    @objc private func onTap(_ g: UITapGestureRecognizer) {
        let pt = g.location(in: arView)
        if let hit = arView.entity(at: pt), let p = placedFor(hit) {
            interact(p, tapped: true)
            return
        }
        var results = arView.raycast(from: pt, allowing: .existingPlaneGeometry, alignment: .any)
        if results.isEmpty { results = arView.raycast(from: pt, allowing: .estimatedPlane, alignment: .any) }
        guard let r = results.first else { say("没找到平面：对准地面或桌面，慢慢移动一下手机"); return }
        let t = r.worldTransform
        let pos = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        if r.targetAlignment == .vertical {
            guard selected.wallOK else { say("\(selected.title)要放在地面或桌面上；花环和文字可以贴墙"); return }
            var n = SIMD3<Float>(t.columns.1.x, t.columns.1.y, t.columns.1.z)
            n.y = 0
            if simd_length(n) < 0.1 { n = arView.cameraTransform.translation - pos; n.y = 0 }
            placeOnWall(selected, at: pos, normal: simd_normalize(n))
        } else {
            placeOnFloor(selected, at: pos)
        }
    }

    @objc private func onLongPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began else { return }
        if let hit = arView.entity(at: g.location(in: arView)), let p = placedFor(hit) {
            remove(p)
            say("删掉了")
        }
    }

    @discardableResult
    private func placeOnFloor(_ item: Item, at pos: SIMD3<Float>, drop: Float = 0.25, facing: SIMD3<Float>? = nil) -> Placed? {
        if item.hangs, let hook = nearestFreeHook(to: pos, within: 0.9) {
            let p = Models.make(item)
            placed.append(p)
            hang(p, on: hook)
            say("挂到圣诞树上了，用手指碰一下试试")
            return p
        }
        let p = Models.make(item)
        let anchor = AnchorEntity(world: pos)
        let look = facing ?? arView.cameraTransform.translation
        let d = look - pos
        p.root.orientation = simd_quatf(angle: atan2(d.x, d.z), axis: [0, 1, 0])

        // 看不见的地板，保证没有激光雷达时东西也不会掉下去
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
        placed.append(p)
        return p
    }

    private func makeFloor() -> ModelEntity {
        let floor = ModelEntity()
        floor.name = "floor"
        floor.components.set(CollisionComponent(shapes: [ShapeResource.generateBox(size: [4, 0.02, 4]).offsetBy(translation: [0, -0.01, 0])]))
        floor.components.set(PhysicsBodyComponent(massProperties: .default, material: .generate(friction: 0.7, restitution: 0.2), mode: .static))
        return floor
    }

    /// 从树上摘下来的东西所在的锚点没有地板：往下找真实地面补一块
    private func ensureFloor(_ p: Placed) {
        guard let a = p.anchor, !a.children.contains(where: { $0.name == "floor" }) else { return }
        let pos = p.root.position(relativeTo: nil)
        let q = ARRaycastQuery(origin: pos + SIMD3<Float>(0, 0.05, 0), direction: [0, -1, 0], allowing: .estimatedPlane, alignment: .horizontal)
        let floorY = arView.session.raycast(q).first.map { $0.worldTransform.columns.3.y } ?? (pos.y - 0.6)
        let floor = makeFloor()
        floor.position = [0, floorY - a.position(relativeTo: nil).y, 0]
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
        placed.append(p)
    }

    /// 一键摆一个圣诞小院：在正前方的地面上
    func placeScene() {
        let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY * 1.15)
        var results = arView.raycast(from: center, allowing: .existingPlaneGeometry, alignment: .horizontal)
        if results.isEmpty { results = arView.raycast(from: center, allowing: .estimatedPlane, alignment: .horizontal) }
        guard let r = results.first else { say("先把镜头对准地面，等它认出地面再点"); return }
        let c = SIMD3<Float>(r.worldTransform.columns.3.x, r.worldTransform.columns.3.y, r.worldTransform.columns.3.z)
        let cam = arView.cameraTransform.translation
        var fwd = c - cam; fwd.y = 0; fwd = simd_normalize(fwd)
        let right = simd_normalize(simd_cross(fwd, [0, 1, 0]))
        let at = { (x: Float, z: Float) -> SIMD3<Float> in c + right * x - fwd * z }
        guard let tree = placeOnFloor(.tree, at: at(0, -0.3), facing: cam) else { return }
        for item in [Item.bell, .bell, .bell, .bell, .bauble, .bauble, .bauble, .bauble, .bauble, .bauble, .cane, .cane] {
            if let hook = tree.hooks.filter({ $0.used == nil }).randomElement() {
                let p = Models.make(item); placed.append(p); hang(p, on: hook)
            }
        }
        placeOnFloor(.gift, at: at(-0.35, 0.05), drop: 0.4, facing: cam)
        placeOnFloor(.gift, at: at(0.33, 0.1), drop: 0.7, facing: cam)
        placeOnFloor(.gift, at: at(0.0, 0.3), drop: 1.0, facing: cam)
        placeOnFloor(.snowman, at: at(1.0, 0.0), facing: cam)
        placeOnFloor(.lantern, at: at(-0.8, 0.35), facing: cam)
        placeOnFloor(.textCN, at: at(0, 0.75), facing: cam)
        if !snowing { toggleSnow() }
        say("摆好了。走近一点，伸手碰碰铃铛，推推礼物")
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
    func undo() { if let last = placed.last { remove(last) } }
    func clearAll() { for p in placed.reversed() { remove(p) } }

    // MARK: - 下雪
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

    private func interact(_ p: Placed, tapped: Bool) {
        let now = CACurrentMediaTime()
        if now - p.lastTouch < 0.35 { return }
        p.lastTouch = now
        switch p.item {
        case .bell:
            p.amp = 0.7
            sound.ring(rate: Float.random(in: 0.95...1.1))
        case .bauble, .cane:
            p.amp = 0.6
            sound.ring(rate: 1.6, volume: 0.15)
        case .tree:
            p.amp = 0.05
            for h in p.hooks { if let e = h.used, let c = placed.first(where: { $0.root === e }) { c.amp = 0.45 } }
            sound.ring(rate: 1.3, volume: 0.35)
        case .snowman:
            p.amp = 0.16
        default:
            break
        }
        // 点一下：没挂着的动态物体会被轻轻弹起
        if tapped, p.hungOn == nil, p.item.dynamic {
            var away = p.root.position(relativeTo: nil) - arView.cameraTransform.translation
            away.y = 0
            let imp = simd_normalize(away) * 0.25 + SIMD3<Float>(0, 0.6, 0)
            p.root.applyLinearImpulse(imp * 0.4, relativeTo: nil)
        }
    }

    private func collided(_ a: Entity, _ b: Entity) {
        let other: Entity
        if a.name == "finger" { other = b } else if b.name == "finger" { other = a } else { return }
        if let p = placedFor(other) { interact(p, tapped: false) }
    }

    // MARK: - 每帧
    private func update(_ dt: Float) {
        time += Double(dt)
        let t = Float(time)
        let twinkle = Int(time * 10) != lastTwinkle
        lastTwinkle = Int(time * 10)
        for p in placed {
            if let piv = p.swingPivot {
                if p.hungOn != nil {
                    p.amp *= exp(-dt * 0.9)
                    let a = (p.amp + 0.025) * sin(t * 3.4 + p.phase), b = (p.amp * 0.6 + 0.015) * sin(t * 2.7 + p.phase)
                    piv.orientation = simd_quatf(angle: a, axis: [0, 0, 1]) * simd_quatf(angle: b, axis: [1, 0, 0])
                } else {
                    piv.orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
                }
            }
            if let w = p.wobble {
                p.amp *= exp(-dt * 2.5)
                let k: Float = p.item == .tree ? 11 : 9
                w.orientation = simd_quatf(angle: p.amp * sin(t * k), axis: [0, 0, 1])
            }
            if twinkle {
                for (i, b) in p.bulbs.enumerated() {
                    guard var m = b.model?.materials.first as? PhysicallyBasedMaterial else { continue }
                    let s = max(0, sin(t * 2.2 + Float(i) * 1.7))
                    m.emissiveIntensity = p.item == .lantern ? 5 + sin(t * 13) * 0.8 : 0.6 + 4 * s * s
                    b.model?.materials = [m]
                }
            }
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
                    // Vision：竖屏图像坐标，原点在左下 → 相机原始（横向）坐标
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

    /// 取指尖附近 5×5 像素里最近的深度（手指最靠近镜头）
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
                    f.components.set(PhysicsMotionComponent(linearVelocity: (world - prev) / dt))
                }
                f.position = world
                fingerPrev[i] = world
            } else {
                f.position = [0, -100, 0]
                f.components.set(PhysicsMotionComponent())
                fingerPrev[i] = nil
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
        for p in placed where p.item != .tree && p.item != .snowman {
            let b = p.root.visualBounds(relativeTo: nil)
            let d = simd_distance(b.center, pos) - simd_length(b.extents) * 0.3
            if d < bd { bd = d; best = p }
        }
        return best
    }

    private func grab(_ p: Placed, hand h: Int, at pinch: SIMD3<Float>) {
        if let hook = p.hungOn {
            // 从树上摘下来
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
        sound.ring(rate: 1.8, volume: 0.1)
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
        }
    }
}

extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3<Float>(x, y, z) }
}
