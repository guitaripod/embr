#include <metal_stdlib>
using namespace metal;

struct ClipGateUniforms {
    float4 viewport;
    float4 timing;
    float4 look;
};

struct ClipGateVertex {
    float4 position [[position]];
    float2 uv;
};

vertex ClipGateVertex clip_gate_vertex(uint vertexID [[vertex_id]]) {
    float2 corner = float2((vertexID << 1) & 2, vertexID & 2);
    ClipGateVertex out;
    out.position = float4(corner * 2.0 - 1.0, 0.0, 1.0);
    out.uv = float2(corner.x, 1.0 - corner.y);
    return out;
}

static float clip_gate_hash(float2 point) {
    point = fract(point * float2(123.34, 456.21));
    point += dot(point, point + 45.32);
    return fract(point.x * point.y);
}

fragment float4 clip_gate_fragment(
    ClipGateVertex in [[stage_in]],
    constant ClipGateUniforms &uniforms [[buffer(0)]]
) {
    float2 size = uniforms.viewport.xy;
    float2 uv = in.uv;
    float progress = uniforms.timing.x;
    float time = uniforms.timing.y;
    float mode = uniforms.timing.z;
    float alphaScale = uniforms.timing.w;
    float3 accent = uniforms.look.xyz;
    float intensity = uniforms.look.w;

    float opening = mode < 0.5 ? progress : 1.0 - progress;
    float closeSeal = mode > 0.5 ? smoothstep(0.96, 1.0, progress) * 0.09 : 0.0;
    float gate = opening * 1.35 - closeSeal;
    float d = abs(uv.x - 0.5) * 2.0;
    float edgeDistance = abs(d - gate);
    float beforeMask = smoothstep(gate + 0.004, gate + 0.05, d);
    float seamFade = 1.0 - smoothstep(0.72, 1.0, progress);
    float3 base = float3(0.0025, 0.0025, 0.0035);

    float grain = clip_gate_hash(floor(uv * size) + floor(time * 24.0)) - 0.5;
    base += grain * 0.008;
    float dither = clip_gate_hash(floor(uv * size) + 19.0) - 0.5;
    base += dither * (1.5 / 255.0);

    float core = exp(-edgeDistance * 420.0);
    float halo = exp(-edgeDistance * 20.0);
    float halation = exp(-edgeDistance * 54.0);
    float glint = smoothstep(0.74, 1.0, sin(uv.y * 16.0 - time * 5.0) * 0.5 + 0.5);
    float3 emission = float3(0.0);
    emission += float3(1.0, 0.96, 0.90) * core * 1.10;
    emission += accent * halo * 0.18;
    emission += float3(1.0, 0.46, 0.22) * halation * 0.04;
    emission += float3(1.0) * glint * core * 0.18;
    emission += float3(exp(-pow((progress - 0.78) * 9.0, 2.0)) * 0.05);
    emission *= seamFade * intensity;

    float emitAlpha = clamp(max(emission.r, max(emission.g, emission.b)), 0.0, 1.0);
    float outAlpha = beforeMask + emitAlpha * (1.0 - beforeMask);
    float3 outColor = base * beforeMask + emission;
    outColor = min(outColor, float3(outAlpha));
    outAlpha *= alphaScale;
    outColor *= alphaScale;
    return float4(outColor, outAlpha);
}
