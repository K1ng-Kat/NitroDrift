import UIKit
import simd
import SceneKit
import MetalKit

/// SceneKit doesn't expose an instance count on SCNGeometry. Submit the
/// shared unit meshes to its active Metal pass, preserving the scene depth.
final class InstancedMesh: NSObject, SCNNodeRendererDelegate {
    private struct Vertex {
        var position: SIMD3<Float>
        var normal: SIMD3<Float>
    }

    private struct Block {
        let center: SIMD2<Float>
        let parts: MTLBuffer
        let boxes: Int
        let details: Int
        let cylinders: Int
    }

    private struct Frame {
        var shutter = matrix_identity_float4x4
        var clock: Float = 0
        var streakCount = 0
        var camera: SIMD4<Float> = [3.5, 4, 47, 1]
        var lighting: SIMD4<Float> = [1, 0, 2, 0] // time of day, horizontal/vertical lens, rain
    }

    private enum Batch { case city, volume, rain, shutter, exposure }

    private struct Pass: Hashable {
        let batch: Batch
        let colors: [MTLPixelFormat]
        let depth: MTLPixelFormat
        let stencil: MTLPixelFormat
        let samples: Int
    }

    private let node = SCNNode()
    private let shutterNode = SCNNode()
    private let exposureNode = SCNNode()
    private var exposure: [MTLTexture] = []
    private let volume = SCNNode()
    private let rain = SCNNode()
    private let volumeDepth: MTLDepthStencilState
    private let rainDepth: MTLDepthStencilState
    private let rainReverseDepth: MTLDepthStencilState
    private let device: MTLDevice
    private let library: MTLLibrary
    private let vertices: MTLBuffer
    private let boxCount: Int
    private let cylinderCount: Int
    private let signs: MTLTexture
    private(set) var lights: NightLighting?
    private let depth: MTLDepthStencilState
    private let reverseDepth: MTLDepthStencilState
    private var blocks: [Block] = []
    private var pipelines: [Pass: MTLRenderPipelineState] = [:]
    private let lock = NSLock()
    private var frame = Frame()

    init?(scene: SCNScene, buildings: Bool) {
        guard let gpu = MTLCreateSystemDefaultDevice(),
              let shaders = gpu.makeDefaultLibrary(),
              let labels = Self.signAtlas(gpu) else { return nil }
        device = gpu
        library = shaders
        signs = labels
        let desc = MTLDepthStencilDescriptor()
        desc.isDepthWriteEnabled = true
        desc.depthCompareFunction = .lessEqual
        guard let forward = gpu.makeDepthStencilState(descriptor: desc) else { return nil }
        desc.depthCompareFunction = .greaterEqual
        guard let reverse = gpu.makeDepthStencilState(descriptor: desc) else { return nil }
        depth = forward
        reverseDepth = reverse
        desc.isDepthWriteEnabled = false
        guard let rainReverse = gpu.makeDepthStencilState(descriptor: desc) else { return nil }
        desc.depthCompareFunction = .lessEqual
        guard let rainForward = gpu.makeDepthStencilState(descriptor: desc) else { return nil }
        desc.depthCompareFunction = .always
        guard let noTest = gpu.makeDepthStencilState(descriptor: desc) else { return nil }
        rainDepth = rainForward
        rainReverseDepth = rainReverse
        volumeDepth = noTest

        let box = Self.prism(sides: 4)
        let cylinder = Self.prism(sides: 12)
        boxCount = box.count
        cylinderCount = cylinder.count
        guard let geometry = Self.buffer(box + cylinder, on: gpu) else { return nil }
        vertices = geometry
        super.init()

        var grid = LightGrid()
        for x in stride(from: -375, through: 375, by: 150) {
            for z in stride(from: -375, through: 375, by: 150) {
                let kit = CityArchitecture(x: x, z: z, buildings: buildings)
                grid.add(kit.boxes, block: [Float(x), Float(z)])
                let parts = kit.boxes + kit.details + kit.cylinders
                guard let buffer = Self.buffer(parts, on: gpu) else { return nil }
                blocks.append(Block(center: [Float(x), Float(z)], parts: buffer,
                                    boxes: kit.boxes.count, details: kit.details.count,
                                    cylinders: kit.cylinders.count))
            }
        }
        lights = NightLighting(device: gpu, grid: grid)
        node.name = "generated-city"
        node.boundingBox = (SCNVector3(-465, 0, -465), SCNVector3(465, 166, 465))
        node.castsShadow = false
        node.rendererDelegate = self
        scene.rootNode.addChildNode(node)

        // Only the isolated lighting pass sees this node. Both atmosphere
        // draws are excluded from the mirrored camera and road-depth mask.
        volume.name = "air-light-volume"
        volume.categoryBitMask = ScreenSpaceWater.volumeMask
        rain.name = "illuminated-rain"
        rain.categoryBitMask = PlanarRoadReflection.mainViewOnly
        rain.renderingOrder = 850
        shutterNode.name = "film-view-transform"
        shutterNode.categoryBitMask = FilmShutter.transformMask
        exposureNode.name = "recording-subframes"
        exposureNode.categoryBitMask = FilmShutter.exposureMask
        for layer in [rain, volume, shutterNode, exposureNode] {
            layer.boundingBox = (SCNVector3(-560, -20, -560), SCNVector3(560, 175, 560))
            layer.castsShadow = false
            layer.isHidden = layer === rain || layer === volume
            layer.rendererDelegate = self
            scene.rootNode.addChildNode(layer)
        }
    }

