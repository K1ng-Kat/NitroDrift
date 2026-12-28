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

float4 ndRefractRoad(NDWaterQuadOut in, texture2d<float> colorSampler,
                     depth2d<float> depthSampler, depth2d<float> roadSampler)
{
    float2 uv = clamp(in.uv, float2(0.0), float2(1.0));
    float4 source = colorSampler.sample(ndScreenSampler, uv);
    float coverage = ndRoadCoverage(uv, depthSampler, roadSampler);
    if (coverage < 0.001) return source;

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
    if (ndRoadCoverage(sampleUV, depthSampler, roadSampler) < 0.001) return source;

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
    return float4(result, source.a);
}

fragment half4 ndWaterRefraction(
    NDWaterQuadOut in [[stage_in]],
    texture2d<float> colorSampler [[texture(0)]],
    depth2d<float> depthSampler [[texture(1)]],
    depth2d<float> roadSampler [[texture(2)]])
{
    return half4(ndRefractRoad(in, colorSampler, depthSampler, roadSampler));
}

// Threshold before downsampling so a bright, one-pixel stroke still blooms.
// Saturated red brake lights can qualify even with a small luminance weight.
// Each full-resolution texel contributes to just one quarter-size texel.
fragment half4 ndBrightPass(NDWaterQuadOut in [[stage_in]],
                            texture2d<float> colorSampler [[texture(0)]])
{
    constexpr sampler nearestLight(coord::normalized, address::clamp_to_edge, filter::nearest);
    float2 texel = 1.0 / float2(colorSampler.get_width(), colorSampler.get_height());
    float3 sum = 0.0;
    for (int y = 0; y < 4; ++y) {
        for (int x = 0; x < 4; ++x) {
            float2 uv = in.uv + (float2(x, y) - 1.5) * texel;
            float3 c = colorSampler.sample(nearestLight, uv).rgb;
            float peak = max(c.r, max(c.g, c.b));
            float luminance = dot(c, float3(0.2126, 0.7152, 0.0722));
            float energy = max(luminance, 0.52 * peak);
            float amount = max(energy - 1.65, 0.0) / max(energy, 0.001);
            sum += c * min(amount, 8.0 / max(peak, 0.001));
        }
    }
    return half4(half3(sum / 16.0), 1.0h);
}

// Separable Gaussian on the quarter-size bright image. Bilinear filtering
// folds each adjacent pair of weights into one sample per direction.
half4 ndGlowBlur(texture2d<float> image, float2 uv, float2 axis)
{
    float3 v = image.sample(ndScreenSampler, uv).rgb * 0.227027;
    v += (image.sample(ndScreenSampler, uv + axis * 1.384615).rgb +
          image.sample(ndScreenSampler, uv - axis * 1.384615).rgb) * 0.316216;
    v += (image.sample(ndScreenSampler, uv + axis * 3.230769).rgb +
          image.sample(ndScreenSampler, uv - axis * 3.230769).rgb) * 0.070270;
    return half4(half3(v), 1.0h);
}

fragment half4 ndBlurX(NDWaterQuadOut in [[stage_in]],
                       texture2d<float> colorSampler [[texture(0)]])
{
    return ndGlowBlur(colorSampler, in.uv, float2(1.0 / float(colorSampler.get_width()), 0.0));
}

fragment half4 ndBlurY(NDWaterQuadOut in [[stage_in]],
                       texture2d<float> colorSampler [[texture(0)]])
{
    return ndGlowBlur(colorSampler, in.uv, float2(0.0, 1.0 / float(colorSampler.get_height())));
}

half4 ndNightOutput(float4 source, float3 bloom)
{
    float3 color = source.rgb + 0.20 * bloom;
    // Roll off the brightest highlights while preserving dim street tones.
    float3 excess = max(color - 0.70, 0.0);
    float3 mapped = min(color, 0.70) + 0.30 * excess / (0.30 + excess);
    return half4(half3(mapped), half(source.a));
}

#include "AirSlices.h"

// Matching the unmodified perspective cameras' 0.08 and 500 m clip planes.
// In the marched interval the smaller depth is near-weighted in both Z modes.
static float ndAirDepth(float raw) {
    return 40.0 / (0.08 + min(raw, 1.0 - raw) * 499.92);
}

static float4 ndAirSlice(texture2d<float> slices, float2 pixel, uint index, float2 size, float2 strideUV) {
    float2 origin = float2(index % 8, index / 8) * size;
    return slices.sample(ndScreenSampler, (origin + pixel) * strideUV, level(0.0));
}

