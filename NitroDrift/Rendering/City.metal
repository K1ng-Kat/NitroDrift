#include <metal_stdlib>
using namespace metal;
#include "LocalLighting.txt"

struct CityVertex {
    float3 position;
    float3 normal;
};

struct CityPart {
    float4 center;
    float4 size;
    float4 tint;
    float4 slope;
};

struct CityVaryings {
    float4 position [[position]];
    float3 local;
    float3 toEye;
    float3 normal;
    float4 sizeKind [[flat]];
    float4 tint [[flat]];
    float distance;
};

vertex CityVaryings ndCityVertex(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
                                device const CityVertex *mesh [[buffer(0)]],
                                device const CityPart *parts [[buffer(1)]],
                                constant float4x4 &mvp [[buffer(2)]],
                                constant float4 &eye [[buffer(3)]],
                                constant float4 &transit [[buffer(4)]]) {
    CityPart part = parts[instanceID];
    CityVertex v = mesh[vertexID];
    float c = cos(part.size.w), s = sin(part.size.w);
    float2x2 rotation(float2(c, -s), float2(s, c));
    CityVaryings out;
    out.local = v.position * part.size.xyz;
    float3 p = out.local;
    p.y += dot(p.xz, part.slope.xy);
    p.xz = rotation * p.xz;
    float3 n = v.normal;
    n.xz = rotation * (n.xz - n.y * part.slope.xy);
    float3 world = p + part.center.xyz;
    // CityPart.Motion. A single shared transform per frame keeps the
    // moving parts in the immutable street and landmark batches.
    if (part.slope.z != 0.0) {
        if (part.slope.z == 4.0) {
            // Keep the area immediately between the high camera and the
            // driver clear when passing underneath a string of lanterns.
            if (abs(eye.y) > 12.5 && abs(eye.y) < 17.5) {
                float2 delta = part.center.xz - eye.xz;
                world = part.center.xyz + p * smoothstep(64.0, 144.0, dot(delta, delta));
            }
        } else if (part.slope.z == 3.0) {
            // Compress only the section buried behind either tunnel wall.
            float street = part.slope.w;
            float dx = street == 300.0 ? transit.z : transit.w;
            world.x = street + clamp(world.x - street + dx, -19.3, 19.3);
        } else {
            float2x2 turn(transit.xy, float2(-transit.y, transit.x));
            float2 pivot = float2(0, part.slope.w);
            if (part.slope.z == 1.0) {
                world.xy = pivot + turn * (world.xy - pivot);
                n.xy = turn * n.xy;
            } else {
                // Orbit just the suspension point so the car stays level.
                world.xy = pivot + turn * (part.center.xy - pivot) + p.xy;
            }
        }
    }
    out.position = mvp * float4(world, 1);
    out.distance = out.position.w;
    out.toEye = eye.xyz - world;
    out.normal = n;
    out.sizeKind = float4(part.size.xyz, part.center.w);
    out.tint = part.tint;
    return out;
}

// Same order as CityPart.Surface. The inputs are sRGB tints, the lighting
// below works in linear space. Each surface supplies a tangent-space slope.
enum CityFinish {
    Steel, Brick, Concrete, Glass, Tower, Shop, Canvas, Sign, Lamp,
    Signal, AirConditioner, Tank, CementTrim, Enamel, Polymer, LightStrip, ClockFace,
    PaperLantern, TrainCar, Gondola
};

struct Finish {
    float3 base;
    float rough;
    float metal;
    float2 slope;
    float3 emission;
};

float cityHash(float2 p) {
    float3 q = fract(p.xyx * float3(0.1031, 0.1030, 0.0973));
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

float cityNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(cityHash(i), cityHash(i + float2(1, 0)), f.x),
               mix(cityHash(i + float2(0, 1)), cityHash(i + 1.0), f.x), f.y);
}

