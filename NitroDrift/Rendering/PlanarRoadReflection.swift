import Metal
import SceneKit
import simd

/// One render-only pass for the whole road grid. Use the view's Metal queue
/// so its material samples and our writes to the texture remain ordered.
final class PlanarRoadReflection {
    static let mainViewOnly = 2
    // North/south and east/west road tops are at 0.065 and 0.070 m.
    static let height: Float = 0.0675

    private let renderer: SCNRenderer
    private let eye = SCNNode()
    private let lens = SCNCamera()
    private let pass = MTLRenderPassDescriptor()
    private let queue: MTLCommandQueue

    init(scene: SCNScene, queue: MTLCommandQueue) {
        self.queue = queue
        renderer = SCNRenderer(device: queue.device, options: nil)
        renderer.scene = scene
        renderer.autoenablesDefaultLighting = false
        // Only include the world, traffic and cars. Never draw the road into
        // its own texture, or admit the ground, decals or rain particles.
        lens.categoryBitMask = 1 | FilmShutter.playerMask
        eye.camera = lens
        renderer.pointOfView = eye
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
    }

    private func allocate(width: Int, height: Int) -> Bool {
        let color = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: width, height: height, mipmapped: true)
        color.usage = [.renderTarget, .shaderRead]
        color.storageMode = .private
        let depth = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        depth.usage = .renderTarget
        depth.storageMode = .private
        guard let image = queue.device.makeTexture(descriptor: color),
              let z = queue.device.makeTexture(descriptor: depth) else { return false }
        image.label = "Wet road • half-resolution mirror"
        pass.colorAttachments[0].texture = image
        pass.depthAttachment.texture = z
        return true
    }

    func render(from camera: SCNNode, pixels: CGSize, surfaces: [SCNMaterial], lights: NightLighting?) {
        guard let source = camera.camera, pixels.width >= 2, pixels.height >= 2 else { return }
        let width = Int(pixels.width) / 2, height = Int(pixels.height) / 2
        let existing = pass.colorAttachments[0].texture
        let resize = existing?.width != width || existing?.height != height
        guard let commands = queue.makeCommandBuffer() else { return }
        if resize && !allocate(width: width, height: height) { return }
        guard let image = pass.colorAttachments[0].texture else { return }

        // Reflect the position and all three axes across the road. Reversing
        // local up restores handedness. The shader undoes this vertical flip.
        var transform = camera.simdWorldTransform
        transform.columns.0.y.negate()
        transform.columns.1.y.negate()
        transform.columns.2.y.negate()
        transform.columns.3.y = 2 * Self.height - transform.columns.3.y
        transform.columns.1 = -transform.columns.1
        eye.simdTransform = transform
        lens.projectionDirection = source.projectionDirection
        lens.fieldOfView = source.fieldOfView
        lens.zNear = source.zNear
        lens.zFar = source.zFar
        let viewport = CGRect(x: 0, y: 0, width: width, height: height)
        pass.depthAttachment.clearDepth = renderer.usesReverseZ ? 0 : 1
        commands.label = "Road reflection"
        SCNTransaction.flush()
        // Unlike render(atTime:...), this does not advance animations, physics
        // or particles a second time.
        renderer.render(withViewport: viewport, commandBuffer: commands, passDescriptor: pass)
        if let blit = commands.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: image)
            blit.endEncoding()
        }
        commands.commit()
        if resize {
            for surface in surfaces {
                CityVisuals.setReflection(image, on: surface)
                lights?.setNight(true, on: surface)
            }
        }
    }
}
