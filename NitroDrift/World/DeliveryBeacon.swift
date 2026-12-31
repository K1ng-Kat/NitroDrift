import SceneKit
import UIKit

/// One reusable, non-colliding gate. Only the active stop gets geometry.
final class DeliveryBeacon {
    private var node: SCNNode?
    private var tint = -1
    private let material = SCNMaterial()
    private var pointer = SCNNode()

    private func install(in scene: SCNScene) -> SCNNode {
        let root = SCNNode()
        root.name = "delivery-marker"
        material.lightingModel = .constant
        material.writesToDepthBuffer = false
        material.blendMode = .add
        let ring = SCNTorus(ringRadius: 9.8, pipeRadius: 0.087)
        ring.ringSegmentCount = 48
        ring.pipeSegmentCount = 6
        ring.firstMaterial = material
        let floor = SCNNode(geometry: ring)
        floor.position.y = 0.12
        root.addChildNode(floor)
        let arm = SCNBox(width: 1.75, height: 0.38, length: 0.24, chamferRadius: 0.04)
        arm.firstMaterial = material
        for i: Float in [-1, 1] {
            let part = SCNNode(geometry: arm)
            part.position.x = 0.65 * i
            part.eulerAngles.z = 0.62 * i
            pointer.addChildNode(part)
        }
        let face = SCNBillboardConstraint()
        face.freeAxes = .Y
        pointer.constraints = [face]
        root.addChildNode(pointer)
        root.enumerateChildNodes { part, _ in
            part.castsShadow = false
            part.categoryBitMask = PlanarRoadReflection.mainViewOnly
            part.renderingOrder = 11
        }
        scene.rootNode.addChildNode(root)
        node = root
        return root
    }

    func update(_ session: GameSession, scene: SCNScene, x: Double, z: Double) {
        guard session.mode != .cup, let point = session.delivery?.stop.point ?? session.courseRace?.next, !session.photoMode,
            session.raceResult == nil, hypot(point.x - x, point.z - z) < 165
        else {
            if node?.isHidden == false { node?.isHidden = true }
            return
        }
        let root = node ?? install(in: scene)
        let nextTint = session.courseRace != nil ? 2 : (session.delivery?.pickup == true ? 1 : 0)
        if tint != nextTint {
            tint = nextTint
            let colors = [
                UIColor(red: 1, green: 0.4, blue: 0.08, alpha: 1),
                UIColor(red: 0.76, green: 1, blue: 0.32, alpha: 1),
                UIColor(red: 0.53, green: 0.32, blue: 1, alpha: 1)
            ]
            material.diffuse.contents = colors[tint]
            material.diffuse.intensity = 1.5
        }
        root.isHidden = false
        root.position = SCNVector3(Float(point.x), 0, Float(point.z))
        pointer.position.y = 4.0 + 0.22 * sin(Float(session.raceElapsed * 4))
    }
}
