#include <metal_stdlib>
using namespace metal;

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
    float3 normal;
    float4 sizeKind [[flat]];
    float4 tint [[flat]];
    float distance;
};

vertex CityVaryings ndCityVertex(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
                                device const CityVertex *mesh [[buffer(0)]],
                                device const CityPart *parts [[buffer(1)]],
                                constant float4x4 &mvp [[buffer(2)]]) {
    CityPart part = parts[instanceID];
    CityVertex v = mesh[vertexID];
    float c = cos(part.size.w), s = sin(part.size.w);
    float2x2 rotation(float2(c, -s), float2(s, c));
    CityVaryings out;
    out.local = v.position * part.size.xyz;
    float3 p = out.local;
    p.y += dot(p.xz, part.slope.xy);
    p.xz = rotation * p.xz;
    out.position = mvp * float4(p + part.center.xyz, 1);
    out.distance = out.position.w;
    float3 n = v.normal;
    n.xz = rotation * (n.xz - n.y * part.slope.xy);
    out.normal = n;
    out.sizeKind = float4(part.size.xyz, part.center.w);
    out.tint = part.tint;
    return out;
}

// One deterministic facade per wall. Windows, mullions, bricks and shop
// displays stay in the material instead of adding thousands of tiny draws.
float noiseAt(float2 p) {
    float3 q = fract(float3(p.xyx) * float3(0.1031,0.1030,0.0973));
    q += dot(q,q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

fragment half4 ndCityFragment(CityVaryings in [[stage_in]],
                              constant float4 &lighting [[buffer(0)]],
                              texture2d<float> signs [[texture(0)]]) {
    constexpr sampler signSampler(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float mode = lighting.x;
    float3 n = normalize(in.normal);
    float3 size = in.sizeKind.xyz;
    float3 p = in.local;
    float3 uv = p / size;
    float kind = floor(in.sizeKind.w + 0.5);
    float param = floor(in.tint.w + 0.5);
    bool front = abs(uv.z) > 0.4999;
    float width = front ? size.x : size.z;
    float x = front ? p.x * sign(p.z) : -p.z * sign(p.x);
    float y = p.y + 0.5 * size.y;
    float sun = max(0.0, dot(n,normalize(float3(-0.56,0.96,0.71))));
    float3 ambient = mode < 0.5 ? float3(0.69,0.76,0.84) : mode < 1.5 ? float3(0.59,0.55,0.59) : float3(0.25,0.31,0.46);
    float3 direct = mode < 0.5 ? float3(0.57,0.52,0.46) : mode < 1.5 ? float3(0.79,0.46,0.23) : float3(0.14,0.17,0.24);
    float3 light = ambient + sun * direct;
    float3 col = in.tint.rgb * light;
    float glow = mode < 0.5 ? 0.08 : mode < 1.5 ? 0.48 : 1.0;
    if(kind >= 1.0 && kind <= 4.0 && abs(n.y)<0.5){
        bool modern = kind >= 3.0;
        float bays = max(1.0,floor(width / (modern ? 2.45 : 3.55) + 0.5));
        float2 grid = float2((x/width+0.5)*bays, y/(kind==4.0 ? 3.4 : 3.2));
        float2 cell = floor(grid);
        float2 f = fract(grid);
        float2 a = abs(f-0.5);
        float2 span = modern ? float2(0.47,0.39) : kind==1.0 ? float2(0.26,0.32) : float2(0.32,0.36);
        float r = noiseAt(cell + param);
        float edge = max(a.x-span.x,a.y-span.y);
        col *= 0.83 + 0.17*smoothstep(0.0,0.19,1.0-f.y);
        if (kind==1.0 && in.distance < 85.0) {
            float2 brick = float2(x*2.65, y*6.0);
            brick.x += 0.5*fmod(floor(brick.y),2.0);
            col *= 0.87 + 0.16*noiseAt(floor(brick)) + 0.09*step(fract(brick.y),0.07);
        }
        if (edge < 0.026) {
            col = float3(0.19,0.22,0.26)*light;
            if(edge < 0.0) {
                float3 glass = float3(0.21,0.34,0.45) * (0.62+0.45*r+0.21*f.y+0.29*y/size.y);
                col = glass*light;
                float3 warm = r>0.9 ? float3(0.73,0.91,1.0) : float3(1.0,0.73,0.42);
                if(r>0.58 && f.y<0.62+r*0.29) col += warm*glow*(0.23+r*0.63);
                if(a.x<0.014 || abs(f.y-0.65)<0.012 || edge > -0.019) col *= mix(0.48,1.0,smoothstep(22.0,82.0,in.distance));
            }
        } else if(!modern && a.x < span.x+0.064 && f.y < 0.5 && edge < 0.075){
            col = float3(0.69,0.64,0.56)*light;
        }
        col *= 0.7+0.3*smoothstep(0.0,0.7,size.y-y);
        col = mix(col,in.tint.rgb*light*0.79,smoothstep(105.0,238.0,in.distance)*0.79);
    } else if(kind==5.0 && front){
        float2 bay = float2((x/width+0.5)*10.0,y);
        float shade = noiseAt(float2(floor(bay.x),param));
        col = in.tint.rgb * light * (0.57 + 0.48*shade) + float3(1.0,0.64,0.31)*(0.14+glow)*(0.22+0.42*shade);
        if(y<0.4 || abs(y-2.37)<0.07 || abs(fract(bay.x)-0.5)<0.019) col = float3(0.16,0.19,0.22)*light;
        if(abs(x)<0.91) col *= 0.58;
        else if(y>0.4 && y<2.2){
            float row = floor(y*2.0);
            float product = noiseAt(float2(floor(x*3.4),row) + param);
            if(fract(y*2.0)<0.14) col *= 0.45;
            else if(fract(y*2.0)<product) col *= mix(float3(0.57,0.68,0.79),float3(1.1,0.79,0.51),product);
            col += float3(0.09,0.13,0.17)*smoothstep(0.5,1.9,y+0.2*fract(x*0.45));
        }
        if(abs(y-2.47)<0.035 && shade>0.2) col = float3(0.99,0.82,0.59)*(0.64+glow);
        col *= 1.0-0.5*smoothstep(2.6,3.5,y);
        if(abs(abs(x)-0.19)<0.04 && abs(y-1.22)<0.44) col = float3(0.85);
    } else if(kind==6.0 && fmod(param,2.0)<0.5 && fract(p.x*1.18)>0.5){
        col = float3(0.94,0.88,0.76)*light;
    } else if(kind==7.0 && front){
        float2 st = float2(x/width+0.5,(param+0.5-uv.y)/16.0);
        float ink = signs.sample(signSampler, st).r;
        col = mix(col+in.tint.rgb*glow*0.65,float3(1.0,0.97,0.86)*(0.98+glow*0.5),ink);
    } else if(kind==8.0){
        col = in.tint.rgb*(0.85+glow);
    } else if(kind==9.0){
        float on = param<3.0 ? lighting.y : lighting.z;
        col = front && length(uv.xy)<0.5 ? in.tint.rgb*(fmod(param,3.0)==on ? 1.45 : 0.23) : float3(0.08);
    } else if(kind==10.0 && front){
        if(length(p.xy-float2(0.19,0.0)) < 0.27) col *= 0.35+0.3*step(0.6,fract(y*19.0));
    } else if(kind==11.0 && fract(y*0.87)<0.089){
        col = float3(0.15,0.17,0.2)*light;
    }
    float3 haze = mode<0.5 ? float3(0.54,0.68,0.78) : mode<1.5 ? float3(0.38,0.31,0.35) : float3(0.02,0.03,0.065);
    col = mix(col,haze,smoothstep(95.0, lighting.w > 0.5 ? 235.0 : 315.0, in.distance));
    return half4(half3(pow(max(col, float3(0)), float3(2.2))), 1.0h);
}
