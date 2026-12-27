import SceneKit
import UIKit

/// Rain particles and the optional Ultra screen-space refraction mask.
/// The surface itself is shaded on the actual road and lane meshes.
final class StreetWeather {
    private let rainRoot = SCNNode()
    private let rain = SCNParticleSystem()
    private let refractionMask: SCNNode
    private var isWet = false
    private var ultra = false

    init(scene: SCNScene) {
        let emitter = SCNBox(width: 40, height: 1.0, length: 45, chamferRadius: 0)
        rain.emitterShape = emitter
        rain.birthLocation = .volume
        rain.birthDirection = .constant
        rain.emittingDirection = SCNVector3(-0.11, -1, 0.025)
        rain.birthRate = 440
        rain.particleLifeSpan = 0.91
        rain.particleVelocity = 26
        rain.particleVelocityVariation = 5
        rain.particleSize = 0.025
        rain.particleColor = UIColor(red: 0.71, green: 0.79, blue: 0.99, alpha: 0.48)
        rain.blendMode = .alpha
        rain.isLightingEnabled = false
        rain.spreadingAngle = 3
        rain.loops = true
        rain.warmupDuration = 0.5
        rainRoot.addParticleSystem(rain)
        rainRoot.isHidden = true
        rainRoot.categoryBitMask = 2 // Never render rain into the mirror pass.
        scene.rootNode.addChildNode(rainRoot)

        // Real geometry mask for the Metal refraction pass. A mask is needed
        // because screen pixels without water must remain completely unchanged.
        let whiteMask = SCNMaterial()
        whiteMask.diffuse.contents = UIColor.white
        whiteMask.lightingModel = .constant
        whiteMask.writesToDepthBuffer = true
        whiteMask.isDoubleSided = true
        let sheet = SCNNode(geometry: SCNPlane(width: 21.2, height: 66))
        sheet.geometry?.firstMaterial = whiteMask
        sheet.position = SCNVector3(0, 0.12, 0)
        sheet.eulerAngles.x = -.pi / 2
        sheet.categoryBitMask = ScreenSpaceWater.waterMaskCategory
        sheet.castsShadow = false
        sheet.isHidden = true
        scene.rootNode.addChildNode(sheet)
        refractionMask = sheet
    }

    func configure(wet: Bool, quality: GraphicsQuality) {
        isWet = wet
        ultra = quality == .ultra
        rainRoot.isHidden = !wet
        rain.birthRate = wet ? (ultra ? 650 : quality == .cinematic ? 440 : 195) : 0
    }

    func update(x: Double, z: Double, refraction: Bool) {
        refractionMask.isHidden = !isWet || !ultra || !refraction
        guard isWet else { return }
        rainRoot.position = SCNVector3(Float(x), 24.0, Float(z))
        guard !refractionMask.isHidden else { return }
        let gridX = (x / 150).rounded() * 150
        let gridZ = (z / 150).rounded() * 150
        let alongZ = abs(x - gridX) <= abs(z - gridZ)
        refractionMask.position = SCNVector3(Float(alongZ ? gridX : x), 0.12, Float(alongZ ? z : gridZ))
        refractionMask.eulerAngles = SCNVector3(-Float.pi / 2, 0, alongZ ? 0 : Float.pi / 2)
    }
}
