#include <metal_stdlib>
using namespace metal;

// Same stage interface as ndWaterQuad. All textures stay linear until
// SceneKit writes the display target after the final pass.
struct FilmIn {
    float4 position [[position]];
    float2 uv;
    float time;
};

constexpr sampler filmLinear(coord::normalized, address::clamp_to_edge, filter::linear);
constexpr sampler filmPoint(coord::normalized, address::clamp_to_edge, filter::nearest);

fragment half4 ndShutterTransform(float4 position [[position]],
                                  constant float4x4 &pose [[buffer(0)]]) {
    return half4(pose[uint(position.x) & 3]);
}

// RG is shutter displacement in pixels, B is a foreground holdout and
// A is eye-space distance. The latter two stop sampling across silhouettes.
fragment half4 ndVelocity(FilmIn in [[stage_in]],
                          depth2d<float> depthSampler [[texture(0)]],
                          depth2d<float> playerSampler [[texture(1)]],
                          texture2d<float> poseSampler [[texture(2)]]) {
    float4 x = poseSampler.read(uint2(0,0));
    if (x.w <= 0.0) return half4(0);
    float raw = depthSampler.sample(filmPoint, in.uv);
    float body = playerSampler.sample(filmPoint, in.uv);
    float nearZ = min(raw, 1.0 - raw);
    float carZ = min(body, 1.0 - body);
    if (carZ > 0.000001 && carZ >= nearZ * 0.998)
        return half4(0, 0, 1, 0);

    // Reproject the scene hit through the previous view, including yaw,
    // pitch and camera transitions. The game uses 0.08/500 m clip planes.
    float z = 40.0 / (0.08 + nearZ * 499.92);
    float4 y = poseSampler.read(uint2(1,0));
    float4 r = poseSampler.read(uint2(2,0));
    float3 origin = poseSampler.read(uint2(3,0)).xyz;
    float2 size = float2(depthSampler.get_width(), depthSampler.get_height());
    float2 axis = size / (r.w > 0.5 ? size.x : size.y);
    float2 ndc = (in.uv - 0.5) * float2(2.0, -2.0);
    float2 xy = ndc * axis * x.w * z;
    float3 old = float3(xy, -z) + origin + x.xyz * xy.x + y.xyz * xy.y - r.xyz * z;
    float2 oldNDC = old.xy / (axis * max(0.001, -old.z * (x.w + y.w)));
    float2 delta = (oldNDC - ndc) * float2(0.5, -0.5) * size;
    float pixels = length(delta);
    delta *= min(1.0, size.y * 0.034 / max(0.001, pixels));
    return half4(half2(delta), 0.0h, half(z));
}

// Rendered using the same queue and camera projection as the main scene.
fragment half4 ndExposurePair(float4 pixel [[position]],
                              constant float2 &size [[buffer(0)]],
                              texture2d<float> early [[texture(0)]],
                              texture2d<float> middle [[texture(1)]]) {
    float2 uv = pixel.xy / size;
    float3 a = early.sample(filmLinear, uv).rgb;
    float3 b = middle.sample(filmLinear, uv).rgb;
    return half4(half3((a + b) * 0.5), 1.0h);
}

// Camera subframes contain the environment only. Retain the exact current
// car and stationary details, including the horizon, at native resolution.
fragment half4 ndExpose(FilmIn in [[stage_in]],
                        texture2d<float> colorSampler [[texture(0)]],
                        texture2d<float> pairSampler [[texture(1)]],
                        texture2d<float> velocitySampler [[texture(2)]]) {
    float4 now = colorSampler.sample(filmPoint, in.uv);
    float4 velocity = velocitySampler.sample(filmPoint, in.uv);
    float amount = smoothstep(0.55, 2.6, length(velocity.xy));
    if (velocity.z > 0.5 || amount == 0.0) return half4(now);
    float4 pair = pairSampler.sample(filmLinear, in.uv);
    now.rgb = mix(now.rgb, pair.rgb, pair.a * amount * (2.0 / 3.0));
    return half4(now);
}

// Use the peak of the original 4x4 footprint, not the softened bloom.
fragment half4 ndStreakCore(FilmIn in [[stage_in]], texture2d<float> colorSampler [[texture(0)]]) {
    float2 stepUV = float2(1.0 / float(colorSampler.get_width()), 0);
    float3 sum = 0.0;
    for (int i = -4; i <= 4; ++i) {
        float4 tap = colorSampler.sample(filmPoint, in.uv + float(i) * stepUV);
        float weight = (5.0 - float(abs(i))) / 25.0;
        sum += tap.rgb * weight * smoothstep(3.2, 6.8, tap.a);
    }
    return half4(half3(sum), 0.0h);
}

fragment half4 ndLightStreak(FilmIn in [[stage_in]], texture2d<float> colorSampler [[texture(0)]]) {
    float2 stepUV = float2(5.0 / float(colorSampler.get_width()), 0);
    float3 sum = 0.0;
    for (int i = -5; i <= 5; ++i) {
        float w = (6.0 - float(abs(i))) / 36.0;
        sum += colorSampler.sample(filmLinear, in.uv + float(i) * stepUV).rgb * w;
    }
    return half4(half3(sum), 0.0h);
}

// Narrow edge filter for stationary surfaces and the sharp player layer.
// Use compressed luma so HDR sources cannot wash out adjacent dark pixels.
static float ndEdgeLuma(float3 rgb) {
    float y = max(0.0, dot(rgb, float3(0.21, 0.72, 0.07)));
    return sqrt(y / (1.0 + y));
}

