import Metal
import SceneKit

/// SceneKit surfaces and the instanced city use the same light lists and
/// pixel shader. Neither render pass creates a scene node per fixture.
final class NightLighting {
    let fixtures: MTLTexture
    let vehicles: MTLTexture
    private let staticMap: SCNMaterialProperty
    private let movingMap: SCNMaterialProperty
    private let unlit = NSMapTable<SCNMaterial, NSString>.weakToStrongObjects()
    private let lock = NSLock()
    private var available: [MTLBuffer] = []
    private static let function: String = {
        guard let url = Bundle.main.url(forResource: "LocalLighting", withExtension: "txt"),
              let code = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("LocalLighting.txt missing from bundle")
            return ""
        }
        return code
    }()

    private static func texture(_ device: MTLDevice, width: Int, height: Int) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float,
            width: width, height: height, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = .shaderRead
        return device.makeTexture(descriptor: desc)
    }

    static func makeFixtures(device: MTLDevice, grid: LightGrid) -> MTLTexture? {
        guard let fixed = texture(device, width: LightGrid.width,
                                  height: grid.pixels.count / LightGrid.width) else { return nil }
        grid.pixels.withUnsafeBytes {
            fixed.replace(region: MTLRegionMake2D(0, 0, fixed.width, fixed.height), mipmapLevel: 0,
                          withBytes: $0.baseAddress!, bytesPerRow: fixed.width * MemoryLayout<LightGrid.Texel>.stride)
        }
        return fixed
    }

    init?(device: MTLDevice, fixtures: MTLTexture) {
        guard let moving = Self.texture(device, width: VehicleLightGrid.width,
                                        height: VehicleLightGrid.height) else { return nil }
        self.fixtures = fixtures
        vehicles = moving
        staticMap = SCNMaterialProperty(contents: fixtures)
        movingMap = SCNMaterialProperty(contents: moving)
        let stride = MemoryLayout<LightGrid.Texel>.stride
        VehicleLightGrid().pixels.withUnsafeBytes {
            moving.replace(region: MTLRegionMake2D(0, 0, moving.width, moving.height), mipmapLevel: 0,
                           withBytes: $0.baseAddress!, bytesPerRow: moving.width * stride)
        }
        for _ in 0..<3 {
            guard let buffer = device.makeBuffer(length: moving.width * moving.height * stride,
                                                 options: .storageModeShared) else { return nil }
            available.append(buffer)
        }
    }

    // Upload in view queue order before the mirror and the main draw. Never
    // modify a page still in flight or block the simulation on a slow GPU.
    func upload(_ grid: VehicleLightGrid, queue: MTLCommandQueue) {
        lock.lock()
        let page = available.popLast()
        lock.unlock()
        guard let page else { return }
        guard let commands = queue.makeCommandBuffer(),
              let blit = commands.makeBlitCommandEncoder() else {
            recycle(page)
            return
        }
        grid.pixels.withUnsafeBytes { page.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        blit.copy(from: page, sourceOffset: 0, sourceBytesPerRow: vehicles.width * 16,
                  sourceBytesPerImage: page.length,
                  sourceSize: MTLSize(width: vehicles.width, height: vehicles.height, depth: 1),
                  to: vehicles, destinationSlice: 0, destinationLevel: 0,
                  destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        commands.addCompletedHandler { [weak self] _ in self?.recycle(page) }
        commands.commit()
    }

    private func recycle(_ page: MTLBuffer) {
        lock.lock()
        available.append(page)
        lock.unlock()
    }

    // Called on time, surface or model changes only. Retain the dry/wet
    // material's own PBR source and restore it verbatim outside night mode.
    func setNight(_ active: Bool, on material: SCNMaterial) {
        guard let shader = material.shaderModifiers?[.surface] else { return }
        let bound = shader.contains("texture2d<float> ndFixtures;")
        if !active {
            if bound, let source = unlit.object(forKey: material) {
                material.shaderModifiers?[.surface] = source as String
                material.setValue(nil, forKey: "ndFixtures")
                material.setValue(nil, forKey: "ndVehicles")
            }
            unlit.removeObject(forKey: material)
            return
        }
        guard !bound, !Self.function.isEmpty else { return }
        unlit.setObject(shader as NSString, forKey: material)
        let local = shader.replacingOccurrences(of: "#pragma declaration", with: """
        texture2d<float> ndFixtures;
        texture2d<float> ndVehicles;
        #pragma declaration
        \(Self.function)
        """) + """

        float3 ndLocation = (scn_frame.inverseViewTransform * float4(_surface.position.xyz, 1.0)).xyz;
        float3 ndLightN = normalize((scn_frame.inverseViewTransform * float4(_surface.normal, 0.0)).xyz);
        float3 ndLightV = normalize(scn_frame.inverseViewTransform[3].xyz - ndLocation);
        _surface.emission.rgb += ndLocalLights(ndLocation, ndLightN, ndLightV, _surface.diffuse.rgb,
            _surface.roughness, _surface.metalness, length(_surface.position.xyz), ndFixtures, ndVehicles);
        """
        material.setValue(staticMap, forKey: "ndFixtures")
        material.setValue(movingMap, forKey: "ndVehicles")
        material.shaderModifiers?[.surface] = local
    }
}