// Ray from the window into a room in metres. The first plane hit supplies
// actual parallax on the side walls, ceiling, floor and back wall.
float3 roomRadiance(float2 window, float2 aperture, float3 ray, float seed, float lights, bool shop, float tenant = -1.0) {
    float3 room = float3(aperture + float2(0.55, 0.65), shop ? 5.6 : 3.2 + 1.5 * seed);
    float3 start = float3(0.5 * room.xy + window, 0);
    float3 target = step(float3(0), ray) * room;
    float3 travel = abs(target - start) / max(abs(ray), float3(0.0001));
    float t = min(travel.x, min(travel.y, travel.z));
    float3 hit = (start + ray * t) / room;
    float3 tint = mix(float3(0.56, 0.74, 1.0), float3(1.0, 0.71, 0.41), step(0.28, fract(seed * 5.1)));
    float power = mix(0.055, 0.14 + 0.75 * lights, step(0.53, seed));
    if (shop) power = 0.23 + 0.52 * lights;
    if (lights > 0.99) {
        if (shop) {
            power = 1.48;
        } else {
            // Stable per apartment. Leave the unoccupied rooms dark.
            power = seed >= 2.0 / 3.0 ? 1.25 + 1.15 * fract(39.7 * seed) : 0.009;
            tint = mix(float3(0.42, 0.69, 1.0), float3(1.0, 0.60, 0.265), step(0.26, fract(seed * 19.0)));
        }
    }
    if (shop) {
        // Far wall and side shelves use the actual first plane hit. A
        // second intersection closer to the glass gives the counter and
        // hanging lights their own parallax.
        float u = t == travel.x ? hit.z : hit.x;
        float bay = fract(seed * 5.71);
        bool garage = tenant == 0.0 || tenant == 2.0 || tenant == 5.0 || tenant == 12.0;
        bool cafe = tenant == 1.0 || tenant == 3.0 || tenant == 7.0 || tenant == 10.0
                 || tenant == 13.0 || tenant == 14.0;
        bool gallery = !cafe && !garage && tenant != 6.0;
        if (cafe) tint = mix(float3(1.0, 0.45, 0.17), float3(1.0, 0.77, 0.50), seed);
        if (garage) tint = float3(0.46, 0.69, 0.97);
        if (gallery) tint = mix(float3(0.29, 0.56, 1.0), float3(1.0, 0.19, 0.38), fract(tenant * 0.58));
        float2 tiles = float2(u * (bay < 0.5 ? 13.0 : 20.0), hit.y * (bay < 0.5 ? 5.0 : 7.0));
        float2 local = fract(tiles);
        float stock = cityHash(floor(tiles) + seed);
        float3 roomColor = tint * (0.085 + 0.36 * smoothstep(0.18, 0.95, hit.y));
        if (t == travel.y) {
            float2 lamps = abs(fract(hit.xz * float2(2.0, 4.0)) - 0.5);
            float down = 1.0 - smoothstep(0.036, 0.133, length(lamps));
            roomColor = tint * (ray.y > 0.0 ? 0.085 + 3.0 * down : 0.05);
        } else if (garage) {
            // Service bays with louvred doors, a safety stripe and strip lights.
            float slot = abs(fract(u * 4.0) - 0.5);
            float slat = smoothstep(0.1, 0.95, fract(hit.y * 17.0));
            roomColor = tint * (0.025 + 0.085 * slat);
            if (abs(hit.y - 0.43) < 0.033) roomColor = float3(0.86, 0.16, 0.03);
            if (slot > 0.405) roomColor *= 0.17;
            if (slot > 0.46 && abs(hit.y - 0.57) < 0.26) roomColor = tint * 1.55;
            if (abs(hit.y - 0.835) < 0.024) roomColor = tint * 1.75;
        } else if (gallery) {
            // Framed backlit prints separated by dark timber wall panels.
            float2 at = float2(fract(3.0 * u), hit.y);
            float2 frame = abs(at - float2(0.5, 0.535));
            roomColor = tint * (0.028 + 0.09 * step(0.77, hit.y));
            if (frame.x < 0.37 && frame.y < 0.253) {
                float2 disc = (at - float2(0.5, 0.56)) * float2(0.64, 1.0);
                float ink = 1.0 - smoothstep(0.155, 0.17, length(disc));
                float band = step(0.62, fract(at.y * 15.0 + seed));
                float sun = ink * mix(band, 1.0, step(0.56, at.y));
                roomColor = mix(0.18 * tint, float3(1.0, 0.53, 0.13), sun);
                if (frame.x > 0.33 || frame.y > 0.237) roomColor = tint * 1.15;
            }
        } else if (hit.y < 0.71 && (!cafe || (bay < 0.32 && hit.y > 0.39))) {
            float item = step(0.18, stock) * step(local.y, 0.3 + stock * 0.55)
                       * step(abs(local.x - 0.5), 0.24 + 0.16 * stock);
            float3 label = mix(float3(0.11, 0.32, 0.38), float3(0.96, 0.32, 0.095), fract(stock * 16.0));
            label *= 0.6 + 0.64 * step(0.55, fract(local.y * 2.4));
            roomColor = tint * mix(float3(0.32 + 0.15 * local.y), label, item);
            if (local.y < 0.18) roomColor = tint * (local.y < 0.061 ? 0.85 : 0.028);
            if (hit.y < 0.18) roomColor *= 0.15;
        } else {
            float2 menu = abs(float2(fract(u * 3.0), hit.y) - float2(0.5, 0.62));
            if (menu.x < 0.43 && menu.y < 0.18) {
                float type = step(0.74, fract(hit.y * 27.0)) * step(menu.x, 0.33);
                roomColor = tint * (0.036 + type * 0.65);
            }
        }
        roomColor *= 0.7 + 0.3 * sin(3.14159 * u);
        float display = (0.34 + 0.36 * bay) / max(ray.z, 0.001);
        if (display < t && !garage && !gallery) {
            float2 front = (start.xy + ray.xy * display) / room.xy;
            float cord = abs(fract(front.x * 2.0) - 0.5);
            float h = 0.65 + 0.12 * bay;
            if (cord < 0.007 && front.y > h) roomColor *= 0.07;
            if (cord < 0.105 && abs(front.y - h) < 0.055 - cord * 0.29)
                roomColor = tint * (front.y < h - 0.017 ? 3.4 : 0.065);
            if (front.y < 0.353 && (cafe || bay > 0.4)) {
                float slat = step(0.14, fract(front.x * 33.0));
                roomColor = tint * (front.y > 0.333 ? 0.9 : 0.036 + slat * 0.055);
            }
        }
        float falloff = 0.46 + 0.51 * smoothstep(0.12, 0.78, hit.y);
        return roomColor * power * falloff * (0.48 + 0.67 * seed);
    }
    float value = 0.68;
    if (t == travel.y) {
        float2 d = abs(hit.xz - 0.5);
        bool panel = d.x < 0.31 && d.y < 0.085;
        value = ray.y > 0.0 ? (panel ? 2.3 : 0.55) : 0.18;
    } else {
        float u = t == travel.x ? hit.z : hit.x;
        if (t == travel.x) value *= 0.74;
        if (fract(seed * 7.0) < 0.3) {
            // Shelves with merchandise and a recessed toe kick.
            float2 shelf = float2(u * 11.0, hit.y * 5.0);
            float stock = cityHash(floor(shelf) + seed);
            if (hit.y < 0.75) value *= fract(shelf.y) < 0.12 ? 0.12 : 0.3 + stock * 0.6;
        } else {
            float2 frame = abs(float2(u, hit.y) - float2(0.45, 0.56));
            if (frame.x < 0.2 && frame.y < 0.16) value *= 0.25;
            if (hit.y < 0.22) value *= 0.32;
        }
        value *= 0.74 + 0.26 * sin(3.14159 * u);
    }
    return tint * (value * power * (1.0 - 0.27 * hit.z));
}

