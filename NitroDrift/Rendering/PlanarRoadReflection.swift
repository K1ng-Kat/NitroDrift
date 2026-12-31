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
    private let inFlight = DispatchSemaphore(value: 2)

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
        // Keep the base image exactly half the drawable in both dimensions.
        // Avoid reducing it all the way to 1x1 on every wet frame.
        color.mipmapLevelCount = min(color.mipmapLevelCount, FrameBudget.mirrorMipCount(height: height))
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

    func prepare(pixels: CGSize, surfaces: [SCNMaterial], lights: NightLighting?) {
        guard pixels.width >= 2, pixels.height >= 2 else { return }
        let width = Int(pixels.width) / 2, height = Int(pixels.height) / 2
        let existing = pass.colorAttachments[0].texture
        guard existing?.width != width || existing?.height != height,
              allocate(width: width, height: height),
              let image = pass.colorAttachments[0].texture else { return }
        for surface in surfaces {
            if existing == nil {
                CityVisuals.setReflection(image, on: surface)
                lights?.setNight(true, on: surface)
            } else {
                // Resolution changes only replace the uniform. Rebuilding
                // shader modifiers here would recompile materials mid-drive.
                surface.setValue(SCNMaterialProperty(contents: image), forKey: "ndRoadMirror")
            }
        }
    }

    func render(from camera: SCNNode, pixels: CGSize, surfaces: [SCNMaterial], lights: NightLighting?) {
        guard let source = camera.camera, pixels.width >= 2, pixels.height >= 2,
              inFlight.wait(timeout: .now()) == .success else { return }
        // During a resize, keep the last valid material binding until there
        // is a command buffer available to fill the replacement.
        guard let commands = queue.makeCommandBuffer() else {
            inFlight.signal()
            return
        }
        prepare(pixels: pixels, surfaces: surfaces, lights: lights)
        guard let image = pass.colorAttachments[0].texture else {
            inFlight.signal()
            return
        }
        commands.addCompletedHandler { [inFlight] _ in inFlight.signal() }
        let width = image.width, height = image.height

        // Reflect the position and all three axes across the road. Reversing
        // local up restores handedness. The shader undoes this vertical flip.
        var transform = camera.simdWorldTransform
        transform.columns.0.y.negate()
        transform.columns.1.y.negate()
        transform.columns.2.y.negate()
        transform.columns.3.y = 2 * Self.height - transform.columns.3.y
        transform.columns.1 = -transform.columns.1
        eye.simdTransform = transform
        if lens.projectionDirection != source.projectionDirection { lens.projectionDirection = source.projectionDirection }
        if lens.fieldOfView != source.fieldOfView { lens.fieldOfView = source.fieldOfView }
        if lens.zNear != source.zNear { lens.zNear = source.zNear }
        if lens.zFar != source.zFar { lens.zFar = source.zFar }
        let viewport = CGRect(x: 0, y: 0, width: width, height: height)
        pass.depthAttachment.clearDepth = renderer.usesReverseZ ? 0 : 1
        commands.label = "Road reflection"
        SCNTransaction.flush()
        // Unlike render(atTime:...), this does not advance animations, physics
        // or particles a second time.
        renderer.render(withViewport: viewport, commandBuffer: commands, passDescriptor: pass)
        if image.mipmapLevelCount > 1, let blit = commands.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: image)
            blit.endEncoding()
        }
        commands.commit()
    }
}
