import SceneKit
import UIKit

/// Optional Ultra refraction. Use the nearest visible surface to mask the
/// road so cars and curbs in front of the water stay undistorted.
enum ScreenSpaceWater {
    private static let roadMask = 4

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

    static func makeTechnique(debug: Bool = false) -> SCNTechnique? {
        let scenePass: [String: Any] = [
            "draw": "DRAW_SCENE",
            "excludeCategoryMask": roadMask,
            "outputs": ["color": "sceneColor", "depth": "sceneDepth"],
            "colorStates": [
                "clear": true,
                "clearColor": "sceneBackground"
            ]
        ]
        let reference: [String: Any] = [
            "draw": "DRAW_SCENE",
            "includeCategoryMask": roadMask,
            "outputs": ["color": "coverage", "depth": "roadDepth"],
            "colorStates": ["clear": true, "clearColor": "0 0 0 0"]
        ]
        let composite: [String: Any] = [
            "draw": "DRAW_QUAD",
            // SceneKit expects a program entry even with Metal functions.
            "program": "water_composite",
            "metalVertexShader": "ndWaterQuad",
            "metalFragmentShader": debug ? "ndMaskOnly" : "ndWaterRefraction",
            "inputs": [
                "colorSampler": "sceneColor",
                "depthSampler": "sceneDepth",
                "roadSampler": "roadDepth"
            ],
            "outputs": ["color": "COLOR"]
        ]
        return SCNTechnique(dictionary: [
            "passes": [
                "scene": scenePass,
                "reference": reference,
                "composite": composite
            ],
            "sequence": ["scene", "reference", "composite"],
            "targets": [
                "sceneColor": ["type": "color"],
                "sceneDepth": ["type": "depth", "format": "depth32f"],
                "coverage": ["type": "color", "format": "r8"],
                "roadDepth": ["type": "depth", "format": "depth32f"]
            ]
        ])
    }
}
