import SceneKit
import Foundation

/// Optional Ultra refraction. Use the nearest visible surface to mask the
/// road so cars and curbs in front of the water stay undistorted.
enum ScreenSpaceWater {
    static func makeTechnique(debug: Int = 0) -> SCNTechnique? {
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
            "metalFragmentShader": debug == 1 ? "ndMaskOnly" : debug == 2 ? "ndDepthRanges" : "ndWaterRefraction",
            "inputs": [
                "colorSampler": "sceneColor",
                "depthSampler": "sceneDepth"
            ],
            "outputs": ["color": "COLOR"]
        ]
        if debug == 3 {
            let mask: [String: Any] = [
                "draw": "DRAW_SCENE", "excludeCategoryMask": 8, "program":"road_mask",
                "metalVertexShader":"ndVisibleSurface", "metalFragmentShader":"ndMaskFragment",
                "outputs": ["color": "maskTex", "depth":"maskZ"],
                "colorStates": ["clear":true,"clearColor":"0 0 0 0"],
                "depthStates": ["clear":true,"enableWrite":true,"enableRead":true]
            ]
            var combine = composite
            combine["metalFragmentShader"] = "ndMaskShow"
            combine["inputs"] = ["colorSampler": "sceneColor","maskSampler":"maskTex"]
            return SCNTechnique(dictionary: [
                "passes":["scene":scenePass, "mask":mask, "composite":combine],
                "sequence":["scene","mask","composite"],
                "targets":["sceneColor":["type":"color"],"sceneDepth":["type":"depth"],
                           "maskTex":["type":"color"],"maskZ":["type":"depth"]]
            ])
        }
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
