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
    float time;
};

vertex NDWaterQuadOut ndWaterQuad(
    NDWaterQuadIn input [[stage_in]],
    constant SCNSceneBuffer& scn_frame [[buffer(0)]])
{
    NDWaterQuadOut output;
    output.position = input.position;
    output.uv = float2((input.position.x + 1.0) * 0.5,
                       (1.0 - input.position.y) * 0.5);
    output.time = scn_frame.time;
    return output;
}

constexpr sampler ndScreenSampler(coord::normalized,
                                   address::clamp_to_edge,
                                   filter::linear);

// Both depth targets have the same projection. In the game's camera
// range the smaller of z and 1-z gives the near-weighted depth for
// both forward and reverse Z. An occluder is nearer than the road sheet.
float ndRoadCoverage(float2 uv, depth2d<float> scene, depth2d<float> road) {
    constexpr sampler nearestDepth(coord::normalized, address::clamp_to_edge, filter::nearest);
    float hit = scene.sample(nearestDepth, uv);
    float plane = road.sample(nearestDepth, uv);
    hit = min(hit, 1.0 - hit);
    plane = min(plane, 1.0 - plane);
    if (hit > plane || hit < 0.89 * plane) return 0.0;
    return smoothstep(0.0019, 0.005, plane);
}

fragment half4 ndWaterRefraction(
    NDWaterQuadOut in [[stage_in]],
    texture2d<float, access::sample> colorSampler [[texture(0)]],
    depth2d<float> depthSampler [[texture(1)]],
    depth2d<float> roadSampler [[texture(2)]])
{
    float2 uv = clamp(in.uv, float2(0.0), float2(1.0));
    float4 source = colorSampler.sample(ndScreenSampler, uv);
    float coverage = ndRoadCoverage(uv, depthSampler, roadSampler);
    if (coverage < 0.001) return half4(source);

    float t = in.time;
    float2 p = uv * float2(37.0, 21.0);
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
    if (ndRoadCoverage(sampleUV, depthSampler, roadSampler) < 0.001) return half4(source);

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
    depth2d<float> roadSampler [[texture(2)]])
{
    float val = ndRoadCoverage(in.uv, depthSampler, roadSampler);
    float4 color = colorSampler.sample(ndScreenSampler, in.uv);
    if (val > 0.0) return half4(0,half(val),0,1);
    return half4(half3(color.rgb * 0.4),1);
}
