import SceneKit
import simd

/// Samples camera motion without advancing the simulation or changing the
/// player's point of view. All poses here are presentation-only.
final class FilmShutter {
    static let playerMask = 16
    static let transformMask = 32
    static let sampleNames = ["film-shutter-early", "film-shutter-middle"]

    private struct Pose {
        let transform: simd_float4x4
        let fov: Float
        let mode: Int
        let reset: Int
    }

    private var previous: Pose?
    private let samples: [SCNNode]
    var recording = false

    init(scene: SCNScene) {
        samples = Self.sampleNames.map { name in
            let node = SCNNode()
            node.name = name
            node.camera = SCNCamera()
            scene.rootNode.addChildNode(node)
            return node
        }
    }

    // Top three rows map current view coordinates to shutter-open view
    // coordinates. The spare row carries the two focal lengths and axis.
    func update(eye: SCNNode, dt: Double, session: GameSession, speed: Double) -> simd_float4x4 {
        guard let lens = eye.camera else { return matrix_identity_float4x4 }
        let current = Pose(transform: eye.simdWorldTransform, fov: Float(lens.fieldOfView),
                           mode: session.cameraMode, reset: session.resetToken)
        let driving = session.phase == .driving && !session.isPaused
        defer { previous = driving ? current : nil }
        let prior = previous ?? current
        let travel = simd_distance(current.transform.columns.3, prior.transform.columns.3)
        let valid = driving && previous != nil && prior.mode == current.mode &&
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

        if recording {
            // Three shutter samples: two earlier street views plus the
            // full-resolution scene at the current simulation instant.
            for (index, node) in samples.enumerated() {
                let t = fraction * Float(2 - index) / 3
                node.simdTransform = pose(t)
                node.camera?.fieldOfView = CGFloat(fov(t))
                node.camera?.projectionDirection = lens.projectionDirection
                node.camera?.zNear = lens.zNear
                node.camera?.zFar = lens.zFar
                node.camera?.wantsExposureAdaptation = false
                node.camera?.exposureOffset = lens.exposureOffset
            }
        }
        guard fraction > 0 else { return matrix_identity_float4x4 }
        var relative = simd_inverse(pose(fraction)) * current.transform
        relative.columns.0.w = tan(current.fov * .pi / 360)
        relative.columns.1.w = tan(fov(fraction) * .pi / 360)
        relative.columns.2.w = lens.projectionDirection == .horizontal ? 1 : 0
        return relative
    }
}
