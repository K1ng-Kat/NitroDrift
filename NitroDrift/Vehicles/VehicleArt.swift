import SceneKit
import UIKit
import simd

/// Stylized but dimensionally plausible sports coupe made from beveled panels,
/// sloped glass, lights, wheels, vents and interior details; no external assets.
enum VehicleArt {
    struct Assembly {
        let wheels: [SCNNode]
        let flames: [SCNNode]
        let brakeLights: [SCNMaterial]
    }

    static func install(into car: SCNNode, paint: SCNMaterial) -> Assembly {
        let black = VehicleFinish.material(.trim)
        let carbon = VehicleFinish.material(.carbon)
        let glass = VehicleFinish.material(.glass)
        let steel = VehicleFinish.material(.steel)
        let rim = VehicleFinish.material(.steel)
        rim.name = "player-rim"
        let rubber = VehicleFinish.material(.tire)
        let headlamp = emissive(UIColor(red: 0.80, green: 0.94, blue: 1, alpha: 1), strength: 1.4)
        headlamp.name = "fallback-headlights"
        let tailLamp = emissive(UIColor(red: 1, green: 0.06, blue: 0.09, alpha: 1), strength: 1.5)
        let orange = emissive(UIColor(red: 1.0, green: 0.28, blue: 0.04, alpha: 1), strength: 1.3)

        func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, at x: Float, _ y: Float, _ z: Float,
                 material: SCNMaterial, bevel: CGFloat = 0.02, parent: SCNNode? = nil) -> SCNNode {
            let g = SCNBox(width: w, height: h, length: l, chamferRadius: bevel)
            g.firstMaterial = material
            let n = SCNNode(geometry: g)
            n.position = SCNVector3(x,y,z)
            (parent ?? car).addChildNode(n)
            return n
        }

        // Chassis and coupe body; forward is local negative Z.
        box(2.10, 0.15, 4.75, at: 0, 0.49, 0, material: black, bevel: 0.10)
        car.addChildNode(SculptedCarShell.make(paint: paint))
        box(1.91, 0.11, 2.07, at: 0, 1.73, 0.08, material: carbon, bevel: 0.07)

        // Side and windshield areas: genuinely angled polygons instead of a
        // rectangular aquarium-like roof.
        let cabinVerts: [SCNVector3] = [
            SCNVector3(-0.97,1.16,-1.21), SCNVector3(0.97,1.16,-1.21),
            SCNVector3(-0.82,1.74,-0.64), SCNVector3(0.82,1.74,-0.64),
            SCNVector3(-0.85,1.74,0.83), SCNVector3(0.85,1.74,0.83),
            SCNVector3(-0.99,1.16,1.36), SCNVector3(0.99,1.16,1.36)
        ]
        let cabinFaces: [Int32] = [
            0,1,3, 0,3,2, // front screen
            2,3,5, 2,5,4, // roof
            4,5,7, 4,7,6, // rear glass
            0,2,4, 0,4,6, // left glass
            1,7,5, 1,5,3  // right glass
        ]
        let shell = SCNNode(geometry: polygons(cabinVerts, indices: cabinFaces, material: glass))
        car.addChildNode(shell)

        // A-pillars, roof line and two door seams.
        for side: Float in [-1,1] {
            let x = side * 0.90
            box(0.085, 0.07, 1.63, at: side * 0.85, 1.73, 0.08, material: black)
            box(0.08, 0.64, 0.08, at: x, 1.42, -0.64, material: black)
            box(0.045, 0.60, 0.10, at: x, 1.42, 0.84, material: black)
            box(0.08, 0.12, 0.35, at: side * 1.12, 1.18, -0.55, material: black, bevel: 0.03)
            box(0.045, 0.07, 0.28, at: side * 1.11, 1.10, 0.40, material: steel)
            // Side skirt, air intake, wheel arch trim.
            box(0.13, 0.14, 2.30, at: side * 1.09, 0.57, 0.01, material: carbon)
            box(0.04, 0.17, 0.54, at: side * 1.117, 0.80, 1.26, material: black)
        }

        // Low black grille/air intakes, diffuser and split headlight housings.
        box(1.22, 0.19, 0.06, at: 0, 0.66, -2.29, material: black)
        for side: Float in [-1,1] {
            box(0.48, 0.18, 0.07, at: side * 0.82, 0.67, -2.30, material: black)
            box(0.61, 0.08, 0.07, at: side * 0.76, 1.06, -2.30, material: headlamp)
            box(0.49, 0.11, 0.06, at: side * 0.80, 0.97, 2.25, material: tailLamp)
            box(0.58, 0.06, 0.07, at: side * 0.78, 0.88, 2.27, material: black)
        }
        box(1.92, 0.07, 0.09, at: 0, 0.98, 2.28, material: tailLamp)
        box(1.65, 0.10, 0.23, at: 0, 0.54, -2.31, material: carbon)
        box(1.65, 0.11, 0.24, at: 0, 0.53, 2.30, material: carbon)