    deinit {
        for layer in [node, rain, volume, shutterNode, exposureNode] { layer.rendererDelegate = nil }
    }

    func update(camera: SCNVector3, time: StreetTimeOfDay, wet: Bool, signals: SIMD2<Float>,
                elapsed: Double, quality: GraphicsQuality, shutter: simd_float4x4, recording: Bool) {
        let mode: Float = time == .day ? 0 : time == .sunset ? 1 : 2
        let drops = quality == .ultra ? 6800 : quality == .cinematic ? 5200 : 3500
        let hideVolume = time != .night
        if volume.isHidden != hideVolume { volume.isHidden = hideVolume }
        if rain.isHidden == wet { rain.isHidden = !wet }
        lock.lock()
        if !recording && !exposure.isEmpty { exposure.removeAll() }
        frame = Frame(shutter: shutter, clock: Float(elapsed), streakCount: wet ? drops : 0,
                      camera: [camera.x, camera.y, camera.z, 1],
                      lighting: [mode, signals.x, signals.y, wet ? 1 : 0])
        lock.unlock()
    }

    func setExposure(_ images: [MTLTexture]) {
        lock.lock()
        exposure = images
        lock.unlock()
    }

    func renderNode(_ node: SCNNode, renderer: SCNRenderer, arguments: [String: Any]) {
        let batch: Batch
        if node === shutterNode { batch = .shutter }
        else if node === exposureNode { batch = .exposure }
        else if node === volume { batch = .volume }
        else if node === rain { batch = .rain }
        else { batch = .city }
        let pass = renderer.currentRenderPassDescriptor
        guard let encoder = renderer.currentRenderCommandEncoder,
              let matrix = arguments[SCNModelViewProjectionTransform] as? NSValue,
              let state = pipeline(for: pass, batch: batch) else { return }
        let mvp = simd_float4x4(matrix.scnMatrix4Value)
        lock.lock()
        var current = frame
        let images = exposure
        lock.unlock()
        // Read the eye for this pass, including the mirrored wet-road view.
        let view = arguments[SCNModelViewTransform] as? NSValue
        let eye = view.map { simd_inverse(simd_float4x4($0.scnMatrix4Value)).columns.3 } ?? current.camera
        let cameraXZ = SIMD2(current.camera.x, current.camera.z)
        encoder.setRenderPipelineState(state)
        encoder.setDepthStencilState(renderer.usesReverseZ ? reverseDepth : depth)
        encoder.setCullMode(.none)
        if batch == .exposure {
            guard images.count == 2, let target = pass.colorAttachments[0].texture else { return }
            var size = SIMD2(Float(target.width), Float(target.height))
            encoder.setFragmentBytes(&size, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            encoder.setDepthStencilState(volumeDepth)
            encoder.setFragmentTexture(images[0], index: 0)
            encoder.setFragmentTexture(images[1], index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            return
        }
        if batch == .shutter {
            // SceneKit supplies a quad camera to DRAW_QUAD. Pass the actual
            // eye transform in four texels, once for the entire frame.
            encoder.setDepthStencilState(volumeDepth)
            encoder.setFragmentBytes(&current.shutter, length: MemoryLayout<simd_float4x4>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            return
        }
        if batch != .city {
            guard let view, let target = pass.colorAttachments[0].texture, let lights else { return }
            let inverseView = simd_inverse(simd_float4x4(view.scnMatrix4Value))
            var uniforms = AirFrame(viewProjection: mvp, inverseView: inverseView,
                viewport: [Float(target.width), Float(target.height), current.clock, current.lighting.w],
                mode: current.lighting.x)
            if batch == .volume {
                // DRAW_QUAD does not provide the real view matrices. Inject
                // the light field with the exact scene-pass projection here.
                encoder.setDepthStencilState(volumeDepth)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<AirFrame>.stride, index: 0)
                encoder.setFragmentTexture(lights.fixtures, index: 0)
                encoder.setFragmentTexture(lights.vehicles, index: 1)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            } else {
                encoder.setDepthStencilState(renderer.usesReverseZ ? rainReverseDepth : rainDepth)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<AirFrame>.stride, index: 0)
                encoder.setVertexTexture(lights.fixtures, index: 0)
                encoder.setVertexTexture(lights.vehicles, index: 1)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                                       instanceCount: current.streakCount)
            }
            return
        }
        encoder.setVertexBuffer(vertices, offset: 0, index: 0)
        encoder.setFragmentBytes(&current.lighting, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.setFragmentTexture(signs, index: 0)
        encoder.setFragmentTexture(lights?.fixtures ?? signs, index: 1)
        encoder.setFragmentTexture(lights?.vehicles ?? signs, index: 2)
        // Zero W disables local queries if allocation failed.
        var worldEye = eye
        worldEye.w = lights == nil ? 0 : 1
        encoder.setFragmentBytes(&worldEye, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)

        // Conservative clip-space bounds include overhanging cables, the
        // tallest possible antenna and the reflected view on wet asphalt.
        let extent = simd_abs(mvp.columns.0) * 89 + simd_abs(mvp.columns.1) * 83
            + simd_abs(mvp.columns.2) * 89
        for block in blocks {
            let delta = simd_max(simd_abs(cameraXZ - block.center) - 75, .zero)
            let distance = simd_length_squared(delta)
            let range: Float = current.lighting.w > 0 ? 235 : 315
            guard distance < range * range else { continue }
            let center = mvp * SIMD4<Float>(block.center.x, 83, block.center.y, 1)
            let w = center.w + extent.w
            guard w > 0, abs(center.x) <= w + extent.x, abs(center.y) <= w + extent.y else { continue }

            // Parts are block-local. Translate the origin once for both
            // draws, using the same world coordinates as the bounds above.
            var blockMVP = mvp
            let origin = SIMD4<Float>(block.center.x, 0, block.center.y, 1)
            blockMVP.columns.3 = mvp * origin
            var localEye = eye - origin
            encoder.setVertexBytes(&localEye, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
            encoder.setVertexBytes(&blockMVP, length: MemoryLayout<simd_float4x4>.stride, index: 2)

            // The near-only trim follows the structural boxes in the same
            // immutable instance buffer. No part allocation during driving.
            encoder.setVertexBuffer(block.parts, offset: 0, index: 1)
            let count = block.boxes + (distance < 120 * 120 ? block.details : 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: boxCount,
                                   instanceCount: count)
            let offset = (block.boxes + block.details) * MemoryLayout<CityPart>.stride
            encoder.setVertexBufferOffset(offset, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: boxCount, vertexCount: cylinderCount,
                                   instanceCount: block.cylinders)
        }
    }

    private struct AirFrame {
        let viewProjection: simd_float4x4
        let inverseView: simd_float4x4
        let viewport: SIMD4<Float>
        let mode: Float
    }

    // HDR, MSAA and the rain technique can all change the active attachments.
    private func pipeline(for pass: MTLRenderPassDescriptor?, batch: Batch) -> MTLRenderPipelineState? {
        guard let pass, let color = pass.colorAttachments[0].texture else { return nil }
        let key = Pass(batch: batch, colors: (0..<8).map { pass.colorAttachments[$0].texture?.pixelFormat ?? .invalid },
                       depth: pass.depthAttachment.texture?.pixelFormat ?? .invalid,
                       stencil: pass.stencilAttachment.texture?.pixelFormat ?? .invalid,
                       samples: color.sampleCount)
        lock.lock()
        defer { lock.unlock() }
        if let cached = pipelines[key] { return cached }
        let desc = MTLRenderPipelineDescriptor()
        switch batch {
        case .city:
            desc.vertexFunction = library.makeFunction(name: "ndCityVertex")
            desc.fragmentFunction = library.makeFunction(name: "ndCityFragment")
        case .exposure:
            desc.vertexFunction = library.makeFunction(name: "ndVolumeVertex")
            desc.fragmentFunction = library.makeFunction(name: "ndExposurePair")
        case .shutter:
            desc.vertexFunction = library.makeFunction(name: "ndVolumeVertex")
            desc.fragmentFunction = library.makeFunction(name: "ndShutterTransform")
        case .volume:
            desc.vertexFunction = library.makeFunction(name: "ndVolumeVertex")
            desc.fragmentFunction = library.makeFunction(name: "ndVolumeFragment")
        case .rain:
            desc.vertexFunction = library.makeFunction(name: "ndStreakVertex")
            desc.fragmentFunction = library.makeFunction(name: "ndStreakFragment")
            let target = desc.colorAttachments[0]!
            target.isBlendingEnabled = true
            target.sourceRGBBlendFactor = .one
            target.destinationRGBBlendFactor = .one
            target.writeMask = [.red, .green, .blue]
        }
        for (index, format) in key.colors.enumerated() where format != .invalid {
            desc.colorAttachments[index].pixelFormat = format
            if index > 0 { desc.colorAttachments[index].writeMask = [] }
        }
        desc.depthAttachmentPixelFormat = key.depth
        desc.stencilAttachmentPixelFormat = key.stencil
        desc.rasterSampleCount = key.samples
        do {
            let state = try device.makeRenderPipelineState(descriptor: desc)
            pipelines[key] = state
            return state
        } catch {
            NSLog("NitroDrift city pipeline: %@", error.localizedDescription)
            return nil
        }
    }

    private static func buffer<T>(_ items: [T], on device: MTLDevice) -> MTLBuffer? {
        items.withUnsafeBytes { bytes in
            guard let ptr = bytes.baseAddress else { return nil }
            return device.makeBuffer(bytes: ptr, length: bytes.count, options: .storageModeShared)
        }
    }

    private static func prism(sides: Int) -> [Vertex] {
        var result: [Vertex] = []
        let up = SIMD3<Float>(0, 1, 0)
        func rim(_ i: Int) -> SIMD3<Float> {
            let angle = (Float(i) + 0.5) * 2 * .pi / Float(sides)
            let radius: Float = sides == 4 ? sqrt(0.5) : 0.5
            return SIMD3<Float>(sin(angle), 0, cos(angle)) * radius
        }
        for i in 0..<sides {
            let a = rim(i), b = rim(i + 1)
            let normal = simd_normalize(a + b)
            let top = up * 0.5
            for p in [a - top, b - top, b + top, a - top, b + top, a + top] {
                result.append(Vertex(position: p, normal: normal))
            }
            for p in [top, a + top, b + top] {
                result.append(Vertex(position: p, normal: up))
            }
            for p in [-top, b - top, a - top] {
                result.append(Vertex(position: p, normal: -up))
            }
        }
        return result
    }

    private static func signAtlas(_ gpu: MTLDevice) -> MTLTexture? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: 512, height: 64 * CityArchitecture.signs.count)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for (i, name) in CityArchitecture.signs.enumerated() {
                let font: UIFont
                switch i % 4 {
                case 0: font = .systemFont(ofSize: 55, weight: .heavy)
                case 1: font = .monospacedSystemFont(ofSize: 60, weight: .bold)
                case 2: font = .italicSystemFont(ofSize: 62)
                default: font = .systemFont(ofSize: 57, weight: .semibold)
                }
                let label = NSAttributedString(string: name, attributes: [
                    .font: font, .kern: i.isMultiple(of: 2) ? 1.0 : 5.0, .foregroundColor: UIColor.white
                ])
                let bounds = label.size()
                let cg = context.cgContext
                cg.saveGState()
                cg.translateBy(x: 26, y: CGFloat(i * 64) + (64 - bounds.height) / 2)
                cg.scaleBy(x: 460 / bounds.width, y: 1)
                label.draw(at: .zero)
                cg.restoreGState()
            }
        }
        guard let cg = image.cgImage else { return nil }
        return try? MTKTextureLoader(device: gpu).newTexture(cgImage: cg, options: [
            .SRGB: false, .generateMipmaps: true, .origin: MTKTextureLoader.Origin.topLeft
        ])
    }
}