// Interleaved gradient noise jitters the first sample and stratifies all
// subsequent steps. Keep the pattern stable instead of flickering each frame.
fragment half4 ndAirMarch(NDWaterQuadOut in [[stage_in]],
                          depth2d<float> depthSampler [[texture(0)]],
                          texture2d<float> slices [[texture(1)]]) {
    constexpr sampler nearestZ(coord::normalized, address::clamp_to_edge, filter::nearest);
    float stop = ndAirDepth(depthSampler.sample(nearestZ, in.uv));
    if (stop <= 3.5) return half4(0);
    float jitter = fract(52.982 * fract(dot(floor(in.position.xy), float2(0.06711056, 0.00583715))));
    float2 dimensions = float2(slices.get_width(), slices.get_height());
    float2 size = floor(dimensions / 8.0);
    float2 pixel = clamp(in.uv * size, float2(0.5), size - 0.5);
    float2 strideUV = 1.0 / dimensions;
    float4 previous = ndAirSlice(slices, pixel, 0, size, strideUV);
    float z = ndSliceZ(0.0), transmission = 1.0;
    float3 scattered = 0.0;
    for (uint i = 1; i < 64 && z < stop; ++i) {
        float nextZ = ndSliceZ(float(i));
        float stepLength = min(stop, nextZ) - z;
        float4 next = ndAirSlice(slices, pixel, i, size, strideUV);
        // Gather the local lights at z + jitter * stepLength. The final
        // partial segment ends exactly at the nearest opaque surface.
        float4 medium = mix(previous, next, jitter * stepLength / (nextZ - z));
        float opticalDepth = medium.a * stepLength;
        scattered += transmission * medium.rgb * stepLength * exp(-0.5 * opticalDepth);
        transmission *= exp(-opticalDepth);
        previous = next;
        z = nextZ;
    }
    return half4(half3(scattered), half(1.0 - transmission));
}

// Bilateral reconstruction. A distant illuminated wall must never leak
// across the silhouette of the player, the curb or nearby traffic.
static float3 ndCompositeAir(float3 color, float2 uv, depth2d<float> depthSampler,
                             texture2d<float> airSampler) {
    constexpr sampler pointZ(coord::normalized, address::clamp_to_edge, filter::nearest);
    // Sky and geometry beyond the last slice share a complete ray.
    // Treat them alike so distant cables still receive the full haze.
    float z = min(ndAirDepth(depthSampler.sample(pointZ, uv)), ndSliceZ(63.0));
    if (z <= 3.5) return color;
    float2 size = float2(airSampler.get_width(), airSampler.get_height());
    float2 q = uv * size - 0.5;
    float2 f = fract(q);
    float4 sum = 0.0;
    float total = 0.0;
    for (uint i = 0; i < 4; ++i) {
        float2 stepUV = float2(i & 1, i >> 1);
        float2 tap = (floor(q) + stepUV + 0.5) / size;
        float sampleZ = min(ndAirDepth(depthSampler.sample(pointZ, tap)), ndSliceZ(63.0));
        float2 weight = mix(1.0 - f, f, stepUV);
        float agreement = abs(sampleZ - z) / max(0.6, 0.08 * z);
        float w = weight.x * weight.y / (1.0 + agreement * agreement * 4.0);
        sum += airSampler.sample(pointZ, tap) * w;
        total += w;
    }
    // When a subpixel edge misses all four taps, suppress light
    // leakage on nearby objects, then ease out that guard in the distance.
    float floorWeight = mix(0.008, 0.00001, smoothstep(18.0, 55.0, z));
    float4 medium = sum / max(total, floorWeight);
    return color * (1.0 - medium.a) + medium.rgb;
}

fragment half4 ndBlack() { return half4(0); }

fragment half4 ndNightDry(NDWaterQuadOut in [[stage_in]],
                          texture2d<float> colorSampler [[texture(0)]],
                          depth2d<float> depthSampler [[texture(1)]],
                          texture2d<float> airSampler [[texture(2)]],
                          texture2d<float> bloomSampler [[texture(3)]]) {
    float4 source = colorSampler.sample(ndScreenSampler, in.uv);
    source.rgb = ndCompositeAir(source.rgb, in.uv, depthSampler, airSampler);
    return ndNightOutput(source, bloomSampler.sample(ndScreenSampler, in.uv).rgb);
}

fragment half4 ndNightWet(NDWaterQuadOut in [[stage_in]],
                          texture2d<float> colorSampler [[texture(0)]],
                          depth2d<float> depthSampler [[texture(1)]],
                          depth2d<float> roadSampler [[texture(2)]],
                          texture2d<float> airSampler [[texture(3)]],
                          texture2d<float> bloomSampler [[texture(4)]]) {
    float4 source = ndRefractRoad(in, colorSampler, depthSampler, roadSampler);
    source.rgb = ndCompositeAir(source.rgb, in.uv, depthSampler, airSampler);
    return ndNightOutput(source, bloomSampler.sample(ndScreenSampler, in.uv).rgb);
}
