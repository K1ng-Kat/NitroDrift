import SceneKit
import UIKit

/// Shared building meshes, one foreground bridge and instanced street palms.
enum AuthoredCity {
    private static let folder = "Assets.scnassets/City"
    private static let glazing = SCNMaterial()
    private static let silver = SCNMaterial()
    private static let bridgeAccent = SCNMaterial()

    private static func image(_ name: String, _ ext: String) -> UIImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: folder) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    private static func prepareGlazing() {
        let color = image("facade-day", "jpg"), lit = image("facade-lit", "png")
        let normal = image("facade-normal", "png")
        let roughness = image("facade-roughness", "png")
        glazing.name = "glass"
        silver.name = "silverglass"
        for (index, mat) in [glazing, silver].enumerated() {
            mat.lightingModel = .physicallyBased
            mat.diffuse.contents = color
            mat.emission.contents = lit
            mat.normal.contents = normal
            mat.normal.intensity = 0.28
            mat.roughness.contents = roughness ?? (index == 0 ? 0.22 : 0.16)
            mat.metalness.contents = index == 0 ? 0.38 : 0.61
            mat.clearCoat.contents = index == 0 ? 0.42 : 0.58
            mat.clearCoatRoughness.contents = index == 0 ? 0.14 : 0.10
            for channel in [mat.diffuse, mat.emission, mat.normal, mat.roughness] {
                channel.wrapS = .repeat
                channel.wrapT = .repeat
                channel.mipFilter = .linear
                channel.maxAnisotropy = 4
            }
        }
        bridgeAccent.name = "bridge-accent"
        bridgeAccent.lightingModel = .physicallyBased
        bridgeAccent.diffuse.contents = UIColor(red: 0.03, green: 0.48, blue: 0.82, alpha: 1)
        bridgeAccent.emission.contents = UIColor(red: 0.03, green: 0.58, blue: 1, alpha: 1)
        bridgeAccent.emission.intensity = 1.25
        bridgeAccent.metalness.contents = 0.38
        bridgeAccent.roughness.contents = 0.22
    }

    static func setLighting(_ time: StreetTimeOfDay) {
        let intensity: CGFloat = time == .night ? 0.76 : time == .sunset ? 0.16 : 0.015
        for mat in [glazing, silver] { mat.emission.intensity = intensity }
        bridgeAccent.emission.intensity = time == .night ? 2.0 : time == .sunset ? 1.55 : 0.85
    }

    private static func applyFacadeVariation(to node: SCNNode, variant: Int) {
        let offsetX = Float(variant % 5) * 0.018
        let offsetY = Float((variant / 5) % 4) * 0.014
        let transform = SCNMatrix4MakeTranslation(offsetX, offsetY, 0)
        node.enumerateChildNodes { child, _ in
            guard let geometry = child.geometry else { return }
            geometry.materials = geometry.materials.map { source in
                let role = (source.name ?? "").lowercased()
                guard role.contains("glass") else { return source }
                let material = source.copy() as! SCNMaterial
                material.diffuse.contentsTransform = transform
                material.emission.contentsTransform = transform
                if variant.isMultiple(of: 3) {
                    material.multiply.contents = UIColor(red: 0.91, green: 0.97, blue: 1, alpha: 1)
                } else if variant % 3 == 1 {
                    material.multiply.contents = UIColor(red: 1, green: 0.94, blue: 0.82, alpha: 1)
                }
                return material
            }
        }
    }

    private static func installBridgeDetails(in scene: SCNScene) {
        let rail = SCNMaterial()
        rail.lightingModel = .physicallyBased
        rail.diffuse.contents = UIColor(red: 0.42, green: 0.49, blue: 0.55, alpha: 1)
        rail.metalness.contents = 0.82
        rail.roughness.contents = 0.27
        let water = SCNMaterial()
        water.lightingModel = .physicallyBased
        water.diffuse.contents = UIColor(red: 0.035, green: 0.19, blue: 0.28, alpha: 1)
        water.metalness.contents = 0.30
        water.roughness.contents = 0.12
        water.normal.contents = CityVisuals.rainNormalMap()
        water.normal.intensity = 0.10

        let details = SCNNode()
        details.name = "bridge-landscape-details"
        func addBox(width: CGFloat, height: CGFloat, length: CGFloat,
                    x: Float, y: Float, z: Float, material: SCNMaterial) {
            let mesh = SCNBox(width: width, height: height, length: length, chamferRadius: 0.035)
            mesh.firstMaterial = material
            let node = SCNNode(geometry: mesh)
            node.position = SCNVector3(x, y, z)
            node.castsShadow = false
            details.addChildNode(node)
        }
        // A low waterfront promenade gives the bridge a readable edge and
        // catches reflections in the chase camera without entering the lanes.
        for side: Float in [-1, 1] {
            addBox(width: 7.0, height: 0.07, length: 190,
                   x: side * 17.4, y: 0.02, z: -36.0, material: water)
            addBox(width: 0.12, height: 1.05, length: 190,
                   x: side * 13.55, y: 0.68, z: -36.0, material: rail)
            for z in stride(from: -126, through: 52, by: 12) {
                let post = SCNCylinder(radius: 0.07, height: 1.22)
                post.firstMaterial = rail
                let node = SCNNode(geometry: post)
                node.position = SCNVector3(side * 13.55, 0.61, Float(z))
                details.addChildNode(node)
                addBox(width: 0.16, height: 0.055, length: 0.16,
                       x: side * 13.55, y: 1.30, z: Float(z), material: bridgeAccent)
            }
        }
        // Side-mounted district blade. It stays outside the two approach
        // raycasts used by the route check while giving the bridge a landmark.
        let blade = SCNBox(width: 5.7, height: 1.25, length: 0.12, chamferRadius: 0.08)
        blade.firstMaterial = bridgeAccent
        let bladeNode = SCNNode(geometry: blade)
        bladeNode.position = SCNVector3(-8.5, 7.45, -111)
        details.addChildNode(bladeNode)
        let title = SCNText(string: "QUAYSIDE", extrusionDepth: 0.05)
        title.font = UIFont.systemFont(ofSize: 1.0, weight: .black)
        title.flatness = 0.12
        title.firstMaterial = bridgeAccent
        let lettering = SCNNode(geometry: title)
        lettering.position = SCNVector3(-10.55, 7.25, -111.10)
        lettering.scale = SCNVector3(0.16, 0.16, 0.16)
        details.addChildNode(lettering)
        scene.rootNode.addChildNode(details)
    }

    private static func load(_ name: String) -> SCNNode? {
        for ext in ["usdz", "scn", "dae"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: folder),
                  let asset = try? SCNScene(url: url, options: nil), !asset.rootNode.childNodes.isEmpty else { continue }
            asset.rootNode.enumerateChildNodes { node, _ in
                guard let mesh = node.geometry else { return }
                mesh.materials = mesh.materials.map { mat in
                    let role = (mat.name ?? node.name ?? "").lowercased()
                    if role.contains("silverglass") { return silver }
                    if role.contains("glass") { return glazing }
                    mat.lightingModel = .physicallyBased
                    if role.contains("steel") || role.contains("brass") {
                        mat.metalness.contents = 0.73; mat.roughness.contents = 0.34
                    } else if role.contains("water") {
                        mat.roughness.contents = 0.17; mat.metalness.contents = 0.34
                        mat.normal.contents = CityVisuals.rainNormalMap()
                        mat.normal.intensity = 0.13
                        mat.normal.wrapS = .repeat
                        mat.normal.wrapT = .repeat
                    } else if role.contains("lamps") {
                        mat.emission.contents = UIColor(red: 1, green: 0.75, blue: 0.43, alpha: 1)
                    } else {
                        mat.roughness.contents = 0.76
                        if role.contains("foliage") || role.contains("leaflit") { mat.isDoubleSided = true }
                    }
                    return mat
                }
            }
            return asset.rootNode
        }
        return nil
    }

    @discardableResult
    static func install(in scene: SCNScene) -> Bool {
        prepareGlazing()
        if let skyline = load("QuaysideSkyline") {
            for side in 0..<4 {
                let strip = SCNNode()
                strip.name = "waterfront-skyline"
                let edge: Float = side.isMultiple(of: 2) ? -567 : 567
                strip.position = side < 2 ? SCNVector3(0,0,edge) : SCNVector3(edge,0,0)
                strip.eulerAngles.y = side < 2 ? 0 : .pi/2
                strip.addChildNode(skyline.clone())
                scene.rootNode.addChildNode(strip)
            }
        }
        if let bridge = load("QuaysideBridge") {
            let span = bridge.clone()
            span.name = "quayside-bridge"
            scene.rootNode.addChildNode(span)
            installBridgeDetails(in: scene)
        }
        if let palm = load("QuaysidePalm") {
            for (i,z) in [-128,-106,-47,-22,21,53,91,123].enumerated() {
                for side in [-1,1] {
                    let tree = palm.clone()
                    tree.position = SCNVector3(Float(side)*17.1,0,Float(z+side*2))
                    tree.eulerAngles.y = Float(i*5+side)*0.78
                    scene.rootNode.addChildNode(tree)
                }
            }
        }
        let tiles = ["CityBlock","CityBlock0","CityBlock1","CityBlock2"].compactMap(load).filter {
            let b = $0.boundingBox
            return b.min.x >= -62 && b.max.x <= 62 && b.min.z >= -62 && b.max.z <= 62
        }
        guard !tiles.isEmpty else { return false }
        for xi in 0..<6 {
            for zi in 0..<6 {
                let tile = SCNNode()
                tile.name = "city-block-\(xi)-\(zi)"
                let block = tiles[(xi*7+zi)%tiles.count].clone()
                applyFacadeVariation(to: block, variant: xi * 6 + zi)
                tile.addChildNode(block)
                tile.position = SCNVector3(Float(xi*150-375),0,Float(zi*150-375))
                if (xi+zi).isMultiple(of: 2) { tile.eulerAngles.y = .pi }
                // Set the waterfront blocks back on the west side of the opening straight.
                if xi == 2 && (zi == 2 || zi == 3) {
                    tile.scale = SCNVector3(0.79, zi == 2 ? 0.68 : 0.84, 0.83)
                    tile.eulerAngles.y += .pi/2
                }
                scene.rootNode.addChildNode(tile)
            }
        }
        return true
    }
}
