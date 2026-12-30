import Foundation
import SceneKit
import UIKit

/// Optional production-quality USDZ/SCN vehicle import. If no asset exists, the
/// built-in procedural car is retained, so the game always launches offline.
enum VehicleAssetLoader {
    private static func axleZ(_ suffix: String, in root: SCNNode) -> Float? {
        var z: Float?
        root.enumerateChildNodes { node, stop in
            guard node.name?.lowercased().hasSuffix(suffix) == true,
                  let shape = node.geometry else { return }
            let center = shape.boundingSphere.center
            z = node.convertPosition(center, to: root).z
            stop.pointee = true
        }
        return z
    }

    static func installIfAvailable(style: CarStyle,
                                   into parent: SCNNode,
                                   paint: SCNMaterial) -> VehicleArt.Assembly? {
        let name: String
        switch style {
        case .street: name = "StreetGT"
        case .sport: name = "ApexR"
        case .hyper: name = "VortexX"
        }
        let rootFolder = "Assets.scnassets/Vehicles"
        guard let url =
                Bundle.main.url(forResource: name, withExtension: "usdz", subdirectory: rootFolder)
                ?? Bundle.main.url(forResource: name, withExtension: "scn", subdirectory: rootFolder),
              let scene = try? SCNScene(url: url, options: nil) else {
            return nil
        }
        let modelRoot = SCNNode()
        modelRoot.name = "imported-vehicle"
        for child in scene.rootNode.childNodes {
            child.removeFromParentNode()
            modelRoot.addChildNode(child)
        }
        // USDZ exports may be Y-up or Z-up and may use X as their length.
        // Normalize the model's scale, height and primary heading to match
        // the simulator convention: front is local -Z, Y is vertical.
        let (bbMin, bbMax) = modelRoot.boundingBox
        let extentX = Double(bbMax.x - bbMin.x)
        let extentY = Double(bbMax.y - bbMin.y)
        let extentZ = Double(bbMax.z - bbMin.z)
        guard extentX.isFinite, extentY.isFinite, extentZ.isFinite,
              extentX > 0.2, extentY > 0.15, extentZ > 0.2 else {
            return nil
        }
        let sourceLength = max(extentX, extentZ)
        let normalizedScale = Float(max(0.20, min(6.0, 4.55 / sourceLength)))
        let offset = SCNNode()
        offset.name = "asset-center"
        offset.scale = SCNVector3(normalizedScale, normalizedScale, normalizedScale)
        offset.position = SCNVector3(
            -(bbMin.x + bbMax.x) * normalizedScale * 0.5,
            -bbMin.y * normalizedScale,
            -(bbMin.z + bbMax.z) * normalizedScale * 0.5
        )
        modelRoot.removeFromParentNode()
        offset.addChildNode(modelRoot)
        let orientation = SCNNode()
        orientation.name = "forward-is-minus-z"
        // Portrait-axis models should not appear sideways on the road.
        if extentX > extentZ * 1.25 {
            orientation.eulerAngles.y = .pi / 2
        }
        // The bundled USDZ meshes have their front axle at +Z. Flip only
        // the imported visual so the headlights lead and the exhaust trails.
        if extentZ >= extentX,
           let front = axleZ("wheel_fl", in: modelRoot),
           let rear = axleZ("wheel_rl", in: modelRoot), front > rear {
            offset.eulerAngles.y = .pi
            offset.position.x *= -1
            offset.position.z *= -1
        }
        orientation.addChildNode(offset)
        modelRoot.enumerateChildNodes { node, _ in
            guard let geometry = node.geometry else { return }
            let name = node.name?.lowercased() ?? ""
            if name == "paint" || name.hasPrefix("paint_") {
                geometry.materials = [paint]
                return
            }
            // The supplied wheel meshes have separate tire, rim, trim and
            // hubcap slots. Preserve those boundaries and all existing pivots.
            geometry.materials = geometry.materials.enumerated().map { index, original in
                let slot = original.name?.lowercased() ?? ""
                if name.hasSuffix("_body") || slot.contains("body_pbr") {
                    VehicleFinish.prepareBody(paint, original: original,
                                              transform: node.convertTransform(SCNMatrix4Identity, to: orientation),
                                              style: style)
                    return paint
                }
                if name.contains("window") || slot.contains("glass") {
                    return VehicleFinish.material(.glass)
                }
                if slot.contains("tire") || slot.contains("tyre") ||
                    (name.contains("wheel_") && index == 0 && slot.isEmpty) {
                    return VehicleFinish.material(.importedTire)
                }
                if name.contains("wheel_") || slot.contains("rim") || slot.contains("hubcap") {
                    let finish: VehicleFinish.Surface = slot.contains("trim") ? .trim : .steel
                    let material = VehicleFinish.material(finish, tint: original.diffuse.contents as? UIColor)
                    if slot.contains("rim") || slot.contains("hubcap") || slot.isEmpty {
                        material.name = "player-rim"
                    }
                    return material
                }
                return original
            }
        }

        // Author wheel pivots with these names in Blender and put geometry
        // beneath a direct child named "roll" to support wheel rotation.
        let names = ["wheel_fl", "wheel_fr", "wheel_rl", "wheel_rr"]
        let wheels = names.compactMap { modelRoot.childNode(withName: $0, recursively: true) }
        // If wheels are not properly rigged, render the model but leave wheel
        // steering disabled rather than modifying someone else's mesh.
        if style == .street && url.pathExtension == "usdz" {
            // Fit the recessed 396 x 85 mm rear plate on the bundled GT.
            let panel = SCNPlane(width: 0.398, height: 0.088)
            panel.cornerRadius = 0.008
            panel.firstMaterial = VehicleFinish.rearPlate()
            let plate = SCNNode(geometry: panel)
            plate.position = SCNVector3(0, 0.561, 2.154)
            plate.castsShadow = false
            orientation.addChildNode(plate)
        }
        parent.addChildNode(orientation)
        return VehicleArt.Assembly(wheels: wheels.count == 4 ? wheels : [], flames: [], brakeLights: [])
    }
}
