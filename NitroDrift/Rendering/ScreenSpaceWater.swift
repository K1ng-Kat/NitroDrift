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

    static func makeTechnique(night: Bool, refraction: Bool, bloom: Bool = true,
                              recording: Bool = false) -> SCNTechnique? {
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
            "excludeCategoryMask": roadMask | volumeMask | FilmShutter.transformMask,
            "outputs": ["color": "sceneColor", "depth": "sceneDepth"],
            "colorStates": ["clear": true, "clearColor": "sceneBackground"]
        ] as [String: Any]
        // No display mapping until the final film pass.
        let hdr = ["type": "color", "format": "rgba16f"]
        let depth = ["type": "depth", "format": "depth32f"]
        let halfSize: [String: Any] = ["type": "color", "format": "rgba16f", "scaleFactor": 0.5]
        let halfDepth: [String: Any] = ["type": "depth", "format": "depth32f", "scaleFactor": 0.5]
        targets["sceneColor"] = hdr
        targets["sceneDepth"] = depth

        // The separate depth is the actual silhouette, including steering,
        // wheel motion, camera changes and all three body styles.
        targets["playerColor"] = ["type": "color", "format": "r8"]
        targets["playerDepth"] = depth
        passes["player"] = [
            "draw": "DRAW_SCENE", "includeCategoryMask": FilmShutter.playerMask,
            "outputs": ["color": "playerColor", "depth": "playerDepth"],
            "colorStates": ["clear": true, "clearColor": "0 0 0 0"]
        ] as [String: Any]
        targets["pose"] = ["type": "color", "format": "rgba16f", "scaleFactor": 0.03125] as [String: Any]
        targets["poseDepth"] = ["type": "depth", "format": "depth32f", "scaleFactor": 0.03125] as [String: Any]
        passes["pose"] = [
            "draw": "DRAW_SCENE", "includeCategoryMask": FilmShutter.transformMask,
            "outputs": ["color": "pose", "depth": "poseDepth"],
            "colorStates": ["clear": true, "clearColor": "0 0 0 0"]
        ] as [String: Any]
        targets["velocity"] = hdr
        passes["velocity"] = quad("ndVelocity", ["depthSampler": "sceneDepth",
            "playerSampler": "playerDepth", "poseSampler": "pose"], "velocity")
        sequence += ["player", "pose", "velocity"]

        var color = "sceneColor"
        if recording {
            // Re-render the streets at two earlier points on the same
            // shutter interval. Share the reflection, sky and light grids.
            targets["shutterDepth"] = halfDepth
            for name in FilmShutter.sampleNames {
                targets[name] = halfSize
                passes[name] = [
                    "draw": "DRAW_SCENE", "pointOfView": name,
                    "excludeCategoryMask": roadMask | volumeMask | FilmShutter.transformMask | FilmShutter.playerMask,
                    "outputs": ["color": name, "depth": "shutterDepth"],
                    "depthStates": ["clear": true],
                    "colorStates": ["clear": true, "clearColor": "sceneBackground"]
                ] as [String: Any]
                sequence.append(name)
            }
            targets["exposure"] = hdr
            passes["expose"] = quad("ndExpose", ["colorSampler": color,
                "earlySampler": FilmShutter.sampleNames[0], "midSampler": FilmShutter.sampleNames[1],
                "velocitySampler": "velocity"], "exposure")
            sequence.append("expose")
            color = "exposure"
        }
        var inputs = ["colorSampler": color, "depthSampler": "sceneDepth"]
        var shader = "ndWaterRefraction"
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
            targets["slices"] = halfSize
            targets["air"] = halfSize
            targets["sliceDepth"] = halfDepth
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
            inputs["bloomSampler"] = "bloom"
            shader = refraction ? "ndNightWet" : "ndNightDry"
        }
        let small: [String: Any] = ["type": "color", "format": "rgba16f", "scaleFactor": 0.25]
        targets["bright"] = small
        targets["streakCore"] = small
        targets["streak"] = small
        passes["extract"] = bloom ? quad("ndBrightPass", ["colorSampler": color], "bright")
                                  : quad("ndBlack", [:], "bright")
        // Use the unblurred high-threshold highlights. No vertical taps.
        passes["streakCore"] = quad("ndStreakCore", ["colorSampler": "bright"], "streakCore")
        passes["streak"] = quad("ndLightStreak", ["colorSampler": "streakCore"], "streak")
        sequence += ["extract", "streakCore", "streak"]
        if night {
            targets["horizontal"] = small
            targets["bloom"] = small
            passes["blurX"] = quad("ndBlurX", ["colorSampler": "bright"], "horizontal")
            passes["blurY"] = quad("ndBlurY", ["colorSampler": "horizontal"], "bloom")
            sequence += ["blurX", "blurY"]
        }
        if night || refraction {
            targets["composited"] = hdr
            passes["composite"] = quad(shader, inputs, "composited")
            sequence.append("composite")
            color = "composited"
        }
        passes["film"] = quad(recording ? "ndFilmCapture" : "ndFilmLive",
                              ["colorSampler": color, "velocitySampler": "velocity",
                               "streakSampler": "streak"], "COLOR")
        sequence.append("film")
        return SCNTechnique(dictionary: ["passes": passes, "sequence": sequence, "targets": targets])
    }
}