// GGX distribution, correlated Smith visibility and Schlick Fresnel.
// The low-frequency sky / ground reflection approximates the scene probe.
float3 cityBRDF(Finish mat, float3 n, float3 v, float mode) {
    float3 l = normalize(float3(-0.56, 0.96, 0.71));
    float3 h = (v + l) / max(0.0001, length(v + l));
    float nv = clamp(dot(n, v), 0.001, 1.0);
    float nl = max(dot(n, l), 0.0);
    float nh = max(dot(n, h), 0.0);
    float vh = saturate(dot(v, h));
    float a = mat.rough * mat.rough;
    float a2 = a * a;
    float den = nh * nh * (a2 - 1.0) + 1.0;
    float distribution = a2 / max(3.14159 * den * den, 0.000001);
    float gv = nl * sqrt(nv * nv * (1.0 - a2) + a2);
    float gl = nv * sqrt(nl * nl * (1.0 - a2) + a2);
    float visibility = 0.5 / max(gv + gl, 0.0001);
    float3 f0 = mix(float3(0.04), mat.base, mat.metal);
    float3 f = f0 + (1.0 - f0) * pow(1.0 - vh, 5.0);
    float3 diffuse = mat.base * (1.0 - mat.metal);
    float3 direct = mode < 0.5 ? float3(5.1, 4.7, 4.1) : mode < 1.5 ? float3(5.6, 2.65, 1.28) : float3(0.41, 0.53, 0.87);
    float3 sky = mode < 0.5 ? float3(0.52, 0.71, 0.96) : mode < 1.5 ? float3(0.45, 0.4, 0.54) : float3(0.045, 0.068, 0.145);
    float3 reflection = reflect(-v, n);
    float horizon = smoothstep(-0.22 - a, 0.45 + a, reflection.y);
    float3 env = mix(sky * 0.22, sky, horizon);
    if (mode > 0.5 && mode < 1.5) {
        env += float3(0.48, 0.22, 0.08) * (1.0 - smoothstep(0.0, 0.26, abs(reflection.y)));
    }
    float3 fresnel = f0 + (max(float3(1.0 - mat.rough), f0) - f0) * pow(1.0 - nv, 5.0);
    float3 bounce = sky * (0.8 + n.y * 0.2) * diffuse * (1.0 - fresnel);
    return nl * direct * ((1.0 - f) * diffuse / 3.14159 + f * distribution * visibility)
         + bounce + env * fresnel * (1.0 - 0.58 * a) + mat.emission;
}

