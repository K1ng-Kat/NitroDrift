#include <metal_stdlib>
using namespace metal;
#include <SceneKit/scn_metal>

// Rendering supplied by SceneKit's DRAW_QUAD path.
struct NDWaterQuadIn {
    float4 position [[attribute(SCNVertexSemanticPosition)]];
};

struct NDWaterQuadOut {
    float4 position [[position]];
    float2 uv;
};

vertex NDWaterQuadOut ndWaterQuad(
    NDWaterQuadIn input [[stage_in]])
{
    NDWaterQuadOut output;
    output.position = input.position;
    output.uv = float2((input.position.x + 1.0) * 0.5,
                       (1.0 - input.position.y) * 0.5);
    return output;
}

constexpr sampler ndScreenSampler(coord::normalized,
                                   address::clamp_to_edge,
                                   filter::linear);

// Unproject the first surface hit, including objects drawn by the city
// instancer. Metal depth and the scene's inverse projection use the same Z.
float3 ndWetPosition(float2 uv, depth2d<float> depths, constant SCNSceneBuffer& frame) {
    constexpr sampler nearestDepth(coord::normalized, address::clamp_to_edge, filter::nearest);
    float z = depths.sample(nearestDepth, uv);
    float4 clip = float4(uv * float2(2, -2) + float2(-1, 1), z, 1);
    float4 world = frame.inverseViewProjectionTransform * clip;
    return world.xyz / max(world.w, 0.00001);
}

bool ndRoadPixel(float3 p) {
    float2 grid = abs(p.xz - round(p.xz / 150.0) * 150.0);
    // Includes asphalt and the raised paint. Reject sidewalks and car bodies.
    return p.y > 0.045 && p.y < 0.11 && min(grid.x, grid.y) < 12.0;
}

fragment half4 ndWaterRefraction(
    NDWaterQuadOut in [[stage_in]],
    texture2d<float, access::sample> colorSampler [[texture(0)]],
    depth2d<float> depthSampler [[texture(1)]],
    constant SCNSceneBuffer& scn_frame [[buffer(0)]])
{
    float2 uv = clamp(in.uv, float2(0.0), float2(1.0));
    float4 source = colorSampler.sample(ndScreenSampler, uv);
    float3 surface = ndWetPosition(uv, depthSampler, scn_frame);
    if (!ndRoadPixel(surface)) return half4(source);
    float distanceToEye = distance(surface, scn_frame.inverseViewTransform[3].xyz);
    float coverage = 1.0 - smoothstep(16.0, 38.0, distanceToEye);
    if (coverage < 0.001) return half4(source);

    float t = scn_frame.time;
    float2 p = surface.xz * 1.45;
    float sx = sin(p.x * 3.7 + t * 1.55) * cos(p.y * 2.45 - t * 0.8);
    float sy = cos(p.y * 4.2 - t * 1.2) * sin(p.x * 2.15 + t * 0.93);
    float3 n = normalize(float3(sx * 0.20, sy * 0.20, 1.0));

    // Water's index of refraction is ~1.333 in visible light. These rays
    // are evaluated at one screen-space interface; the sampled scene color
    // provides no true submerged geometry or thickness information.
    float3 incident = normalize(float3(0.10 + (uv.x - 0.5) * 0.18,
                                        0.22 + (uv.y - 0.5) * 0.16, -1.0));
    float3 transmitted = refract(incident, n, 1.0 / 1.333);
    float2 displacement = (transmitted.xy - incident.xy) * 0.012;
    float2 sampleUV = clamp(uv + displacement, float2(0.001), float2(0.999));
    if (!ndRoadPixel(ndWetPosition(sampleUV, depthSampler, scn_frame))) return half4(source);

    // Mild wavelength dispersion, with the three channels sampled from the
    // actual rendered scene rather than synthesized from a tinted rectangle.
    float r = colorSampler.sample(ndScreenSampler, clamp(sampleUV + displacement * 0.04, 0.0, 1.0)).r;
    float g = colorSampler.sample(ndScreenSampler, sampleUV).g;
    float b = colorSampler.sample(ndScreenSampler, clamp(sampleUV - displacement * 0.04, 0.0, 1.0)).b;
    float3 refractedColor = float3(r, g, b);

    // Dielectric Fresnel / Schlick (R0 approximately 0.020).
    float ndv = saturate(dot(-incident, n));
    float fresnel = 0.020 + 0.980 * pow(1.0 - ndv, 5.0);
    float transmission = coverage * saturate(0.77 - fresnel * 0.62);
    float3 result = mix(source.rgb, refractedColor, transmission);
    return half4(float4(result, source.a));
}

fragment half4 ndMaskOnly(
    NDWaterQuadOut in [[stage_in]],
    texture2d<float, access::sample> colorSampler [[texture(0)]],
    depth2d<float> depthSampler [[texture(1)]],
    constant SCNSceneBuffer& scn_frame [[buffer(0)]])
{
    float3 surface = ndWetPosition(in.uv, depthSampler, scn_frame);
    float4 color = colorSampler.sample(ndScreenSampler, in.uv);
    if (ndRoadPixel(surface)) return half4(0,1,0,1);
    return half4(color * 0.4);
}
