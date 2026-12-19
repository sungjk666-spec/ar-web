import RealityKit
import UIKit
import simd

// 自定义网格：旋转体（铃铛）、圆环（围巾、蝴蝶结）、沿路径的管子（拐杖糖、彩带）
enum Meshes {
    /// 绕 y 轴旋转一条轮廓线（从下到上，x 为半径）
    static func lathe(_ profile: [SIMD2<Float>], segments: Int = 48) -> MeshResource {
        var pos: [SIMD3<Float>] = [], nor: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], idx: [UInt32] = []
        let n = profile.count
        for i in 0..<n {
            let prev = profile[max(i - 1, 0)], next = profile[min(i + 1, n - 1)]
            let t = simd_normalize(next - prev + SIMD2<Float>(0, 1e-5))
            let n2 = SIMD2<Float>(t.y, -t.x)
            for j in 0...segments {
                let a = Float(j) / Float(segments) * 2 * .pi
                let c = cos(a), s = sin(a)
                pos.append([profile[i].x * c, profile[i].y, profile[i].x * s])
                nor.append(simd_normalize([n2.x * c, n2.y, n2.x * s]))
                uv.append([Float(j) / Float(segments), Float(i) / Float(n - 1)])
            }
        }
        let row = UInt32(segments + 1)
        for i in 0..<(n - 1) {
            for j in 0..<segments {
                let a = UInt32(i) * row + UInt32(j), b = a + 1, c = a + row, d = c + 1
                idx += [a, c, b, b, c, d]
            }
        }
        return build("lathe", pos, nor, uv, idx)
    }

    static func torus(major: Float, minor: Float, segU: Int = 48, segV: Int = 16) -> MeshResource {
        var pos: [SIMD3<Float>] = [], nor: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], idx: [UInt32] = []
        for i in 0...segU {
            let u = Float(i) / Float(segU) * 2 * .pi
            for j in 0...segV {
                let v = Float(j) / Float(segV) * 2 * .pi
                let n: SIMD3<Float> = [cos(v) * cos(u), sin(v), cos(v) * sin(u)]
                pos.append([(major + minor * cos(v)) * cos(u), minor * sin(v), (major + minor * cos(v)) * sin(u)])
                nor.append(n)
                uv.append([Float(i) / Float(segU) * 6, Float(j) / Float(segV)])
            }
        }
        let row = UInt32(segV + 1)
        for i in 0..<segU {
            for j in 0..<segV {
                let a = UInt32(i) * row + UInt32(j), b = a + row, c = a + 1, d = b + 1
                // u 方向对应轮廓的“环向”，v 方向对应“沿线”
                idx += [a, c, b, b, c, d]
            }
        }
        return build("torus", pos, nor, uv, idx)
    }

    /// 沿一串点生成圆管
    static func tube(_ pts: [SIMD3<Float>], radius: Float, sides: Int = 12, uvRepeat: Float = 1) -> MeshResource {
        var pos: [SIMD3<Float>] = [], nor: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], idx: [UInt32] = []
        let n = pts.count
        var normal = SIMD3<Float>(0, 0, 1)
        var length: Float = 0
        for i in 0..<n {
            if i > 0 { length += simd_length(pts[i] - pts[i - 1]) }
            let t = simd_normalize(pts[min(i + 1, n - 1)] - pts[max(i - 1, 0)])
            // 平行移动标架
            normal = simd_normalize(normal - t * simd_dot(normal, t) + SIMD3<Float>(1e-5, 0, 0))
            let b = simd_normalize(simd_cross(normal, t))
            for j in 0...sides {
                let a = Float(j) / Float(sides) * 2 * .pi
                let d = normal * cos(a) + b * sin(a)
                pos.append(pts[i] + d * radius)
                nor.append(d)
                uv.append([Float(j) / Float(sides), length * uvRepeat])
            }
        }
        let row = UInt32(sides + 1)
        for i in 0..<(n - 1) {
            for j in 0..<sides {
                let a = UInt32(i) * row + UInt32(j), b = a + 1, c = a + row, d = c + 1
                idx += [a, c, b, b, c, d]
            }
        }
        return build("tube", pos, nor, uv, idx)
    }

    private static func build(_ name: String, _ p: [SIMD3<Float>], _ n: [SIMD3<Float>], _ uv: [SIMD2<Float>], _ idx: [UInt32]) -> MeshResource {
        var d = MeshDescriptor(name: name)
        d.positions = MeshBuffers.Positions(p)
        d.normals = MeshBuffers.Normals(n)
        d.textureCoordinates = MeshBuffers.TextureCoordinates(uv)
        d.primitives = .triangles(idx)
        return try! MeshResource.generate(from: [d])
    }
}