fragment half4 ndCityFragment(CityVaryings in [[stage_in]],
                              constant float4 &lighting [[buffer(0)]],
                              constant float4 &eye [[buffer(1)]],
                              texture2d<float> signs [[texture(0)]],
                              texture2d<float> fixtures [[texture(1)]],
                              texture2d<float> vehicles [[texture(2)]]) {
    constexpr sampler signSampler(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float3 n = normalize(in.normal);
    float3 v = normalize(in.toEye);
    float3 tangent = normalize(cross(abs(n.y) < 0.99 ? float3(0, 1, 0) : float3(0, 0, 1), n));
    float3 up = cross(n, tangent);
    float3 size = in.sizeKind.xyz;
    float3 p = in.local;
    float3 uv = p / size;
    int kind = int(in.sizeKind.w + 0.5);
    float param = floor(in.tint.w + 0.5);
    bool front = abs(uv.z) > 0.4999;
    float width = front ? size.x : size.z;
    float x = front ? p.x * sign(p.z) : -p.z * sign(p.x);
    float y = p.y + 0.5 * size.y;
    float2 st = abs(n.y) > 0.7 ? p.xz : float2(x, y);
    float mode = lighting.x;
    bool night = mode > 1.5;
    float glow = mode < 0.5 ? 0.08 : mode < 1.5 ? 0.48 : 1.0;
    float pixel = max(0.001, max(length(dfdx(st)), length(dfdy(st))));
    float detail = 1.0 - smoothstep(0.025, 0.14, pixel);
    float2 grit = float2(cityHash(floor(st * 39.0)), cityHash(floor(st * 46.0) + 17.0)) - 0.5;
    grit *= detail;
    float3 pigment = in.tint.rgb * in.tint.rgb;
    Finish mat;
    mat.base = pigment;
    mat.metal = 0.0;
    mat.emission = float3(0);
    mat.rough = 0.46;
    mat.slope = grit * 0.045;

    if (kind >= Brick && kind <= Tower && abs(n.y) < 0.5) {
        bool modern = kind >= Glass;
        float bays = max(1.0, floor(width / (modern ? 2.45 : 3.55) + 0.5));
        float2 pitch = float2(width / bays, kind == Tower ? 3.4 : 3.2);
        float2 grid = float2(x + width * 0.5, y) / pitch;
        float2 cell = floor(grid);
        float2 pane = (fract(grid) - 0.5) * pitch;
        float2 span = (modern ? float2(0.47, 0.39) : kind == Brick ? float2(0.26, 0.32) : float2(0.32, 0.36)) * pitch;
        float2 edge = span - abs(pane);
        float seed = cityHash(cell + param);
        if (night) {
            float face = dot(round(n.xz), float2(17.0, 71.0));
            seed = cityHash(cell + float2(param + face, 2.17 * param - face));
        }
        float border = min(edge.x, edge.y);
        float bar = min(abs(pane.x), abs(pane.y - 0.15 * pitch.y));
        if (border > -0.065 && (border < 0.055 || bar < 0.035)) {
            // Extruded frame rims and crossbars, including the bevel normal.
            mat.base = float3(0.064, 0.079, 0.098);
            mat.metal = 0.76;
            mat.rough = 0.29;
            float2 rim = edge.x < edge.y ? float2(sign(pane.x), 0) : float2(0, sign(pane.y));
            mat.slope = grit * 0.025 + rim * (border < 0.055 ? -0.34 * sign(border) : 0.08);
        } else if (border > 0.0) {
            float3 ray = float3(-dot(tangent, v), -dot(up, v), max(dot(n, v), 0.001));
            float3 room = roomRadiance(pane, 2.0 * span, ray, seed, glow, false);
            // Some bays have a partly lowered shade in front of the room.
            float blind = fract(seed * 11.0);
            if (blind > 0.68 && pane.y > span.y * (2.7 - 2.6 * blind)) {
                float slats = 0.88 + 0.12 * detail * sin(pane.y * 99.0);
                float shade = night && seed < 2.0 / 3.0 ? 0.05 : 1.0;
                room = mix(room, float3(0.13, 0.14, 0.15) * slats * shade, 0.76);
            }
            float transmission = 0.96 * (1.0 - pow(1.0 - saturate(ray.z), 5.0));
            mat.base = float3(0.014, 0.038, 0.071);
            mat.emission = room * (night ? max(0.50, transmission) : transmission) * smoothstep(0.025, 0.15, border);
            mat.rough = 0.095 + 0.07 * seed;
            mat.slope = 0.008 * sin(st * 3.5 + param) + grit * 0.005;
        } else if (kind == Brick) {
            // Running bond. Use a filtered mortar mask and tilt both lips
            // of the joint, so the relief changes with the light direction.
            float2 bond = st / float2(0.355, 0.148);
            bond.x += 0.5 * fmod(floor(bond.y), 2.0);
            float2 local = fract(bond) - 0.5;
            float2 gap = (0.5 - abs(local)) * float2(0.355, 0.148);
            float joint = min(gap.x, gap.y);
            float mortar = 1.0 - smoothstep(0.003, 0.011 + min(pixel, 0.04) * 0.35, joint);
            float2 bevel = gap.x < gap.y ? float2(sign(local.x), 0) : float2(0, sign(local.y));
            float clay = cityHash(floor(bond) + param);
            float3 brick = pigment * (0.74 + 0.43 * clay + grit.x * 0.18);
            mat.base = mix(pigment, mix(brick, float3(0.36, 0.3, 0.235), mortar), detail);
            mat.rough = 0.72 + 0.16 * mortar + 0.06 * clay;
            mat.slope = grit * 0.17 + bevel * (0.29 * detail * mortar);
        } else if (kind == Concrete) {
            float stain = cityNoise(st * float2(1.92, 0.27) + param);
            float runoff = cityNoise(st * float2(9.4, 0.43)) * (1.0 - smoothstep(0.0, 0.9, span.y + pane.y));
            float seams = smoothstep(0.476, 0.5, abs(fract(y / pitch.y) - 0.5));
            float weather = smoothstep(0.32, 0.91, stain * 0.86 + runoff * 0.46);
            mat.base *= 1.0 - 0.44 * weather - 0.27 * seams + grit.y * 0.18;
            mat.rough = 0.84 - weather * 0.14;
            mat.slope = 0.13 * grit + float2(0.03 * weather, 0.19 * seams * sign(pane.y) * detail);
        } else {
            mat.rough = 0.32;
            mat.metal = 0.59;
            mat.slope = grit * 0.027;
        }
        // The nearest window is the aperture in this facade cell. Its
        // soft light falls across the frame, sill and neighbouring masonry.
        if (night && seed >= 2.0 / 3.0 && (border < 0.055 || bar < 0.035)) {
            float3 spill = mix(float3(0.42, 0.69, 1.0), float3(1.0, 0.60, 0.265), step(0.26, fract(seed * 19.0)));
            float reach = 1.0 - smoothstep(0.0, min(0.52, pitch.x * 0.5 - span.x), length(min(edge, 0.0)));
            mat.emission += spill * (mat.base * 0.38 + 0.015) * reach * reach;
        }
        mat.base *= 0.55 + 0.45 * smoothstep(0.0, 0.65, size.y - y);
    } else if (kind == Shop && front) {
        float bay = (x / width + 0.5) * 5.0;
        float2 pane = float2((fract(bay) - 0.5) * width / 5.0, y - 1.55);
        float3 ray = float3(-dot(tangent, v), -dot(up, v), max(dot(n, v), 0.001));
        float seed = cityHash(float2(floor(bay), param));
        mat.rough = 0.14 + seed * 0.06;
        mat.slope = 0.012 * sin(st * 1.73) + grit * 0.01;
        mat.base *= 0.13;
        float frame = min(abs(pane.x), width * 0.1 - abs(pane.x));
        bool pull = abs(abs(x) - 0.19) < 0.033 && abs(y - 1.22) < 0.44;
        if (y > 0.27 && y < 2.83 && frame > 0.039 && abs(y - 2.33) > 0.033 && !pull) {
            mat.emission = roomRadiance(pane, float2(width / 5.0, 2.56), ray, seed, glow, true, param)
                         * (1.0 - pow(1.0 - saturate(ray.z), 5.0));
            if (night) {
                float3 light = fmod(param, 3.0) == 0.0 ? float3(0.48, 0.78, 1.0) : float3(1.0, 0.64, 0.33);
                mat.emission *= 0.55 + 0.45 * smoothstep(0.04, 0.21, frame);
                mat.emission += light * (0.004 + 0.011 * seed);
                mat.emission += float3(0.08, 0.14, 0.19) * pow(1.0 - saturate(ray.z), 3.0);
            }
        } else {
            mat.metal = 0.65;
            mat.rough = 0.4;
            mat.slope = grit * 0.04;
        }
        if (pull) mat.base = float3(0.63);
        if (y > 0.28 && y < 2.79 && abs(x) < 0.91 && !pull) {
            // Keep the two entrance doors darker than the displays.
            mat.emission *= 0.19;
            if (abs(y - 1.11) < 0.032) mat.emission += float3(0.09, 0.13, 0.17);
        }
    } else if (kind == Canvas) {
        if (fmod(param, 2.0) < 0.5 && fract(p.x * 1.18) > 0.5) mat.base = float3(0.86, 0.77, 0.58);
        mat.rough = 0.88;
        mat.slope = grit * 0.14 + float2(0.035 * sin(x * 15.0), 0);
    } else if (kind == Sign && front && param < 0.0) {
        // Full-colour artwork occupies a 512 x 192 band. Vertical blades
        // are stored sideways in 512 x 128 bands to share the same sampler.
        bool blade = size.y > width;
        float2 at = float2(x / width, uv.y);
        float2 coord = 0.5 + (blade ? -at.yx : float2(at.x, -at.y));
        float rows = blade ? 128.0 : 192.0;
        coord.y = (-param + 2.0 + coord.y * (rows - 4.0)) / float(signs.get_height());
        float3 print = signs.sample(signSampler, coord).rgb;
        float3 ink = print * print;
        mat.base = ink * 0.28;
        mat.emission = ink * (0.90 + 2.0 * glow);
        mat.rough = 0.24;
        mat.slope = grit * 0.014 + 0.012 * uv.xy;
    } else if (kind == Sign && front) {
        // The atlas includes a 64 px row for each shop and landmark.
        float2 coord = float2(x / width + 0.5, (param + 0.5 - uv.y) * (64.0 / float(signs.get_height())));
        float ink = signs.sample(signSampler, coord).r;
        mat.rough = mix(0.42, 0.22, ink);
        mat.slope = grit * (0.036 - 0.028 * ink);
        mat.emission = mix(pigment * glow * 0.65, float3(1, 0.94, 0.81) * (1.0 + glow), ink);
        if (night) {
            float3 tint = ndSignColor(pigment);
            float2 edge = (0.5 - abs(uv.xy)) * size.xy;
            float trim = 1.0 - smoothstep(0.012, 0.028 + pixel * 0.42, abs(min(edge.x, edge.y) - 0.055));
            float border = fmod(param, 3.0) == 0.0 ? 1.5 * trim : 0.0;
            mat.emission = mix(tint * (0.13 + border), 5.4 * tint + 0.78, ink);
        }
    } else if (kind == PaperLantern) {
        // Rice-paper ribs, warm centre, lacquered rims and a brass binding.
        float h = abs(uv.y);
        float rib = detail * cos(y * 59.0);
        float bind = 1.0 - smoothstep(0.012, 0.026 + pixel * 0.18, abs(h - 0.36));
        float paper = 1.0 - smoothstep(0.399, 0.43, h);
        float glowCore = (0.22 + 0.78 * saturate(dot(n, v))) * (1.0 - 3.1 * h * h);
        mat.metal = 0.65 * (1.0 - paper);
        mat.rough = mix(0.25, 0.68, paper);
        mat.base = mix(float3(0.065, 0.024, 0.013), pigment, paper);
        mat.slope = 0.076 * grit + float2(0, 0.09 * rib);
        float3 shade = mix(pigment, float3(1, 0.56, 0.06), bind);
        mat.emission = shade * glow * paper * (0.61 + 3.75 * glowCore + 0.18 * rib);
    } else if (kind == TrainCar || kind == Gondola) {
        bool rail = kind == TrainCar;
        float row = x / width + 0.5;
        float bay = abs(fract(row * (rail && front ? 8.0 : 2.0)) - 0.5);
        float h = abs(uv.y - 0.07);
        mat.base = pigment * (rail ? 0.85 : 0.32);
        mat.rough = 0.24;
        mat.metal = 0.46;
        mat.slope = grit * 0.027;
        if (abs(n.y) < 0.5 && h < 0.23) {
            // Dark framed glazing with warm reflected ceiling panels.
            bool glass = bay < 0.418 && h < 0.19 && abs(row - 0.5) < 0.472;
            mat.base = float3(0.009, 0.029, 0.048);
            mat.rough = 0.145;
            if (glass) {
                float3 windowLight = rail ? float3(0.56, 0.82, 1.0) : float3(1.0, 0.68, 0.22);
                float shade = smoothstep(-0.11, 0.13, uv.y);
                mat.emission = windowLight * (0.13 + glow * (0.34 + 1.8 * shade));
                mat.slope += uv.xy * 0.02;
            }
        } else if (!rail) {
            mat.emission = pigment * (0.2 + glow * 2.52);
        } else if (uv.y < -0.13) {
            mat.base *= float3(0.02, 0.14, 0.37);
        }
    } else if (kind == LightStrip) {
        // Recessed diffusers on rails and tower fins. The ground-facing
        // luminaires below the rails supply the matching pools of light.
        mat.rough = 0.24;
        mat.slope = 0.04 * uv.xy + 0.018 * grit;
        mat.emission = pigment * (0.25 + 2.9 * glow);
    } else if (kind == ClockFace && front) {
        // Inlaid brass chapter ring, hour marks and hands. Work in local
        // coordinates so the reverse face reads correctly from the south.
        float2 dial = float2(x / width, uv.y) * 2.0;
        float radius = length(dial);
        float aa = clamp(pixel / width * 2.0, 0.002, 0.14);
        float tick = abs(sin(6.0 * atan2(dial.x, dial.y))) * radius;
        float ring = 1.0 - smoothstep(0.025, 0.025 + aa, abs(radius - 0.88));
        float marks = (1.0 - smoothstep(0.15, 0.15 + aa, tick))
                    * smoothstep(0.63, 0.63 + aa, radius) * (1.0 - smoothstep(0.77, 0.77 + aa, radius));
        float2 hour = float2(-0.82, 0.572);
        float2 minute = float2(0.866, 0.5);
        float hand = min(length(dial - hour * clamp(dot(dial, hour), -0.08, 0.47)),
                         length(dial - minute * clamp(dot(dial, minute), -0.09, 0.69)));
        float ink = max(max(marks, ring), 1.0 - smoothstep(0.036, 0.036 + aa, hand));
        mat.base = mix(float3(0.019, 0.025, 0.032), pigment, ink);
        mat.metal = mix(0.18, 0.72, ink);
        mat.rough = 0.25;
        mat.slope = 0.015 * grit + 0.1 * dial * ring;
        mat.emission = glow * pigment * (0.04 + ink * 4.0);
    } else if (kind == Lamp || kind == Signal) {
        float strength = night ? 11.0 : 0.88 + glow;
        if (kind == Signal) {
            float on = param < 3.0 ? lighting.y : lighting.z;
            bool lit = front && length(uv.xy) < 0.5 && fmod(param, 3.0) == on;
            strength = lit ? (night ? 5.0 : 2.25) : 0.0;
            mat.base *= 0.08;
        }
        mat.rough = 0.16;
        mat.slope = 0.11 * uv.xy + 0.02 * grit;
        mat.emission = pigment * strength;
    } else if (kind == AirConditioner) {
        mat.rough = 0.45;
        mat.metal = 0.25;
        if (front && length(p.xy - float2(0.19, 0)) < 0.27) {
            mat.base *= 0.10 + 0.19 * step(0.6, fract(y * 19.0));
            mat.slope.y += 0.35 * sin(y * 119.38) * detail;
        }
    } else if (kind == Tank) {
        bool band = fract(y * 0.87) < 0.089;
        if (band) mat.base = float3(0.03, 0.04, 0.05);
        mat.metal = band ? 0.8 : 0.0;
        mat.rough = band ? 0.34 : 0.75;
        mat.slope = grit * 0.09 + float2(0.065 * sin(x * 38.0) * detail, 0);
    } else if (kind == CementTrim) {
        mat.rough = 0.82;
        mat.base *= 0.81 + 0.19 * cityNoise(st * float2(3.5, 0.8));
        mat.slope = grit * 0.115;
        if (size.x > 90.0 && n.y > 0.9) {
            float2 world = (eye.xyz - in.toEye).xz;
            float2 tile = world / 1.5;
            float2 seam = abs(fract(tile + 0.5) - 0.5) * 1.5;
            float cut = 1.0 - smoothstep(0.0, 0.028 + 0.24 * pixel, min(seam.x, seam.y));
            float slab = cityHash(floor(tile + 0.5));
            float occlusion = smoothstep(-2.2, -0.8, p.z);
            mat.base *= (0.73 + 0.28 * slab) * (1.0 - 0.51 * cut * detail) * (0.22 + 0.78 * occlusion);
            mat.rough = 0.69 + 0.21 * slab - lighting.w * 0.26;
            mat.slope += 0.11 * cut * detail * sign(fract(tile + 0.5) - 0.5);
        }
    } else if (kind == Polymer) {
        mat.rough = 0.67;
        float rib = smoothstep(0.65, 0.98, cos(x * 75.0)) * detail;
        mat.base *= (0.31 + 0.39 * smoothstep(0.0, 0.93, y)) * (1.0 - rib * 0.52);
        mat.slope = grit * 0.078 + float2(rib * 0.22, 0.0);
        if (abs(y - 0.95) < 0.023) mat.base = float3(0.29, 0.35, 0.32);
    } else if (kind == Enamel) {
        mat.rough = 0.31;
        mat.slope = grit * 0.028;
    } else if (kind == Steel) {
        mat.metal = 0.75;
        mat.rough = 0.38;
        mat.slope = grit * float2(0.024, 0.075);
    }
    mat.rough = clamp(mat.rough + 0.045 * grit.x - 0.1 * lighting.w * mat.rough, 0.085, 0.96);
    n = normalize(n + tangent * mat.slope.x + up * mat.slope.y);
    float3 col = cityBRDF(mat, n, v, mode);
    if (night && eye.w > 0.5 && kind != Sign && kind != Lamp && kind != Signal) {
        // Shop-front emitters represent transmitted interior light. Limit
        // self-illumination on the glass, retaining spill on paving and walls.
        float response = kind == Shop ? 0.18 : 1.0;
        col += response * ndLocalLights(eye.xyz - in.toEye, n, v, mat.base, mat.rough, mat.metal,
                             in.distance, fixtures, vehicles);
    }
    float3 haze = mode < 0.5 ? float3(0.54, 0.68, 0.78) : mode < 1.5 ? float3(0.38, 0.31, 0.35) : float3(0.02, 0.03, 0.065);
    col = mix(col, haze * haze, smoothstep(95.0, lighting.w > 0.5 ? 235.0 : 315.0, in.distance));
    return half4(half3(col), 1.0h);
}
