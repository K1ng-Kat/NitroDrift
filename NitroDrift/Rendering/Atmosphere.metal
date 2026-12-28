#include <metal_stdlib>
using namespace metal;

// The same cells and source records drive surface lighting, the illuminated
// medium and the individual drops. Positions and distances are in metres.
struct AirFrame {
    float4x4 viewProjection;
    float4x4 inverseView;
    float4 viewport; // width, height, elapsed time, rain
    float mode;
};

static float ndAirHash(float3 p) {
    p = fract(p * float3(0.1031, 0.1030, 0.0973));
    p += dot(p, p.yzx + 33.33);
    return fract((p.x + p.y) * p.z);
}

static float ndMistNoise(float3 p) {
    float3 cell = floor(p), t = fract(p);
    t = t * t * (3.0 - 2.0 * t);
    float3 x = float3(1,0,0), y = float3(0,1,0), z = float3(0,0,1);
    float low = mix(mix(ndAirHash(cell), ndAirHash(cell+x), t.x),
                    mix(ndAirHash(cell+y), ndAirHash(cell+x+y), t.x), t.y);
    float high = mix(mix(ndAirHash(cell+z), ndAirHash(cell+x+z), t.x),
                     mix(ndAirHash(cell+y+z), ndAirHash(cell+x+y+z), t.x), t.y);
    return mix(low, high, t.z);
}

static float3 ndIncidentLight(float3 p, float3 ray, texture2d<float> fixtures,
                              texture2d<float> vehicles) {
    if (p.y > 13.0 || max(abs(p.x), abs(p.z)) >= 512.0) return 0.0;
    float3 energy = 0.0;
    uint2 cell = uint2((p.xz + 512.0) * 0.25);
    cell.x *= 2;
    for (uint k = 0; k < 2; ++k) {
        float4 ids = fixtures.read(cell + uint2(k, 0));
        for (uint j = 0; j < 4; ++j) {
            if (ids[j] < 1.0) break;
            uint id = uint(ids[j]) - 1;
            uint2 addr = uint2((id % 128) * 4, 256 + id / 128);
            float4 center = fixtures.read(addr);
            float3 d = center.xyz - p;
            float4 axis = fixtures.read(addr + uint2(2, 0));
            d.xz -= axis.xy * clamp(dot(d.xz, axis.xy), -axis.z, axis.z);
            float d2 = dot(d, d);
            if (d2 > 115.0) continue;
            float4 bulb = fixtures.read(addr + uint2(1, 0));
            if (bulb.w == 3.0 || bulb.w == 4.0) {
                // A narrow hot core and a wider penumbra beneath the arm.
                float radius = 0.26 + max(0.0, d.y) * (bulb.w == 3.0 ? 0.43 : 0.36);
                float rho = length(d.xz) / radius;
                float cone = 1.0 - smoothstep(0.56, 1.0, rho);
                cone += 0.42 * (1.0 - smoothstep(0.0, 0.52, rho));
                cone *= smoothstep(-0.08, 0.22, d.y);
                float pool = cone * (bulb.w == 3.0 ? 120.0 : 10.0) / (5.5 + d2);
                energy += bulb.rgb * (pool + 0.72 / (0.35 + 2.5 * d2)) * (1.0 - smoothstep(82.0, 115.0, d2));
            } else if (d2 < 28.0) {
                float fade = 1.0 - smoothstep(2.0, 28.0, d2);
                if (bulb.w == 1.0) {
                    float3 tint = bulb.rgb / max(0.001, max(bulb.r, max(bulb.g, bulb.b)));
                    if (tint.b > tint.g && tint.g > tint.r) tint.g = 0.34 + 0.44 * tint.g;
                    if (tint.r > tint.g && tint.b > tint.g) tint.b = max(tint.b, 0.47);
                    energy += (tint + 0.018) * fade * 2.7 / (0.82 + d2);
                } else {
                    energy += bulb.rgb * fade * 0.36 / (1.35 + d2);
                }
            }
        }
        if (ids.w == 0.0) break;
    }

    if (p.y < 4.0) {
        float4 ids = vehicles.read(uint2((p.xz + 512.0) / 16.0));
        for (uint i = 0; i < 4; ++i) {
            if (ids[i] == 0.0) break;
            uint id = uint(ids[i]) - 1;
            float4 car = vehicles.read(uint2(id, 64));
            float2 delta = p.xz - car.xy;
            float f = dot(delta, car.zw);
            if (f < 1.9) continue;
            float4 lens = vehicles.read(uint2(id, 65));
            float z = f - lens.z;
            if (z < 0.0 || z > lens.w) continue;
            float side = dot(delta, float2(-car.w, car.z));
            // Paired, dipped elliptic beams, following each vehicle's yaw.
            float2 dx = (side + float2(-lens.x, lens.x)) / (0.20 + 0.158 * z);
            float dy = (p.y - lens.y + 0.033 * z) / (0.14 + 0.090 * z);
            float2 lobes = 1.0 - smoothstep(float2(0.04), float2(1.0), dx * dx + dy * dy);
            float phase = 0.76 + 0.95 * saturate(-dot(ray.xz, car.zw));
            float beam = (lobes.x + lobes.y) * phase * (1.0 - smoothstep(4.0, lens.w, z));
            energy += float3(0.64, 0.83, 1.0) * beam * 5.8 / (1.0 + 0.014 * z * z);
        }
    }
    return energy;
}