// 材质
enum Mat {
    static func pbr(_ c: UIColor, rough: Float = 0.5, metal: Float = 0, clear: Float = 0, texture: TextureResource? = nil) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        if let texture {
            m.baseColor = .init(tint: c, texture: .init(texture))
        } else {
            m.baseColor = .init(tint: c)
        }
        m.roughness = .init(floatLiteral: rough)
        m.metallic = .init(floatLiteral: metal)
        m.clearcoat = .init(floatLiteral: clear)
        return m
    }
    static func glow(_ c: UIColor, _ intensity: Float = 2) -> PhysicallyBasedMaterial {
        var m = pbr(c, rough: 0.4)
        m.emissiveColor = .init(color: c)
        m.emissiveIntensity = intensity
        return m
    }
    static let gold = pbr(UIColor(red: 0.88, green: 0.68, blue: 0.29, alpha: 1), rough: 0.18, metal: 1, clear: 0.4)
    static let snow = pbr(UIColor(red: 0.97, green: 0.98, blue: 1, alpha: 1), rough: 0.95)
    static let coal = pbr(UIColor(white: 0.07, alpha: 1), rough: 0.55)
    static let red = pbr(UIColor(red: 0.72, green: 0.06, blue: 0.16, alpha: 1), rough: 0.35, clear: 0.6)
    static let bark = pbr(UIColor(red: 0.29, green: 0.18, blue: 0.1, alpha: 1), rough: 0.95)

    static func texture(_ size: CGSize = CGSize(width: 256, height: 256), _ draw: (CGContext, CGSize) -> Void) -> TextureResource? {
        let img = UIGraphicsImageRenderer(size: size).image { ctx in draw(ctx.cgContext, size) }
        guard let cg = img.cgImage else { return nil }
        return try? TextureResource.generate(from: cg, options: .init(semantic: .color))
    }
    static func stripes(_ a: UIColor, _ b: UIColor, count: Int = 10) -> TextureResource? {
        texture(CGSize(width: 64, height: 512)) { c, s in
            a.setFill(); c.fill(CGRect(origin: .zero, size: s))
            b.setFill()
            let h = s.height / CGFloat(count)
            for i in -2..<(count + 2) {
                let y = CGFloat(i) * h
                c.beginPath()
                c.move(to: CGPoint(x: 0, y: y)); c.addLine(to: CGPoint(x: s.width, y: y + h * 0.8))
                c.addLine(to: CGPoint(x: s.width, y: y + h * 1.3)); c.addLine(to: CGPoint(x: 0, y: y + h * 0.5))
                c.fillPath()
            }
        }
    }
    static func wrappingPaper(_ base: UIColor, _ accent: UIColor, kind: Int) -> TextureResource? {
        texture { c, s in
            base.setFill(); c.fill(CGRect(origin: .zero, size: s))
            accent.setFill()
            switch kind {
            case 0:
                for i in -8..<16 {
                    c.saveGState(); c.translateBy(x: CGFloat(i) * 32, y: 0); c.rotate(by: 0.5)
                    c.fill(CGRect(x: 0, y: -60, width: 9, height: 500)); c.restoreGState()
                }
            case 1:
                for r in 0..<8 { for k in 0..<8 {
                    c.fillEllipse(in: CGRect(x: CGFloat(k * 32 + (r % 2) * 16 + 3), y: CGFloat(r * 32 + 3), width: 10, height: 10))
                } }
            default:
                for r in 0..<5 { for k in 0..<5 {
                    let cx = CGFloat(k * 52 + (r % 2) * 26 + 14), cy = CGFloat(r * 52 + 18)
                    c.beginPath()
                    for i in 0..<10 {
                        let a = CGFloat.pi / 2 + CGFloat(i) * .pi / 5, d: CGFloat = i % 2 == 0 ? 10 : 4
                        let p = CGPoint(x: cx + cos(a) * d, y: cy - sin(a) * d)
                        if i == 0 { c.move(to: p) } else { c.addLine(to: p) }
                    }
                    c.closePath(); c.fillPath()
                } }
            }
        }
    }
    static func knit(_ base: UIColor) -> TextureResource? {
        texture(CGSize(width: 128, height: 128)) { c, s in
            base.setFill(); c.fill(CGRect(origin: .zero, size: s))
            c.setStrokeColor(UIColor(white: 0, alpha: 0.18).cgColor); c.setLineWidth(3)
            for r in 0..<8 { for k in 0..<8 {
                let x = CGFloat(k * 16), y = CGFloat(r * 16)
                c.move(to: CGPoint(x: x + 2, y: y + 3)); c.addLine(to: CGPoint(x: x + 8, y: y + 13)); c.addLine(to: CGPoint(x: x + 14, y: y + 3))
            } }
            c.strokePath()
        }
    }
}

extension Entity {
    /// 给自己和所有子模型加上贴地阴影
    func enableShadows() {
        if self is ModelEntity { components.set(GroundingShadowComponent(castsShadow: true)) }
        for c in children { c.enableShadows() }
    }
}

@discardableResult
func part(_ mesh: MeshResource, _ mat: RealityKit.Material, _ p: SIMD3<Float> = .zero, _ parent: Entity? = nil) -> ModelEntity {
    let e = ModelEntity(mesh: mesh, materials: [mat])
    e.position = p
    parent?.addChild(e)
    return e
}
