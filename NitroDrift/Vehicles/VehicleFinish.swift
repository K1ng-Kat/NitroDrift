import SceneKit
import UIKit

/// Material-only additions to both authored and procedural vehicles. Detail
/// lives in object space, so the finish follows the car, not the camera.
enum VehicleFinish {
    enum Surface {
        case glass, tire, importedTire, steel, carbon, trim, lens
    }

    static func material(_ surface: Surface, tint: UIColor? = nil) -> SCNMaterial {
        let color: UIColor
        let metal: Float, rough: Float, scale: Float, relief: Float
        switch surface {
        case .glass:
            color = UIColor(red: 0.009, green: 0.014, blue: 0.024, alpha: 1)
            (metal, rough, scale, relief) = (0, 0.086, 12, 0.0016)
        case .tire, .importedTire:
            color = UIColor(white: 0.054, alpha: 1)
            (metal, rough, scale, relief) = (0, 0.84, 170, 0.068)
        case .steel:
            color = UIColor(red: 0.43, green: 0.49, blue: 0.57, alpha: 1)
            (metal, rough, scale, relief) = (0.92, 0.24, 125, 0.012)
        case .carbon:
            color = UIColor(red: 0.055, green: 0.065, blue: 0.085, alpha: 1)
            (metal, rough, scale, relief) = (0.24, 0.31, 210, 0.026)
        case .trim:
            color = UIColor(red: 0.018, green: 0.021, blue: 0.030, alpha: 1)
            (metal, rough, scale, relief) = (0, 0.65, 95, 0.035)
        case .lens:
            color = .white
            (metal, rough, scale, relief) = (0, 0.15, 60, 0.008)
        }
        let result = SCNMaterial()
        result.isDoubleSided = true
        result.diffuse.contents = tint ?? color
        result.metalness.contents = metal
        // Imported wheels roll about local X, SCNCylinder wheels about Y.
        let axle: Float = surface == .importedTire ? 1 : surface == .tire ? 2 : 0
        SurfaceDetail.apply(to: result, scale: scale, relief: relief, roughness: rough, axle: axle)
        return result
    }

    static func paint(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.isDoubleSided = true
        m.diffuse.contents = UIColor.white
        m.metalness.contents = 0.66
        m.roughness.contents = 0.29
        m.clearCoat.contents = 0.88
        m.clearCoatRoughness.contents = 0.13
        m.shaderModifiers = [.surface: lacquer]
        m.setValue(NSValue(scnMatrix4: SCNMatrix4Identity), forKey: "ndChassis")
        m.setValue(0.0, forKey: "ndAtlas")
        recolor(m, color)
        return m
    }

    static func recolor(_ material: SCNMaterial, _ color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &alpha)
        let linear = SCNVector3(pow(Float(r), 2.2), pow(Float(g), 2.2), pow(Float(b), 2.2))
        material.setValue(NSValue(scnVector3: linear), forKey: "ndPigment")
    }

    /// Each bundled car combines the colored body panels, stripes, trim and
    /// lights into one atlas. Keep the atlas and its relief across paint changes.
    static func prepareBody(_ paint: SCNMaterial, original: SCNMaterial,
                            transform: SCNMatrix4, style: CarStyle) {
        paint.setValue(NSValue(scnMatrix4: transform), forKey: "ndChassis")
        guard let atlas = original.diffuse.contents, !(atlas is UIColor) else { return }
        paint.diffuse.contents = atlas
        paint.diffuse.contentsTransform = original.diffuse.contentsTransform
        paint.normal.contents = original.normal.contents
        paint.normal.contentsTransform = original.normal.contentsTransform
        paint.normal.intensity = original.normal.intensity
        paint.roughness.contents = original.roughness.contents ?? 0.29
        paint.metalness.contents = original.metalness.contents ?? 0.66
        paint.setValue(style == .sport ? 2.0 : 1.0, forKey: "ndAtlas")
    }

    private static let lacquer = """
    #pragma arguments
    float3 ndPigment;
    float4x4 ndChassis;
    float ndAtlas;
    \(SurfaceDetail.grain)
    float3 ndBody = (ndChassis * float4(ndPoint, 1.0)).xyz;
    float3 ndSource = _surface.diffuse.rgb;
    float ndChroma = ndAtlas > 1.5 ? min(ndSource.g, ndSource.b) - ndSource.r
                                  : ndSource.r - max(ndSource.g, ndSource.b);
    float ndPanel = ndAtlas < 0.5 ? 1.0 : smoothstep(0.048, 0.135, ndChroma);
    float3 ndSpeck = ndParticle(floor(ndBody * 240.0));
    float ndClose = 1.0 - smoothstep(0.003, 0.019, ndFootprint);
    float ndFlake = smoothstep(0.76, 0.99, ndSpeck.x) * ndClose;
    // Mud flecks collect along the rockers, fade upwards and stop at the arches.
    float ndSides = smoothstep(0.59, 0.84, abs(ndBody.x)) * (1.0 - smoothstep(0.95, 1.35, abs(ndBody.z)));
    float ndSpray = ndParticle(floor(ndBody * float3(17.0, 59.0, 41.0))).y;
    float ndDust = ndSides * (1.0 - smoothstep(0.29, 0.76, ndBody.y - ndSpray * 0.11));
    ndDust *= 0.28 + ndSpray * 0.35 + ndSpeck.z * 0.22 * ndClose;
    float3 ndBase = ndPigment * (0.57 + 0.20 * max(ndSource.r, ndSource.g)) + ndFlake * 0.045;
    float3 ndDirt = float3(0.105, 0.073, 0.044) * (0.70 + ndSpray * 0.60);
    _surface.diffuse.rgb = mix(ndSource, mix(ndBase, ndDirt, ndDust), ndPanel);
    _surface.roughness = mix(_surface.roughness, mix(0.27 - 0.14 * ndFlake, 0.86, ndDust), ndPanel);
    _surface.metalness = mix(_surface.metalness, (0.69 + ndFlake * 0.30) * (1.0 - ndDust), ndPanel);
    float3 ndRelief = (scn_node.modelViewTransform * float4(ndSpeck * 2.0 - 1.0, 0.0)).xyz;
    // The flakes perturb the metallic substrate, not the smooth varnish above it.
    _surface.clearCoatNormal = normalize(_surface.normal + ndRelief * ndClose * 0.003);
    _surface.clearCoat = ndPanel * 0.88 * (1.0 - ndDust);
    _surface.clearCoatRoughness = 0.12 + 0.58 * ndDust;
    _surface.normal = normalize(_surface.normal + ndRelief * ndPanel * (0.15 * ndFlake + 0.08 * ndDust * ndClose));
    """
}
