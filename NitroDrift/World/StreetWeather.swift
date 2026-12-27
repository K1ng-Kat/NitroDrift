import SceneKit
import UIKit

/// Keep the rain emitter around the player on the existing weather settings.
/// The surface itself is shaded on the actual road and lane meshes.
final class StreetWeather {
    private let rainRoot = SCNNode()
    private let rain = SCNParticleSystem()
    private var isWet = false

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
        rainRoot.categoryBitMask = PlanarRoadReflection.mainViewOnly // Never render rain into the mirror pass.
        scene.rootNode.addChildNode(rainRoot)
    }

    func configure(wet: Bool, quality: GraphicsQuality) {
        isWet = wet
        let ultra = quality == .ultra
        rainRoot.isHidden = !wet
        rain.birthRate = wet ? (ultra ? 650 : quality == .cinematic ? 440 : 195) : 0
    }

    func update(x: Double, z: Double) {
        guard isWet else { return }
        rainRoot.position = SCNVector3(Float(x), 24.0, Float(z))
    }
}
