import SceneKit
import UIKit

/// Night scattering and optional Ultra water share the scene's color and
/// depth. Bloom remains limited to HDR highlights in the scene.
enum ScreenSpaceWater {
    private static let roadMask = 4
    static let volumeMask = 8

    // A flat depth reference for Ultra refraction only. Unlike a color mask,
    // it lets the compositor reject objects between the eye and the road.
    static func referenceGrid() -> SCNNode {
        let grid = SCNNode()
        grid.categoryBitMask = roadMask
        let sheet = SCNPlane(width: 24, height: 1040)
        let flat = SCNMaterial()
        flat.lightingModel = .constant
        flat.diffuse.contents = UIColor.white
        sheet.firstMaterial = flat
        for index in -3...3 {
            let coordinate = Float(index * 150)
            for across in [false, true] {
                let road = SCNNode(geometry: sheet)
                // Clear the paint (0.091 m) but stay below the sidewalk lip.
                road.position = SCNVector3(across ? 0 : coordinate, 0.108, across ? coordinate : 0)
                road.eulerAngles = SCNVector3(-Float.pi / 2, 0, across ? Float.pi / 2 : 0)
                road.castsShadow = false
                road.categoryBitMask = roadMask
                grid.addChildNode(road)
            }
        }
        return grid
    }

    static func makeTechnique(night: Bool, refraction: Bool, bloom: Bool = true) -> SCNTechnique? {
        guard night || refraction else { return nil }
        func quad(_ shader: String, _ inputs: [String: String], _ target: String) -> [String: Any] {
            // SceneKit expects a program entry even with Metal functions.
            ["draw": "DRAW_QUAD", "program": shader,
             "metalVertexShader": "ndWaterQuad", "metalFragmentShader": shader,
             "depthStates": ["enableRead": false, "enableWrite": false],
             "inputs": inputs, "outputs": ["color": target]]
        }

        var passes: [String: Any] = [:]
        var targets: [String: Any] = [:]
        var sequence = ["scene"]
        passes["scene"] = [
            "draw": "DRAW_SCENE",
            "excludeCategoryMask": roadMask | volumeMask,
            "outputs": ["color": "sceneColor", "depth": "sceneDepth"],
            "colorStates": ["clear": true, "clearColor": "sceneBackground"]
        ] as [String: Any]
        // Preserve values above display white for the bright pass.
        targets["sceneColor"] = night ? ["type": "color", "format": "rgba16f"] : ["type": "color"]
        targets["sceneDepth"] = ["type": "depth", "format": "depth32f"]
        var inputs = ["colorSampler": "sceneColor"]
        var shader = "ndWaterRefraction"
        inputs["depthSampler"] = "sceneDepth"
        if refraction {
            targets["coverage"] = ["type": "color", "format": "r8"]
            targets["roadDepth"] = ["type": "depth", "format": "depth32f"]
            passes["reference"] = [
                "draw": "DRAW_SCENE",
                "includeCategoryMask": roadMask,
                "outputs": ["color": "coverage", "depth": "roadDepth"],
                "colorStates": ["clear": true, "clearColor": "0 0 0 0"]
            ] as [String: Any]
            sequence.append("reference")
            inputs["roadSampler"] = "roadDepth"
        }
        if night {
            let halfSize: [String: Any] = ["type": "color", "format": "rgba16f", "scaleFactor": 0.5]
            targets["slices"] = halfSize
            targets["air"] = halfSize
            targets["sliceDepth"] = ["type": "depth", "format": "depth32f", "scaleFactor": 0.5] as [String: Any]
            // Render only the light field here, never scene geometry. The
            // camera aspect matches the scene even after rotation or resize.
            passes["volume"] = [
                "draw": "DRAW_SCENE",
                "includeCategoryMask": volumeMask,
                "colorStates": ["clear": true, "clearColor": "0 0 0 0"],
                "outputs": ["color": "slices", "depth": "sliceDepth"]
            ] as [String: Any]
            passes["march"] = quad("ndAirMarch", ["depthSampler": "sceneDepth", "slices": "slices"], "air")
            sequence += ["volume", "march"]
            inputs["airSampler"] = "air"
            let small: [String: Any] = ["type": "color", "format": "rgba16f", "scaleFactor": 0.25]
            targets["bright"] = small
            targets["horizontal"] = small
            targets["bloom"] = small
            passes["extract"] = quad("ndBrightPass", ["colorSampler": "sceneColor"], "bright")
            passes["blurX"] = quad("ndBlurX", ["colorSampler": "bright"], "horizontal")
            passes["blurY"] = quad("ndBlurY", ["colorSampler": "horizontal"], "bloom")
            sequence += ["extract", "blurX", "blurY"]
            inputs["bloomSampler"] = "bloom"
            shader = refraction ? "ndNightWet" : "ndNightDry"
            if !bloom {
                // The simulator compares the same frame with bloom disabled.
                passes["extract"] = quad("ndBlack", [:], "bright")
            }
        }
        passes["composite"] = quad(shader, inputs, "COLOR")
        sequence.append("composite")
        return SCNTechnique(dictionary: ["passes": passes, "sequence": sequence, "targets": targets])
    }
}