        // Slim trunk wing and two supports.
        for side: Float in [-1,1] {
            box(0.12, 0.40, 0.11, at: side * 0.75, 1.30, 1.81, material: black)
        }
        box(2.32, 0.10, 0.46, at: 0, 1.53, 1.86, material: carbon, bevel: 0.04)

        var wheels: [SCNNode] = []
        for z: Float in [-1.47,1.51] {
            for side: Float in [-1,1] {
                let pivot = SCNNode()
                pivot.position = SCNVector3(side * 1.14, 0.49, z)
                let rolling = SCNNode()
                rolling.name = "roll"
                pivot.addChildNode(rolling)
                let tire = SCNNode(geometry: SCNCylinder(radius: 0.49, height: 0.33))
                tire.name = "tire"
                tire.eulerAngles.z = .pi / 2
                tire.geometry?.firstMaterial = rubber
                rolling.addChildNode(tire)

                let hub = SCNNode(geometry: SCNCylinder(radius: 0.30, height: 0.35))
                hub.eulerAngles.z = .pi / 2
                hub.geometry?.firstMaterial = rim
                rolling.addChildNode(hub)
                for spoke in 0..<6 {
                    let spokeNode = box(0.07, 0.41, 0.045, at: side * 0.188, 0, 0,
                                        material: black, bevel: 0.012, parent: rolling)
                    spokeNode.eulerAngles.x = Float(spoke) * .pi / 3
                }
                car.addChildNode(pivot)
                wheels.append(pivot)
            }
        }

        var flames: [SCNNode] = []
        for side: Float in [-1,1] {
            let pipe = SCNNode(geometry: SCNTorus(ringRadius: 0.135, pipeRadius: 0.035))
            pipe.position = SCNVector3(side * 0.54, 0.65, 2.42)
            pipe.geometry?.firstMaterial = steel
            car.addChildNode(pipe)

            let flame = SCNNode(geometry: SCNCone(topRadius: 0.02, bottomRadius: 0.15, height: 1.35))
            flame.position = SCNVector3(side * 0.54, 0.66, 2.87)
            flame.eulerAngles.x = .pi / 2
            flame.geometry?.firstMaterial = orange
            flame.isHidden = true
            car.addChildNode(flame)
            flames.append(flame)
        }

        let headlight = SCNLight()
        headlight.type = .spot
        headlight.intensity = 900
        headlight.spotInnerAngle = 18
        headlight.spotOuterAngle = 48
        headlight.attenuationStartDistance = 1
        headlight.attenuationEndDistance = 45
        headlight.color = UIColor(red: 0.7, green: 0.86, blue: 1, alpha: 1)
        let lamp = SCNNode()
        lamp.light = headlight
        lamp.position = SCNVector3(0, 1.05, -2.26)
        // SceneKit spotlights project down local -Z: the vehicle front is -Z.
        car.addChildNode(lamp)

        return Assembly(wheels: wheels, flames: flames, brakeLights: [tailLamp])
    }

    private static func emissive(_ color: UIColor, strength: CGFloat) -> SCNMaterial {
        let m = VehicleFinish.material(.lens, tint: color)
        m.emission.contents = color
        m.emission.intensity = strength
        return m
    }

    private static func polygons(_ vertices: [SCNVector3], indices: [Int32],
                                 material: SCNMaterial) -> SCNGeometry {
        // Split the shading normals at each pane without changing its outline.
        var points: [SCNVector3] = []
        var normals: [SCNVector3] = []
        for i in stride(from: 0, to: indices.count, by: 3) {
            let a = vertices[Int(indices[i])]
            let b = vertices[Int(indices[i + 1])]
            let c = vertices[Int(indices[i + 2])]
            let ab = SIMD3<Float>(b.x - a.x, b.y - a.y, b.z - a.z)
            let ac = SIMD3<Float>(c.x - a.x, c.y - a.y, c.z - a.z)
            let normal = simd_normalize(simd_cross(ac, ab))
            points.append(contentsOf: [a, c, b])
            normals.append(contentsOf: Array(repeating: SCNVector3(normal.x, normal.y, normal.z), count: 3))
        }
        let element = SCNGeometryElement(indices: (0..<points.count).map { Int32($0) }, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: points),
                                             SCNGeometrySource(normals: normals)], elements: [element])
        geometry.firstMaterial = material
        return geometry
    }
}
