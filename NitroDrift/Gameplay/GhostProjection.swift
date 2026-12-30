import SceneKit
import UIKit

/// A visual guide only. Copy the player's geometry references and relative
/// poses once on replay, without cloning lights, physics or spray emitters.
final class GhostProjection {
    private let run = PersonalGhost()
    private var car: SCNNode?
    private var badge: SCNNode?

    func reset(_ session: GameSession) {
        car?.removeFromParentNode()
        car = nil
        badge = nil
        run.reset(session)
    }

    func hide() {
        if car?.isHidden == false { car?.isHidden = true }
    }

    func advance(_ session: GameSession, source: SCNNode, scene: SCNScene, x: Double, z: Double, heading: Double) {
        guard let pose = run.advance(session, x: x, z: z, heading: heading) else {
            hide()
            return
        }
        let ghost: SCNNode
        if let car {
            ghost = car
        } else {
            ghost = Self.project(source)
            let tag = Self.makeBadge()
            ghost.addChildNode(tag)
            scene.rootNode.addChildNode(ghost)
            car = ghost
            badge = tag
        }

        let dx = pose.x - Float(x), dz = pose.y - Float(z)
        let distance = hypot(dx, dz)
        let forward = dx * sin(Float(heading)) - dz * cos(Float(heading))
        // Fade out at the starting line and when the player passes the ghost.
        // Never let the chase camera drive through the hologram from behind.
        let clearance = session.cameraMode == 2 ? distance : min(distance, forward + 4)
        let fade = min(1, (clearance - 3) / 3, (125 - distance) / 28)
        if fade <= 0 {
            ghost.isHidden = true
            return
        }
        ghost.position = SCNVector3(pose.x, 0.035, pose.y)
        ghost.eulerAngles.y = -pose.z
        ghost.opacity = CGFloat(fade)
        ghost.isHidden = false

        // Keep the label legible as the ghost pulls away.
        let scale = min(4, max(1, (distance + 6.5) / 16))
        badge?.scale = SCNVector3(scale, scale, scale)
        badge?.position.y = 1.84 + 0.6 * scale
    }

    private static func project(_ source: SCNNode) -> SCNNode {
        let projection = SCNMaterial()
        projection.lightingModel = .constant
        projection.writesToDepthBuffer = false
        // Avoid accumulating light through overlapping windows, wheels and
        // panels. The old additive pass blew out the ghost under neon.
        projection.transparencyMode = .singleLayer
        projection.transparency = 0.68
        projection.blendMode = .alpha
        projection.shaderModifiers = [.surface: """
        #pragma body
        float ndFacing = abs(dot(normalize(_surface.normal), normalize(_surface.position.xyz)));
        float ndRim = pow(1.0 - saturate(ndFacing), 2.0);
        float ndHeight = (scn_frame.inverseViewTransform * float4(_surface.position.xyz, 1.0)).y;
        float ndBars = 0.5 + 0.5 * cos(ndHeight * 54.0);
        float ndBand = mix(ndBars * ndBars, 0.375, smoothstep(0.02, 0.08, fwidth(ndHeight)));
        _surface.diffuse.rgb = float3(0.003, 0.42, 0.76) * (0.21 + 1.05 * ndBand)
                             + float3(0.13, 1.06, 1.3) * ndRim;
        """]
        let ghost = SCNNode()
        ghost.name = "personal-best-ghost"
        let shell = SCNNode()
        shell.scale = source.scale
        ghost.addChildNode(shell)
        source.enumerateChildNodes { child, _ in
            guard !child.isHidden, let mesh = child.geometry?.copy() as? SCNGeometry else { return }
            mesh.materials = [projection]
            let part = SCNNode(geometry: mesh)
            part.transform = child.convertTransform(SCNMatrix4Identity, to: source)
            part.categoryBitMask = PlanarRoadReflection.mainViewOnly
            part.castsShadow = false
            shell.addChildNode(part)
        }
        return ghost
    }

    private static func makeBadge() -> SCNNode {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 256, height: 108)
        let ink = UIColor(red: 0.02, green: 0.09, blue: 0.15, alpha: 1)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor(red: 0.19, green: 0.93, blue: 1, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 256, height: 80), cornerRadius: 22).fill()
            let tip = UIBezierPath()
            tip.move(to: CGPoint(x: 100, y: 79))
            tip.addLine(to: CGPoint(x: 156, y: 79))
            tip.addLine(to: CGPoint(x: 128, y: 108))
            tip.close()
            tip.fill()
            let label = NSAttributedString(string: "BEST", attributes: [
                .foregroundColor: ink, .font: UIFont.systemFont(ofSize: 62, weight: .black), .kern: 4
            ])
            let bounds = label.size()
            label.draw(at: CGPoint(x: (256 - bounds.width) / 2, y: (80 - bounds.height) / 2))
        }
        let plate = SCNPlane(width: 1.64, height: 0.69)
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = image
        material.writesToDepthBuffer = false
        plate.firstMaterial = material
        let tag = SCNNode(geometry: plate)
        tag.constraints = [SCNBillboardConstraint()]
        tag.castsShadow = false
        tag.categoryBitMask = PlanarRoadReflection.mainViewOnly
        return tag
    }
}
