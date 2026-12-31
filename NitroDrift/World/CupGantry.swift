import SceneKit
import UIKit

/// Only the next checkpoint needs a physical arch. The frame and displays
/// live across rounds, without adding a physics body or a new light source.
final class CupGantry {
    private var arch: Arch?
    private var lastCourse: CustomCourse?
    private var lastGate = -1

    func update(in scene: SCNScene, course: CustomCourse?, passed: Int,
                x: Double, z: Double, cameraMode: Int) {
        guard let course, course.ready, passed >= 0, passed < course.count else {
            if let arch, !arch.root.isHidden { arch.root.isHidden = true }
            return
        }
        if arch == nil {
            let built = Arch()
            scene.rootNode.addChildNode(built.root)
            arch = built
        }
        guard let arch else { return }
        if passed != lastGate || course != lastCourse {
            lastGate = passed
            lastCourse = course
            let index = passed % course.gates.count
            let before = CustomCourse.point(index == 0 ? CustomCourse.start : course.gates[index - 1])
            let gate = CustomCourse.point(course.gates[index])
            let dx = gate.x - before.x, dz = gate.z - before.z
            let length = hypot(dx, dz)
            guard length > 0 else { arch.root.isHidden = true; return }

            // The trigger is 15 m from the middle of the junction. Leave
            // another 7.5 m for the chase camera to clear the structure.
            arch.x = gate.x - dx / length * 22.5
            arch.z = gate.z - dz / length * 22.5
            arch.root.position = SCNVector3(Float(arch.x), 0, Float(arch.z))
            arch.root.eulerAngles.y = Float(atan2(-dx, -dz))
            let finish = passed + 1 == course.count
            let lap = index + 1 == course.gates.count
            let next = CustomCourse.point(course.gates[(index + 1) % course.gates.count])
            let turn = dx * (next.z - gate.z) - dz * (next.x - gate.x)
            let direction = turn < 0 ? 0 : turn > 0 ? 2 : 1
            arch.banner.firstMaterial = arch.displays[finish ? 6 : direction + (lap ? 3 : 0)]
            arch.checkers.isHidden = !lap
        }

        let u = arch.x - x, v = arch.z - z
        let distanceSquared = u * u + v * v
        let far = distanceSquared > 320 * 320
        if arch.root.isHidden != far { arch.root.isHidden = far }
        // The overhead view looks diagonally through the crossbar. Keep
        // the towers and painted line, cutting away just the span.
        let cut = cameraMode == 2 && distanceSquared < 26 * 26
        if arch.span.isHidden != cut { arch.span.isHidden = cut }
    }

    private final class Arch {
        var x = 0.0, z = 0.0
        let root = SCNNode()
        let span = SCNNode()
        let checkers: SCNNode
        let banner = SCNPlane(width: 25.8, height: 2.58)
        let displays: [SCNMaterial]

        init() {
            displays = (0...6).map { CupGantry.makeDisplay($0) }
            checkers = CupGantry.finishLine()
            root.name = "grand-prix-gantry"
            root.addChildNode(checkers)

            let shell = SCNMaterial()
            shell.diffuse.contents = UIColor(red: 0.15, green: 0.18, blue: 0.25, alpha: 1)
            shell.metalness.contents = 0.62
            SurfaceDetail.apply(to: shell, scale: 34, relief: 0.033, roughness: 0.36)
            let strip = SCNMaterial()
            strip.diffuse.contents = UIColor(white: 0.72, alpha: 1)
            strip.emission.contents = UIColor(red: 0.66, green: 0.91, blue: 1, alpha: 1)
            strip.emission.intensity = 2.2
            SurfaceDetail.apply(to: strip, scale: 110, relief: 0.009, roughness: 0.23)

            let uprights = SCNNode(), bridge = SCNNode()
            func part(_ group: SCNNode, _ material: SCNMaterial,
                      _ w: CGFloat, _ h: CGFloat, _ d: CGFloat,
                      _ x: Float, _ y: Float, _ z: Float, tilt: Float = 0) {
                let box = SCNBox(width: w, height: h, length: d, chamferRadius: 0)
                box.firstMaterial = material
                let node = SCNNode(geometry: box)
                node.position = SCNVector3(x, y, z)
                node.eulerAngles.z = tilt
                group.addChildNode(node)
            }

            // Inner edges stay outside both 12 m road half-widths, off
            // the signal arms, and in front of the block's shop windows.
            for sign: Float in [-1, 1] {
                let x = sign * 13.16
                part(uprights, shell, 1.94, 1.1, 2.3, x, 0.61, 0)
                part(uprights, shell, 1.46, 7.93, 1.53, x, 4.96, 0)
                part(uprights, strip, 1.92, 0.12, 2.34, x, 0.85, 0)
                for offset: Float in [-0.53, 0.53] {
                    part(uprights, strip, 0.12, 7.4, 0.09, x + offset, 5.0, 0.8)
                }
                for i in 0..<5 {
                    part(uprights, strip, 0.62, 0.23, 0.09, x, 2 + Float(i) * 0.83, 0.8,
                         tilt: -sign * 0.39)
                }
                part(bridge, shell, 0.65, 3.74, 0.91, sign * 11.49, 5.3, 0, tilt: sign * 0.79)
                part(bridge, strip, 0.12, 3.52, 0.08, sign * 11.49, 5.3, 0.48, tilt: sign * 0.79)
            }
            part(bridge, shell, 26.45, 2.94, 1.75, 0, 7.59, 0)
            for y: Float in [6.18, 9] {
                part(bridge, strip, 25.95, 0.09, 1.84, 0, y, 0)
            }
            // Shared material IDs let SceneKit batch the structural steel
            // and LED rails. No cloning, new text or tessellation on a lap.
            root.addChildNode(uprights.flattenedClone())
            span.addChildNode(bridge.flattenedClone())
            let board = SCNNode(geometry: banner)
            board.position = SCNVector3(0, 7.59, 0.94)
            span.addChildNode(board)
            root.addChildNode(span)
            root.enumerateChildNodes { child, _ in child.castsShadow = false }
        }
    }

