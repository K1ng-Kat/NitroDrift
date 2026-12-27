import SceneKit

/// Shared object-space roughness and normal variation for solid props and
/// vehicle surfaces. The profile controls grain frequency, relief and finish.
enum SurfaceDetail {
    static func apply(to material: SCNMaterial, scale: Float, relief: Float,
                      roughness: Float, axle: Float = 0) {
        material.lightingModel = .physicallyBased
        material.roughness.contents = roughness
        let profile = SCNVector4(scale, relief, roughness, axle)
        material.shaderModifiers = [.surface: microfinish]
        material.setValue(NSValue(scnVector4: profile), forKey: "ndProfile")
    }

    static let grain = """
    #pragma declaration
    float3 ndParticle(float3 p) {
        p = fract(p * float3(0.1031, 0.11369, 0.13787));
        p += dot(p, p.yzx + 19.19);
        return fract((p.xxy + p.yzz) * p.zyx);
    }
    #pragma body
    float3 ndPoint = (scn_node.inverseModelViewTransform * float4(_surface.position, 1.0)).xyz;
    float ndFootprint = length(fwidth(ndPoint));
    """

    private static let microfinish = """
    #pragma arguments
    float4 ndProfile;
    \(grain)
    float3 ndGrain = ndParticle(floor(ndPoint * ndProfile.x)) * 2.0 - 1.0;
    float ndDetail = 1.0 - smoothstep(0.5, 3.5, ndFootprint * ndProfile.x);
    float3 ndBump = ndGrain * (ndProfile.y * ndDetail);
    float ndRough = ndProfile.z * (1.0 + ndGrain.x * 0.085 * ndDetail);
    if (ndProfile.w > 0.5) {
        float3 ndWheel = ndProfile.w < 1.5 ? ndPoint : ndPoint.yxz;
        float ndRadius = length(ndWheel.yz);
        float ndTread = smoothstep(0.25, 0.32, ndRadius) * (1.0 - smoothstep(0.01, 0.046, ndFootprint));
        float ndGroove = cos(atan2(ndWheel.z, ndWheel.y) * 54.0 + abs(ndWheel.x) * 58.0);
        float3 ndRidge = ndTread * ndGroove * float3(0.0, -ndWheel.z, ndWheel.y) * 0.35;
        ndBump += ndProfile.w < 1.5 ? ndRidge : ndRidge.yxz;
        ndRough += ndTread * ndGroove * 0.038;
        _surface.diffuse.rgb *= 1.0 - ndTread * smoothstep(0.4, 0.9, ndGroove) * 0.52;
    }
    _surface.roughness = ndRough;
    _surface.normal = normalize(_surface.normal + (scn_node.modelViewTransform * float4(ndBump, 0.0)).xyz);
    """
}
