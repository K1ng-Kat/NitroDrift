import SceneKit
import Foundation

/// Optional Ultra refraction. Use the nearest visible surface to mask the
/// road so cars and curbs in front of the water stay undistorted.
enum ScreenSpaceWater {
    static func makeTechnique(debug: Bool = false) -> SCNTechnique? {
        let scenePass: [String: Any] = [
            "draw": "DRAW_SCENE",
            "outputs": ["color": "sceneColor", "depth": "sceneDepth"],
            "colorStates": [
                "clear": true,
                "clearColor": "sceneBackground"
            ]
        ]
        let composite: [String: Any] = [
            "draw": "DRAW_QUAD",
            // SceneKit expects a program entry even with Metal functions.
            "program": "water_composite",
            "metalVertexShader": "ndWaterQuad",
            "metalFragmentShader": debug ? "ndMaskOnly" : "ndWaterRefraction",
            "inputs": [
                "colorSampler": "sceneColor",
                "depthSampler": "sceneDepth"
            ],
            "outputs": ["color": "COLOR"]
        ]
        return SCNTechnique(dictionary: [
            "passes": [
                "scene": scenePass,
                "composite": composite
            ],
            "sequence": ["scene", "composite"],
            "targets": [
                "sceneColor": ["type": "color"],
                "sceneDepth": ["type": "depth", "format": "depth32f"]
            ]
        ])
    }
}
