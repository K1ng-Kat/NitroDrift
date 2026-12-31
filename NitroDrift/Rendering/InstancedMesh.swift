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

    // Keep a row of storefronts separate from the high-rise core. A long
    // straight road rarely sees all four rows of any nearby block.
    private struct Section {
        let center: SIMD3<Float>
        let extent: SIMD3<Float>
        let offset: Int
        let count: Int
        let details: Int
        let underpass: (count: Int, centerZ: Float)?
        let round: Bool
    }

    private struct PreparedCity {
        let device: MTLDevice
        let library: MTLLibrary
        let signs: MTLTexture
        let fixtures: MTLTexture?
        let instances: MTLBuffer
        let sections: [Section]
        let vertices: MTLBuffer
        let indices: MTLBuffer
        let boxCount: Int
        let cylinderCount: Int

        init?(buildings: Bool) {
            guard let gpu = MTLCreateSystemDefaultDevice(),
                  let shaders = gpu.makeDefaultLibrary(),
                  let labels = InstancedMesh.signAtlas(gpu) else { return nil }
            device = gpu
            library = shaders
            signs = labels
            var geometry = Geometry()
            geometry.appendPrism(sides: 4)
            boxCount = geometry.indices.count
            geometry.appendPrism(sides: 12)
            cylinderCount = geometry.indices.count - boxCount
            guard let mesh = InstancedMesh.buffer(geometry.vertices, on: gpu),
                  let order = InstancedMesh.buffer(geometry.indices, on: gpu) else { return nil }
            vertices = mesh
            indices = order

            var grid = LightGrid()
            var data = CityBatch()
            for x in stride(from: -375, through: 375, by: 150) {
                for z in stride(from: -375, through: 375, by: 150) {
                    let kit = CityArchitecture(x: x, z: z, buildings: buildings)
                    let center = SIMD2(Float(x), Float(z))
                    grid.add(kit.boxes, block: center)
                    data.add(kit, at: center)
                }
            }
            // Roads and discoverable sites stay in place when the optional
            // authored block asset replaces the generated architecture.
            for site in CitySite.allCases {
                let kit = CityArchitecture(site: site)
                let center = SIMD2(Float(site.x), Float(site.z))
                grid.add(kit.boxes, block: center)
                data.addLandmark(kit.boxes, at: center)
            }
            if buildings {
                for edge in 0..<4 {
                    for road in stride(from: -450, through: 450, by: 150) {
                        let kit = CityArchitecture(perimeter: edge, road: road)
                        let end: Float = edge < 2 ? 500 : -500
                        let center: SIMD2<Float> = edge % 2 == 0 ? [Float(road), end] : [end, Float(road)]
                        grid.add(kit.boxes, block: center)
                        data.append(kit.boxes, at: center, count: kit.boxes.count, round: false)
                    }
                }
            }
            guard let parts = InstancedMesh.buffer(data.parts, on: gpu) else { return nil }
            instances = parts
            sections = data.sections
            fixtures = NightLighting.makeFixtures(device: gpu, grid: grid)
        }
    }

    // Swift's once-only initialization is the handoff between the launch
    // worker and any world requesting the same immutable buffers. Scene nodes,
    // exposure textures, moving lights and camera state remain world-local.
    private static let generated = PreparedCity(buildings: true)
    private static let streetsOnly = PreparedCity(buildings: false)

    static func prewarm() {
        DispatchQueue.global(qos: .userInitiated).async {
            autoreleasepool { _ = generated }
        }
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
        let colors: SIMD8<UInt32>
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
    private let city: PreparedCity
    private(set) var lights: NightLighting?
    private let depth: MTLDepthStencilState
    private let reverseDepth: MTLDepthStencilState
    private let pipelineLock = NSLock()
    private var pipelines: [Pass: MTLRenderPipelineState] = [:]
    private let lock = NSLock()
    private var frame = Frame()
    private var progress = FrameProgress()

    // Reflections and recording subframes exclude the pose pass.
    // SceneKit can encode it repeatedly between two display ticks.
    var renderedFrames: Int {
        lock.lock()
        defer { lock.unlock() }
        return progress.total
    }

    init?(scene: SCNScene, buildings: Bool) {
        guard let ready = buildings ? Self.generated : Self.streetsOnly else { return nil }
        city = ready
        let gpu = ready.device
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

        super.init()
        if let fixed = ready.fixtures { lights = NightLighting(device: gpu, fixtures: fixed) }
        node.name = "generated-city"
        node.boundingBox = (SCNVector3(-590, 0, -590), SCNVector3(590, 166, 590))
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
        progress.submit()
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
        if batch == .shutter { progress.draw() }
        var current = frame
        let images = exposure
        lock.unlock()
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
        let inverse = (arguments[SCNModelViewTransform] as? NSValue).map {
            simd_inverse(simd_float4x4($0.scnMatrix4Value))
        }
        if batch != .city {
            guard let inverseView = inverse, let target = pass.colorAttachments[0].texture, let lights else { return }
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
        // All city solids use outward-facing triangles. The reflection
        // camera also restores handedness, so only draw the outer faces.
        encoder.setFrontFacing(.counterClockwise)
        encoder.setCullMode(.back)
        encoder.setVertexBuffer(city.vertices, offset: 0, index: 0)
        encoder.setVertexBuffer(city.instances, offset: 0, index: 1)
        let signs = city.signs
        encoder.setFragmentBytes(&current.lighting, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.setFragmentTexture(signs, index: 0)
        encoder.setFragmentTexture(lights?.fixtures ?? signs, index: 1)
        encoder.setFragmentTexture(lights?.vehicles ?? signs, index: 2)
        // Zero W disables local queries if allocation failed.
        let eye = inverse?.columns.3 ?? current.camera
        var worldEye = eye
        worldEye.w = lights == nil ? 0 : 1
        encoder.setFragmentBytes(&worldEye, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)

        var transform = mvp
        encoder.setVertexBytes(&worldEye, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
        encoder.setVertexBytes(&transform, length: MemoryLayout<simd_float4x4>.stride, index: 2)
        // The mirror and the main camera see exactly the same pose. A
        // 90 m headway places each reset inside solid tunnel walls.
        let angle = current.clock * (Float.pi / 28)
        let travel = current.clock * 12 + 45
        var transit = SIMD4(cos(angle), sin(angle),
                            travel.truncatingRemainder(dividingBy: 90) - 45,
                            (travel + 150).truncatingRemainder(dividingBy: 90) - 45)
        encoder.setVertexBytes(&transit, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)

        // Test against the actual clip planes for this pass. This works for
        // the negative-height mirror, recording samples and probe cameras too.
        let frustum = Frustum(mvp)
        let cameraXZ = SIMD2(eye.x, eye.z)
        let range: Float = current.lighting.w > 0 ? 235 : 315
        // Thin trim under a pixel in the half-size reflection has no
        // stable coverage. Keep building shells and lights at full range.
        let detailRange: Float = eye.y < 0 ? 72 : 120
        let indexStride = MemoryLayout<UInt16>.stride
        for section in city.sections {
            let delta = simd_abs(cameraXZ - SIMD2(section.center.x, section.center.z))
            let closest = simd_max(delta - SIMD2(section.extent.x, section.extent.z), .zero)
            let distance = simd_length_squared(closest)
            guard distance < range * range, frustum.intersects(section) else { continue }
            var count = section.count + (distance < detailRange * detailRange ? section.details : 0)
            if let span = section.underpass, distance < 17 * 17, abs(eye.z - span.centerZ) < 23,
               abs(eye.y) > 6.5 && abs(eye.y) < 21 {
                // Keep the chase car visible in the overhead camera when
                // passing beneath a span. The street-level piers remain.
                count = span.count
            }
            guard count > 0 else { continue }
            encoder.setVertexBufferOffset(section.offset, index: 1)
            encoder.drawIndexedPrimitives(type: .triangle,
                indexCount: section.round ? city.cylinderCount : city.boxCount,
                indexType: .uint16, indexBuffer: city.indices,
                indexBufferOffset: section.round ? city.boxCount * indexStride : 0,
                instanceCount: count)
        }
    }

    // Four simultaneous AABB tests. For each plane, use the projected
    // support radius so cables and roof antennas stay visible at the edges.
    private struct Frustum {
        let x, y, z, w: SIMD4<Float>
        let ax, ay, az: SIMD4<Float>

        init(_ mvp: simd_float4x4) {
            func planes(_ c: SIMD4<Float>) -> SIMD4<Float> {
                SIMD4(c.w + c.x, c.w - c.x, c.w + c.y, c.w - c.y)
            }
            x = planes(mvp.columns.0)
            y = planes(mvp.columns.1)
            z = planes(mvp.columns.2)
            w = planes(mvp.columns.3)
            ax = simd_abs(x)
            ay = simd_abs(y)
            az = simd_abs(z)
        }

        func intersects(_ section: Section) -> Bool {
            let c = section.center, e = section.extent
            let distance = x * c.x + y * c.y + z * c.z + w
            let radius = ax * e.x + ay * e.y + az * e.z
            return simd_reduce_min(distance + radius) >= 0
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
        // An inline key avoids allocating a colour array on every draw pass.
        var formats = SIMD8<UInt32>.zero
        formats[0] = UInt32(color.pixelFormat.rawValue)
        for i in 1..<8 {
            if let target = pass.colorAttachments[i].texture {
                formats[i] = UInt32(target.pixelFormat.rawValue)
            }
        }
        let key = Pass(batch: batch, colors: formats,
                       depth: pass.depthAttachment.texture?.pixelFormat ?? .invalid,
                       stencil: pass.stencilAttachment.texture?.pixelFormat ?? .invalid,
                       samples: color.sampleCount)
        // A first-use compile must not hold the per-frame camera lock.
        pipelineLock.lock()
        defer { pipelineLock.unlock() }
        if let cached = pipelines[key] { return cached }
        let library = city.library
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
        for index in 0..<8 where formats[index] != 0 {
            desc.colorAttachments[index].pixelFormat = pass.colorAttachments[index].texture?.pixelFormat ?? .invalid
            if index > 0 { desc.colorAttachments[index].writeMask = [] }
        }
        desc.depthAttachmentPixelFormat = key.depth
        desc.stencilAttachmentPixelFormat = key.stencil
        desc.rasterSampleCount = key.samples
        do {
            let state = try city.device.makeRenderPipelineState(descriptor: desc)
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

    private struct CityBatch {
        var parts: [CityPart] = []
        var sections: [Section] = []

        init() {
            parts.reserveCapacity(57_000)
            sections.reserveCapacity(36 * 6 + 28 + CitySite.allCases.count)
        }

        mutating func addLandmark(_ items: [CityPart], at center: SIMD2<Float>) {
            // One draw per visible landmark. Prefixing its roadside pieces
            // also lets the aerial view draw just them with no extra pass.
            var sorted = items
            let firstSpan = sorted.partition {
                // Leave the observation wheel intact above the aerial lens.
                $0.slope.z == 0 && $0.center.y < 21 && abs($0.center.x) - $0.size.x * 0.5 < 12
            }
            append(sorted, at: center, count: sorted.count, round: false, underpassCount: firstSpan)
        }

        mutating func add(_ kit: CityArchitecture, at block: SIMD2<Float>) {
            // A grouped buffer keeps each row's near-only trim immediately
            // after its structural pieces. No per-pass sorting or copying.
            func group(_ part: CityPart) -> Int {
                let x = part.center.x, z = part.center.z
                if max(abs(x), abs(z)) < 35 { return 4 }
                if abs(x) > abs(z) { return x > 0 ? 1 : 3 }
                return z > 0 ? 0 : 2
            }
            var rows = [[CityPart]](repeating: [], count: 5)
            for part in kit.boxes { rows[group(part)].append(part) }
            let counts = rows.map(\.count)
            for part in kit.details { rows[group(part)].append(part) }
            for i in rows.indices {
                append(rows[i], at: block, count: counts[i], round: false)
            }
            append(kit.cylinders, at: block, count: kit.cylinders.count, round: true)
        }

        mutating func append(_ items: [CityPart], at block: SIMD2<Float>, count: Int, round: Bool,
                             underpassCount: Int? = nil) {
            guard !items.isEmpty else { return }
            let offset = parts.count * MemoryLayout<CityPart>.stride
            var low = SIMD3<Float>(repeating: .infinity)
            var high = SIMD3<Float>(repeating: -.infinity)
            for part in items {
                let p = part.center + SIMD4(block.x, 0, block.y, 0)
                parts.append(CityPart(center: p, size: part.size, tint: part.tint, slope: part.slope))
                let center = SIMD3(p.x, p.y, p.z)
                let size = part.size
                let rise = abs(part.slope.x * size.x) + abs(part.slope.y * size.z)
                // All part rotations are quarter turns. Pad the bounds for
                // floating-point roundoff at the far edge of the map.
                let turned = abs(sin(size.w)) > 0.5
                let extent = SIMD3(turned ? size.z : size.x, size.y + rise, turned ? size.x : size.z) * 0.5
                low = simd_min(low, center - extent)
                high = simd_max(high, center + extent)
            }
            sections.append(Section(center: (low + high) * 0.5, extent: (high - low) * 0.5 + 0.01,
                                    offset: offset, count: count, details: items.count - count,
                                    underpass: underpassCount.map { ($0, block.y) }, round: round))
        }
    }

    // One vertex per corner per face. Indexed triangles halve the vertex
    // shader work for boxes and avoid the old centre fan on every cap.
    private struct Geometry {
        var vertices: [Vertex] = []
        var indices: [UInt16] = []

        mutating func appendPrism(sides: Int) {
            let up = SIMD3<Float>(0, 1, 0)
            let top = up * 0.5
            let radius: Float = sides == 4 ? sqrt(0.5) : 0.5
            let rim = (0..<sides).map { i -> SIMD3<Float> in
                let angle = (Float(i) + 0.5) * 2 * .pi / Float(sides)
                return SIMD3(sin(angle), 0, cos(angle)) * radius
            }
            for i in rim.indices {
                let a = rim[i], b = rim[(i + 1) % sides]
                let normal = simd_normalize(a + b)
                let v = UInt16(vertices.count)
                for p in [a - top, b - top, b + top, a + top] {
                    vertices.append(Vertex(position: p, normal: normal))
                }
                indices += [v, v + 1, v + 2, v, v + 2, v + 3]
            }
            for normal in [up, -up] {
                let v = UInt16(vertices.count)
                for p in rim { vertices.append(Vertex(position: p + normal * 0.5, normal: normal)) }
                for i in 1..<(sides - 1) {
                    let a = v + UInt16(i)
                    indices += normal.y > 0 ? [v, a, a + 1] : [v, a + 1, a]
                }
            }
        }
    }

    private static func signAtlas(_ gpu: MTLDevice) -> MTLTexture? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let panels = CityArchitecture.Panel.allCases
        let size = CGSize(width: 512, height: CityArchitecture.Panel.quay.row + 128)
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
            let painter = StreetArt(cg: context.cgContext)
            for panel in panels { painter.draw(panel) }
        }
        guard let cg = image.cgImage else { return nil }
        return try? MTKTextureLoader(device: gpu).newTexture(cgImage: cg, options: [
            .SRGB: false, .generateMipmaps: true, .origin: MTKTextureLoader.Origin.topLeft
        ])
    }
}

// Rasterise the district art once at city preparation. The corner screens,
// blade signs and white labels then use the same texture and draw calls.
private struct StreetArt {
    let cg: CGContext
    private let ink = 0x0b0925, white = 0xfff5db, cyan = 0x40f1ff, pink = 0xff2164

    private func color(_ rgb: Int) -> UIColor {
        UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    private func rect(_ rgb: Int, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        cg.setFillColor(color(rgb).cgColor)
        cg.fill(CGRect(x: x, y: y, width: w, height: h))
    }

    private func disc(_ rgb: Int, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
        cg.setFillColor(color(rgb).cgColor)
        cg.fillEllipse(in: CGRect(x: x-r, y: y-r, width: r*2, height: r*2))
    }

    private func shape(_ rgb: Int, _ points: [(CGFloat, CGFloat)]) {
        cg.setFillColor(color(rgb).cgColor)
        cg.beginPath()
        cg.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
        cg.closePath()
        cg.fillPath()
    }

    private func type(_ text: String, _ rgb: Int, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                      slanted: Bool = false) {
        let label = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: 88, weight: .black), .foregroundColor: color(rgb)
        ])
        let size = label.size()
        cg.saveGState()
        cg.translateBy(x: x, y: y)
        if slanted {
            cg.concatenate(CGAffineTransform(a: 1, b: 0, c: -0.17, d: 1, tx: h * 0.085, ty: 0))
        }
        cg.scaleBy(x: w / size.width, y: h / size.height)
        label.draw(at: .zero)
        cg.restoreGState()
    }

    func draw(_ panel: CityArchitecture.Panel) {
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.translateBy(x: 0, y: CGFloat(panel.row))
        cg.clip(to: CGRect(x: 0, y: 0, width: 512, height: panel.vertical ? 128 : 192))
        rect(ink, 0, 0, 512, 192)
        switch panel {
        case .apex:
            disc(pink, 367, 97, 91)
            for y in stride(from: 97, through: 157, by: 15) { rect(ink, 244, CGFloat(y), 268, 6) }
            shape(cyan, [(218,136),(241,103),(302,94),(338,65),(408,65),(449,89),(490,89),(487,136)])
            shape(ink, [(312,94),(342,71),(374,71),(361,94)])
            shape(ink, [(370,94),(382,71),(404,71),(438,90)])
            shape(white, [(241,103),(490,89),(489,98),(229,121)])
            shape(ink, [(309,122),(399,109),(391,127)])
            rect(ink, 455, 75, 42, 8)
            rect(ink, 472, 78, 9, 16)
            for x: CGFloat in [278, 439] {
                disc(ink, x, 132, 27)
                disc(white, x, 132, 17)
                disc(ink, x, 132, 12)
                disc(pink, x, 132, 5)
            }
            rect(cyan, 15, 164, 475, 4)
            type("APEX", white, 19, 24, 202, 136, slanted: true)
            rect(pink, 30, 29, 200, 8)
        case .sunset:
            rect(0x361273, 0, 0, 512, 192)
            disc(0xffb242, 378, 98, 84)
            for i in 0..<6 {
                rect(i < 3 ? pink : 0x361273, 292, 64 + CGFloat(i) * 12, 172, CGFloat(i + 2))
            }
            shape(ink, [(0,164),(174,125),(202,140),(302,84),(368,139),(442,91),(512,124),(512,192),(0,192)])
            shape(cyan, [(255,111),(302,84),(368,139),(301,96)])
            shape(pink, [(370,142),(442,91),(512,124),(441,101)])
            type("AFTER", white, 31, 8, 220, 92, slanted: true)
            type("DARK", 0xff5089, 18, 80, 220, 106, slanted: true)
        case .orbit:
            rect(0x121332, 0, 0, 512, 192)
            for i in 0..<58 { disc(white, CGFloat(i * 47 % 512), CGFloat(i * i * 29 % 192), 2) }
            disc(0xffc04c, 385, 93, 74)
            disc(0xac432a, 406, 111, 54)
            cg.saveGState()
            cg.translateBy(x: 384, y: 94)
            cg.rotate(by: -0.43)
            cg.setStrokeColor(color(white).cgColor)
            cg.setLineWidth(9)
            cg.strokeEllipse(in: CGRect(x: -122, y: -15, width: 244, height: 38))
            cg.restoreGState()
            type("ORBIT", white, 13, 28, 253, 130)
            rect(0xffc04c, 21, 32, 238, 5)
            rect(0xffc04c, 21, 152, 238, 5)
        case .tach:
            rect(0x351014, 0, 0, 512, 192)
            for i in 0...18 {
                cg.saveGState()
                cg.translateBy(x: 371, y: 149)
                cg.rotate(by: CGFloat(i - 9) * .pi / 18)
                rect(i > 12 ? 0xff3624 : white, -5, -126, 10, i.isMultiple(of: 3) ? 42 : 22)
                cg.restoreGState()
            }
            shape(0xff3624, [(359,139),(459,63),(381,156)])
            disc(white, 371, 149, 15)
            type("RPM", white, 19, 21, 209, 140, slanted: true)
            rect(0xff3624, 5, 154, 208, 11)
        case .rail:
            rect(0x062439, 0, 0, 512, 192)
            for i in 0..<5 {
                let y = CGFloat(10 + i * 18)
                shape(0x146cbf, [(122,y+88),(512,y),(512,y+6),(122,y+93)])
            }
            shape(cyan, [(211,148),(317,77),(512,27),(512,131)])
            shape(ink, [(277,117),(325,84),(512,39),(512,83)])
            shape(white, [(188,164),(238,133),(512,89),(512,143)])
            shape(0x1470c7, [(310,153),(349,127),(512,107),(512,135)])
            type("EXPRESS", white, 23, 7, 255, 101, slanted: true)
            rect(cyan, 0, 173, 512, 7)
        case .ocean:
            rect(0x083046, 0, 0, 512, 192)
            disc(0xff9730, 364, 89, 78)
            for i in 0..<3 {
                rect(ink, 308 + CGFloat(i) * 43, 67, 38, 32)
            }
            rect(ink, 280, 37, 23, 62)
            shape(ink, [(251,104),(475,104),(432,151),(275,151)])
            for i in 0..<8 { disc(cyan, 267 + CGFloat(i) * 31, 157, 16) }
            rect(cyan, 253, 155, 259, 37)
            type("BAY", white, 22, 2, 199, 96)
            type("04", 0xffa239, 22, 73, 199, 120)
        default:
            // Rotate the backing strip, keeping each letter itself upright
            // when read from either direction down the street.
            cg.translateBy(x: 0, y: 128)
            cg.rotate(by: -.pi / 2)
            let text = String(describing: panel).uppercased()
            rect(panel.accent, 6, 8, 116, 496)
            rect(ink, 13, 15, 102, 482)
            rect(panel.accent, 29, 27, 70, 10)
            rect(panel.accent, 29, 475, 70, 10)
            let step = 416 / CGFloat(text.count)
            for (i, letter) in text.enumerated() {
                let y = 48 + CGFloat(i) * step
                let width: CGFloat = letter == "I" ? 31 : 78
                type(String(letter), i == 0 ? panel.accent : white, 64 - width / 2, y - step * 0.1, width, step * 1.2)
            }
        }
    }
}
