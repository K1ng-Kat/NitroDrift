import Foundation
import SceneKit
import UIKit

/// Both contact patches share a single two-quad mesh and are recycled together.
final class TireTrails {
    private static let capacity = 90
    private let pool: [SCNNode]
    private var expires = [Double](repeating: 0, count: TireTrails.capacity)
    private var next = 0
    private var active = 0
    private var elapsed = 0.0
    private var travelled = 0.0

    init(scene: SCNScene) {
        let rubber = SCNMaterial()
        rubber.diffuse.contents = UIColor(red: 0.012, green: 0.014, blue: 0.018, alpha: 0.52)
        SurfaceDetail.apply(to: rubber, scale: 70, relief: 0.055, roughness: 0.89)
        rubber.writesToDepthBuffer = false
        var vertices: [SCNVector3] = []
        for side: Float in [-0.86, 0.86] {
            vertices.append(SCNVector3(side - 0.105, 0, -0.4))
            vertices.append(SCNVector3(side - 0.105, 0, 0.4))
            vertices.append(SCNVector3(side + 0.105, 0, 0.4))
            vertices.append(SCNVector3(side + 0.105, 0, -0.4))
        }
        let normals = [SCNVector3](repeating: SCNVector3(0, 1, 0), count: vertices.count)
        let indices: [UInt16] = [0, 1, 2, 0, 2, 3, 4, 5, 6, 4, 6, 7]
        let pair = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)],
                               elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        pair.firstMaterial = rubber
        pair.levelsOfDetail = [SCNLevelOfDetail(geometry: nil, worldSpaceDistance: 55)]
        pool = (0..<Self.capacity).map { _ in
            let node = SCNNode(geometry: pair)
            node.isHidden = true
            node.categoryBitMask = PlanarRoadReflection.mainViewOnly
            node.castsShadow = false
            scene.rootNode.addChildNode(node)
            return node
        }
    }

    func reset() {
        travelled = 0
        // Existing marks stay until expiry or reuse.
    }

    func update(dt: Double, x: Double, z: Double, heading: Double,
                speed: Double, slip: Double, yaw: Double) {
        elapsed += dt
        // Expire in insertion order, avoiding a scan of the entire pool.
        while active > 0 {
            let first = (next + pool.count - active) % pool.count
            guard expires[first] <= elapsed else { break }
            pool[first].isHidden = true
            active -= 1
        }
        let intensity = abs(slip) + abs(yaw) * 0.13
        guard speed > 9, intensity > 0.085 else {
            travelled = 0
            return
        }
        travelled += speed * dt
        guard travelled > 0.78 else { return }
        travelled = 0
        let node = pool[next]
        node.position = SCNVector3(Float(x - sin(heading) * 1.48), 0.095, Float(z + cos(heading) * 1.48))
        node.eulerAngles.y = Float(-heading)
        node.opacity = CGFloat(min(0.72, max(0.18, intensity * 1.7)))
        node.isHidden = false
        expires[next] = elapsed + 8
        active = min(active + 1, pool.count)
        next = (next + 1) % pool.count
    }
}