// Each tile holds one camera-aligned slice of the illumination volume.
// The half-resolution march interpolates this field at each jittered step.
vertex float4 ndVolumeVertex(uint id [[vertex_id]]) {
    return float4(id == 1 ? 3.0 : -1.0, id == 2 ? 3.0 : -1.0, 0.5, 1.0);
}

#include "AirSlices.h"

fragment half4 ndVolumeFragment(float4 pixel [[position]],
                                constant AirFrame &frame [[buffer(0)]],
                                texture2d<float> fixtures [[texture(0)]],
                                texture2d<float> vehicles [[texture(1)]]) {
    float2 tileSize = floor(frame.viewport.xy / 8.0);
    float2 tile = floor(pixel.xy / tileSize);
    if (any(tile >= 8.0)) return 0.0h;
    float2 uv = pixel.xy / tileSize - tile;
    float z = ndSliceZ(tile.x + tile.y * 8.0);
    float4x4 proj = frame.viewProjection * frame.inverseView;
    float2 xy = (uv * float2(2,-2) + float2(-1,1) + proj[2].xy) / float2(proj[0].x, proj[1].y);
    float3 direction = (frame.inverseView * float4(xy, -1, 0)).xyz;
    float3 p = frame.inverseView[3].xyz + direction * z;
    if (p.y < -0.55 || p.y > 35.0) return 0.0h;
    float lengthScale = length(direction);
    float wet = frame.viewport.w;
    float3 drift = float3(0.39, 0.018, -0.12) * frame.viewport.z;
    float noise = ndMistNoise((p + drift) * float3(0.23, 0.45, 0.23));
    float density = mix(0.00285, 0.00425, wet) * exp2(-max(p.y, 0.0) * 0.185);
    density *= (0.59 + 0.82 * noise) * smoothstep(3.5, 8.0, z);
    density *= lengthScale * (1.0 - smoothstep(120.0, 160.0, z));
    float3 source = ndIncidentLight(p, direction / lengthScale, fixtures, vehicles);
    float3 ambient = float3(0.048, 0.080, 0.146);
    return half4(half3((source * 1.65 + ambient) * density), half(density));
}

struct RainOut {
    float4 position [[position]];
    float2 uv;
    half3 light;
};

// The camera only controls wrapping at the faded outer edge. Rain falls in
// world space so drops cross lamp shafts and vehicle beams as the car moves.
vertex RainOut ndStreakVertex(uint vertexID [[vertex_id]], uint id [[instance_id]],
                              constant AirFrame &frame [[buffer(0)]],
                              texture2d<float> fixtures [[texture(0)]],
                              texture2d<float> vehicles [[texture(1)]]) {
    float3 seed = float3(float(id), float(id) * 0.003, 3.71);
    float3 r = float3(ndAirHash(seed), ndAirHash(seed+8.2), ndAirHash(seed+22.3));
    float speed = 19.0 + 10.0 * ndAirHash(seed+1.72);
    float3 wind = float3(-2.5, -speed, 0.63);
    float3 eye = frame.inverseView[3].xyz;
    float3 p = r * float3(68, 19, 68) + wind * frame.viewport.z;
    p.xz = eye.xz + (fract((p.xz - eye.xz) / 68.0 + 0.5) - 0.5) * 68.0;
    p.y = 0.09 + fract(p.y / 19.0) * 19.0;
    float d = length(p - eye);
    float fade = smoothstep(3.8, 7.5, d) * (1.0 - smoothstep(24.0, 33.0, d));
    fade *= smoothstep(0.10, 0.36, p.y) * (1.0 - smoothstep(15.0, 19.0, p.y));
    RainOut out;
    out.uv = float2((vertexID & 1) ? 1.0 : -1.0, vertexID < 2 ? -1.0 : 1.0);
    out.position = float4(2.0, 2.0, 0.5, 1.0);
    out.light = half3(0);
    if (fade <= 0.0) return out;
    float3 ray = (p-eye) / max(0.01, d);
    float4 a = frame.viewProjection * float4(p, 1);
    float4 b = frame.viewProjection * float4(p - wind * (0.014 + 0.008 * r.y), 1);
    if (min(a.w, b.w) < 0.1 || any(abs(a.xy) > a.w * 1.25)) return out;
    float2 line = (b.xy / b.w - a.xy / a.w) * frame.viewport.xy;
    float2 perp = float2(-line.y, line.x) / max(0.02, length(line));
    float width = clamp(frame.viewport.y * 0.014 / d, 0.80, 1.64);
    out.position = vertexID < 2 ? a : b;
    out.position.xy += perp * out.uv.x * width * 2.0 * out.position.w / frame.viewport.xy;
    float3 sky = frame.mode > 1.5 ? float3(0.032, 0.052, 0.086) : float3(0.12, 0.14, 0.18);
    float3 light = frame.mode > 1.5 ? ndIncidentLight(p, ray, fixtures, vehicles) : float3(0);
    out.light = half3((sky + min(light * 0.58, 2.0)) * fade * (0.58 + 0.62 * r.x));
    return out;
}

fragment half4 ndStreakFragment(RainOut in [[stage_in]]) {
    float taper = (1.0 - abs(in.uv.x)) * (1.0 - in.uv.y * in.uv.y) * (0.82 - 0.18 * in.uv.y);
    return half4(in.light * half(taper), 0.0h);
}
