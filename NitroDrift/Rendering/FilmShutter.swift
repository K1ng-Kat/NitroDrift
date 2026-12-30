import SceneKit
import simd
import Metal

/// Samples camera motion without advancing the simulation or changing the
/// player's point of view. All poses here are presentation-only.
final class FilmShutter {
    static let playerMask = 16
    static let transformMask = 32
    static let exposureMask = 64

    private struct Pose {
        let transform: simd_float4x4
        let fov: Float
        let mode: Int
        let reset: Int
    }

    private var previous: Pose?
    private let samples = [SCNNode(), SCNNode()]
    private var renderer: SCNRenderer?
    private var colors: [MTLTexture] = []
    private var depth: MTLTexture?
    private var moving = false
    var recording = false {
        didSet {
            if !recording { colors.removeAll(); depth = nil; renderer = nil }
        }
    }

    init() {
        for node in samples {
            let lens = SCNCamera()
            // Skip the player, road-depth grid and all post-process nodes.
            lens.categoryBitMask = 1 | PlanarRoadReflection.mainViewOnly
            lens.wantsExposureAdaptation = false
            node.camera = lens
        }
    }

    // Store deltas from identity and the current lens. Encoding small
    // changes directly avoids a one-pixel wobble from half-float rounding.
    func update(eye: SCNNode, dt: Double, session: GameSession, speed: Double) -> simd_float4x4 {
        guard let lens = eye.camera else { return matrix_identity_float4x4 }
        let current = Pose(transform: eye.simdWorldTransform, fov: Float(lens.fieldOfView),
                           mode: session.cameraMode, reset: session.resetToken)
        let driving = session.phase == .driving && !session.isPaused
        defer { previous = driving ? current : nil }
        let prior = previous ?? current
        let travel = simd_distance(current.transform.columns.3, prior.transform.columns.3)
        let valid = (session.blurEnabled || recording) && driving && previous != nil && prior.mode == current.mode &&
            prior.reset == current.reset && dt > 0 && dt < 0.10 && travel < 6 && speed > 0.5
        // Keep a comparable exposure at 30/60 Hz and fade in from a stop.
        let fraction = valid ? Float(min(0.92, 1 / (66 * dt)) * min(1, speed / 6)) : 0
        let a = simd_quatf(current.transform), b = simd_quatf(prior.transform)
        func pose(_ t: Float) -> simd_float4x4 {
            var result = simd_float4x4(simd_slerp(a, b, t))
            result.columns.3 = current.transform.columns.3 + (prior.transform.columns.3 - current.transform.columns.3) * t
            return result
        }
        func fov(_ t: Float) -> Float { current.fov + (prior.fov - current.fov) * t }

        moving = fraction > 0
        if recording && moving {
            // Three shutter samples: two earlier street views plus the
            // full-resolution scene at the current simulation instant.
            for (index, node) in samples.enumerated() {
                let t = fraction * Float(2 - index) / 3
                node.simdTransform = pose(t)
                node.camera?.fieldOfView = CGFloat(fov(t))
                node.camera?.projectionDirection = lens.projectionDirection
                node.camera?.zNear = lens.zNear
                node.camera?.zFar = lens.zFar
                node.camera?.exposureOffset = lens.exposureOffset
            }
        }
        guard fraction > 0 else { return matrix_identity_float4x4 }
        var relative = simd_inverse(pose(fraction)) * current.transform - matrix_identity_float4x4
        relative.columns.0.w = tan(current.fov * .pi / 360)
        relative.columns.1.w = tan(fov(fraction) * .pi / 360) - relative.columns.0.w
        relative.columns.2.w = lens.projectionDirection == .horizontal ? 1 : 0
        return relative
    }

    // Render directly into the view's Metal queue, after the shared mirror
    // and lighting uploads. Never step physics or animate the scene again.
    func render(scene: SCNScene, pixels: CGSize, queue: MTLCommandQueue) -> [MTLTexture] {
        let w = Int(pixels.width) / 2, h = Int(pixels.height) / 2
        guard recording, moving, w > 0, h > 0, let commands = queue.makeCommandBuffer() else { return [] }
        if renderer == nil {
            let offscreen = SCNRenderer(device: queue.device, options: nil)
            offscreen.scene = scene
            offscreen.autoenablesDefaultLighting = false
            renderer = offscreen
        }
        guard let renderer else { return [] }
        if depth?.width != w || depth?.height != h {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
                width: w, height: h, mipmapped: false)
            desc.storageMode = .private
            desc.usage = [.renderTarget, .shaderRead]
            guard let early = queue.device.makeTexture(descriptor: desc),
                  let middle = queue.device.makeTexture(descriptor: desc) else { return [] }
            desc.pixelFormat = .depth32Float
            desc.usage = .renderTarget
            guard let z = queue.device.makeTexture(descriptor: desc) else { return [] }
            colors = [early, middle]
            depth = z
        }
        let viewport = CGRect(x: 0, y: 0, width: w, height: h)
        commands.label = "Recording shutter"
        SCNTransaction.flush()
        for (node, color) in zip(samples, colors) {
            renderer.pointOfView = node
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = color
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.depthAttachment.texture = depth
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.storeAction = .dontCare
            pass.depthAttachment.clearDepth = renderer.usesReverseZ ? 0 : 1
            renderer.render(withViewport: viewport, commandBuffer: commands, passDescriptor: pass)
        }
        commands.commit()
        return colors
    }
}
