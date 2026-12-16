//
//  ArtworkBackground.metal
//  Hydrate
//
//  Created by Closure on 12/13/26.
//

#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float2 aspect;
    float time, pinchMix;
    float warpMix, saturation, blackScrimAlpha, textureMix;
    float3 spectrumPower;
#ifdef BACKDROP_DEMO
    uint4 options;
#endif
};

struct Vertex {
    float4 positions;
    float2 uv;
};

struct Raster {
    float4 position [[position]];
    float2 uv;
    uint layer [[flat]];
};

constexpr sampler linearSampler(coord::normalized, address::clamp_to_edge, filter::linear);
constant float2 corners[] = {{-1, -1}, {1, -1}, {-1, 1}, {1, 1}};

vertex Raster blend_vertex(uint index [[vertex_id]]) {
    float2 p = corners[index];
    return {float4(p, 0, 1), p * float2(0.5, -0.5) + 0.5, 0};
}

fragment half4 blended_fragment(Raster in [[stage_in]],
                                constant Uniforms &u [[buffer(1)]],
                                texture2d<half> source [[texture(0)]],
                                texture2d<half> dest [[texture(1)]]) {
    return mix(source.sample(linearSampler, in.uv), dest.sample(linearSampler, in.uv), half(u.textureMix));
}

static float2 rotate(float2 p, float angle) {
    float c = cos(angle), s = sin(angle);
    return float2(c * p.x + s * p.y, c * p.y - s * p.x);
}

vertex Raster rotation_vertex(uint index [[vertex_id]], uint layer [[instance_id]],
                              constant Uniforms &u [[buffer(1)]]) {
    constexpr float periods[] = {120, 70, 90};
    constexpr float2 offsets[] = {{0, 0}, {-0.25, 0.15}, {0.7, 0.7}};
    float phase = u.time * 2 * M_PI_F;
#ifdef BACKDROP_DEMO
    if (!u.options.x) {
        float2 p = corners[index] * (layer == 0 ? 1.0 : 0.7) + offsets[layer];
        return {float4(p * u.aspect, 0, 1), corners[index] * 0.5 + 0.5, layer};
    }
#endif
    float2 p = rotate(corners[index], phase / periods[layer]);
    p = p * (layer == 0 ? 1.4 : 0.7) + offsets[layer];
    if (layer == 2) p = rotate(p, phase / periods[0]);
    float power = mix(u.spectrumPower.x, u.spectrumPower.y, 0.1);
    p *= u.aspect * (1 + 0.33 * power * power);
    return {float4(p, 0, 1), corners[index] * float2(0.5, -0.5) + 0.5, layer};
}

fragment half4 rotation_fragment(Raster in [[stage_in]],
                                 constant Uniforms &u [[buffer(1)]],
                                 texture2d<half> artwork [[texture(0)]]) {
    half3 color = artwork.sample(linearSampler, in.uv).rgb;
    float shadow = u.blackScrimAlpha + 0.0075 * in.layer;
#ifdef BACKDROP_DEMO
    if (u.blackScrimAlpha == 0) shadow = 0;
#endif
    color *= 1.0h - half(shadow);
    color = (color - 0.5h) * half(1 + 0.076 * u.spectrumPower.x) + 0.5h;
    half luma = dot(color, half3(0.2126h, 0.7152h, 0.0722h));
    color = mix(half3(luma), color, half(u.saturation + 0.166 * u.spectrumPower.z));
    return half4(color, 1);
}

vertex Raster pinch_vertex(uint index [[vertex_id]],
                           const device Vertex *vertices [[buffer(0)]],
                           constant Uniforms &u [[buffer(1)]]) {
    Vertex v = vertices[index];
    float2 warped = mix(v.positions.xy, v.positions.zw, u.warpMix);
    float2 regular = (v.uv - 0.5) * (2.5 - 0.5 * u.pinchMix);
    float2 p = mix(regular, warped, u.pinchMix);
#ifdef BACKDROP_DEMO
    if (!u.options.y) p = v.uv * 2 - 1;
#endif
    return {float4(p, 0, 1), v.uv, 0};
}

fragment half4 pinch_fragment(Raster in [[stage_in]],
#ifdef BACKDROP_DEMO
                              constant Uniforms &u [[buffer(1)]],
#endif
                              texture2d<half> blurred [[texture(0)]],
                              texture3d<half> lut [[texture(1)]]) {
    half4 sample = blurred.sample(linearSampler, in.uv);
    half3 color = sample.rgb / max(sample.a, 0.0001h);
#ifdef BACKDROP_DEMO
    if (u.options.z) color = mix(color, half3(1), 0.1h);
    if (!u.options.w) return half4(color, 1);
#else
    color = mix(color, half3(1), 0.1h);
#endif
    return half4(lut.sample(linearSampler, float3(color)).rgb, 1);
}