static float4 ndSmoothEdges(float2 uv, texture2d<float> image, float4 center) {
    float2 px = 1.0 / float2(image.get_width(), image.get_height());
    float nw = ndEdgeLuma(image.sample(filmPoint, uv - px, level(0.0)).rgb);
    float ne = ndEdgeLuma(image.sample(filmPoint, uv + float2(px.x, -px.y), level(0.0)).rgb);
    float sw = ndEdgeLuma(image.sample(filmPoint, uv + float2(-px.x, px.y), level(0.0)).rgb);
    float se = ndEdgeLuma(image.sample(filmPoint, uv + px, level(0.0)).rgb);
    float mid = ndEdgeLuma(center.rgb);
    float lo = min(mid, min(min(nw, ne), min(sw, se)));
    float hi = max(mid, max(max(nw, ne), max(sw, se)));
    if (hi - lo < max(0.038, 0.13 * hi)) return center;
    float2 dir = float2((sw + se) - (nw + ne), (nw + sw) - (ne + se));
    float scale = min(abs(dir.x), abs(dir.y)) + 0.03125 * (nw + ne + sw + se) + 0.008;
    float2 along = clamp(dir / scale, -5.0, 5.0) * px;
    float3 a = image.sample(filmLinear, uv - along / 6.0, level(0.0)).rgb;
    float3 b = image.sample(filmLinear, uv + along / 6.0, level(0.0)).rgb;
    float3 filtered = 0.5 * (a + b);
    float value = ndEdgeLuma(filtered);
    if (value < lo || value > hi || abs(value - mid) > 0.24) return center;
    return float4(mix(center.rgb, filtered, 0.81), center.a);
}

// Symmetric, depth-aware shutter. Block *both* directions of color spill:
// zero movement on the car and no contribution from it to passing scenery.
static float4 ndShutterBlur(float2 uv, texture2d<float> image, texture2d<float> velocity,
                            float interval) {
    float4 motion = velocity.sample(filmPoint, uv);
    float4 center = image.sample(filmPoint, uv);
    float2 delta = motion.xy * interval;
    float span = length(delta);
    if (motion.z > 0.5 || span < 0.6) return ndSmoothEdges(uv, image, center);
    float2 size = float2(image.get_width(), image.get_height());
    int pairs = min(7, int(ceil(span * 0.36)));
    float2 strideUV = delta / (size * (2.0 * float(pairs) + 1.0));
    float3 sum = center.rgb;
    float total = 1.0;
    for (int i = 1; i <= pairs; ++i) {
        for (int side = -1; side <= 1; side += 2) {
            float2 tap = uv + float(i * side) * strideUV;
            float4 neighbor = velocity.sample(filmLinear, tap, level(0.0));
            if (neighbor.z > 0.0001) continue;
            float difference = abs(neighbor.w - motion.w) / max(0.25, motion.w);
            float weight = 1.0 - smoothstep(0.08, 0.32, difference);
            sum += image.sample(filmLinear, tap, level(0.0)).rgb * weight;
            total += weight;
        }
    }
    return float4(sum / total, center.a);
}

static float ndFilmNoise(uint2 pixel, uint time) {
    uint n = pixel.x * 1664525u + pixel.y * 1013904223u + time * 747796405u;
    n = (n ^ (n >> 16)) * 2246822519u;
    n = (n ^ (n >> 13)) * 3266489917u;
    n ^= n >> 16;
    return (float(n & 65535u) - float(n >> 16)) / 65535.0;
}

static half4 ndFilmGrade(FilmIn in, float4 source, float3 streak) {
    float3 c = max(source.rgb + 0.065 * streak, 0.0);
    float3 weights = float3(0.2126, 0.7152, 0.0722);
    float luma = dot(c, weights);
    float cold = 1.0 - smoothstep(0.025, 0.18, luma);
    float warm = smoothstep(0.24, 0.94, luma);
    c *= 1.0 + cold * float3(-0.052, 0, 0.084) + warm * float3(0.075, 0.008, -0.086);
    // A black point, gently increasing midtone contrast and an asymptotic
    // shoulder. Tint is multiplicative so black stays neutral.
    c *= max(0.0, luma - 0.00185) / max(0.0001, luma);
    c = c * (1.08 + 2.6 * c) / (1.0 + c * (1.1 + 2.6 * c));
    float2 p = 2.0 * in.uv - 1.0;
    c *= 1.0 - 0.175 * smoothstep(0.32, 1.95, dot(p,p));
    float y = saturate(dot(c, weights));
    float grain = ndFilmNoise(uint2(in.position.xy), uint(floor(in.time * 24.0)));
    c += grain * 0.016 * sqrt(y) * (1.0 - y);
    return half4(half3(saturate(c)), half(source.a));
}

fragment half4 ndFilmLive(FilmIn in [[stage_in]],
                          texture2d<float> colorSampler [[texture(0)]],
                          texture2d<float> velocitySampler [[texture(1)]],
                          texture2d<float> streakSampler [[texture(2)]]) {
    float4 source = ndShutterBlur(in.uv, colorSampler, velocitySampler, 1.0);
    return ndFilmGrade(in, source, streakSampler.sample(filmLinear, in.uv).rgb);
}

fragment half4 ndFilmCapture(FilmIn in [[stage_in]],
                             texture2d<float> colorSampler [[texture(0)]],
                             texture2d<float> velocitySampler [[texture(1)]],
                             texture2d<float> streakSampler [[texture(2)]]) {
    // Fill only the short interval between the three exposure samples.
    float4 source = ndShutterBlur(in.uv, colorSampler, velocitySampler, 1.0 / 3.0);
    return ndFilmGrade(in, source, streakSampler.sample(filmLinear, in.uv).rgb);
}