    private static func makeDisplay(_ index: Int) -> SCNMaterial {
        let finish = index == 6
        let lap = !finish && index >= 3
        let accent = finish ? UIColor(red: 0.73, green: 1, blue: 0.25, alpha: 1)
            : lap ? UIColor(red: 0.07, green: 0.84, blue: 1, alpha: 1)
            : UIColor(red: 1, green: 0.68, blue: 0.09, alpha: 1)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        let size = CGSize(width: 1040, height: 104)
        let art = UIGraphicsImageRenderer(size: size, format: format).image { canvas in
            let cg = canvas.cgContext
            UIColor(red: 0.04, green: 0.06, blue: 0.12, alpha: 1).setFill()
            canvas.fill(CGRect(origin: .zero, size: size))

            let word = finish ? "FINISH" : lap ? "LAP LINE" : "GRAND PRIX"
            let title = NSAttributedString(string: word, attributes: [
                .font: UIFont.systemFont(ofSize: 80, weight: .black),
                .foregroundColor: finish ? accent : UIColor.white,
                .kern: 1
            ])
            let extent = title.size()
            cg.saveGState()
            cg.translateBy(x: 520, y: 51)
            cg.scaleBy(x: min(1, 468 / max(1, extent.width)), y: 1)
            cg.concatenate(CGAffineTransform(a: 1, b: 0, c: -0.19, d: 1, tx: 0, ty: 0))
            title.draw(at: CGPoint(x: -extent.width / 2, y: -extent.height / 2))
            cg.restoreGState()

            // Chevrons on both ends point the same way. Checkers fill the
            // wings on the final lap's last gate, where no turn follows.
            for side: CGFloat in [-1, 1] {
                let anchor = side < 0 ? CGFloat(0) : 1040
                let cols = finish ? 12 : 4
                for row in 0..<4 {
                    for col in 0..<cols where (row + col).isMultiple(of: 2) {
                        let edge = CGFloat(col) / CGFloat(cols)
                        UIColor(white: 0.96 - 0.56 * edge, alpha: 1).setFill()
                        let x = anchor - side * (CGFloat(col) + 0.5) * 26
                        canvas.fill(CGRect(x: x - 13, y: CGFloat(row * 26), width: 26, height: 26))
                    }
                }
                if finish { continue }
                let direction = index % 3
                for i in 0..<3 {
                    cg.saveGState()
                    cg.translateBy(x: 520 + side * 335 + CGFloat(i - 1) * 51, y: 52)
                    let angle: CGFloat = direction == 0 ? .pi : direction == 1 ? -.pi / 2 : 0
                    cg.rotate(by: angle)
                    cg.scaleBy(x: 0.9, y: 1)
                    if direction == 1 { cg.scaleBy(x: 1, y: 0.65) }
                    accent.setFill()
                    cg.move(to: CGPoint(x: -24, y: -36))
                    cg.addLine(to: CGPoint(x: 5, y: -36))
                    cg.addLine(to: CGPoint(x: 28, y: 0))
                    cg.addLine(to: CGPoint(x: 5, y: 36))
                    cg.addLine(to: CGPoint(x: -24, y: 36))
                    cg.addLine(to: CGPoint(x: -1, y: 0))
                    cg.fillPath()
                    cg.restoreGState()
                }
            }
        }
        let material = SCNMaterial()
        material.diffuse.contents = art
        material.diffuse.mipFilter = .linear
        material.emission.contents = art
        material.emission.mipFilter = .linear
        material.emission.intensity = 1.65
        SurfaceDetail.apply(to: material, scale: 82, relief: 0.015, roughness: 0.28)
        return material
    }

    private static func finishLine() -> SCNNode {
        // A single indexed strip with two finishes. A black/white UIImage
        // may become an unsupported single-channel sRGB texture on Metal.
        var vertices = [SCNVector3]()
        var coords = [CGPoint]()
        var indices = [[UInt16](), [UInt16]()]
        for row in 0...2 {
            for col in 0...28 {
                vertices.append(SCNVector3(Float(col - 14) * 0.85, Float(row - 1) * 0.85, 0))
                coords.append(CGPoint(x: CGFloat(col) / 28, y: CGFloat(row) / 2))
                if row == 2 || col == 28 { continue }
                let a = UInt16(row * 29 + col)
                indices[(row + col) % 2].append(contentsOf: [a, a + 1, a + 29, a + 29, a + 1, a + 30])
            }
        }
        let normals = Array(repeating: SCNVector3(0, 0, 1), count: vertices.count)
        let stripe = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices),
                                            SCNGeometrySource(normals: normals),
                                            SCNGeometrySource(textureCoordinates: coords)],
                                 elements: indices.map { SCNGeometryElement(indices: $0, primitiveType: .triangles) })
        stripe.materials = [UIColor(red: 0.05, green: 0.08, blue: 0.12, alpha: 1),
                            UIColor(red: 0.88, green: 0.94, blue: 1, alpha: 1)].map { color in
            let paint = SCNMaterial()
            paint.diffuse.contents = color
            paint.emission.contents = color
            paint.emission.intensity = 0.31
            SurfaceDetail.apply(to: paint, scale: 28, relief: 0.075, roughness: 0.6)
            return paint
        }
        let node = SCNNode(geometry: stripe)
        node.position.y = 0.092
        node.eulerAngles.x = -.pi / 2
        node.categoryBitMask = PlanarRoadReflection.mainViewOnly
        return node
    }
}
