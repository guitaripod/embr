#include <metal_stdlib>
using namespace metal;

struct ChatBeamUniforms {
    float4 viewport;
    float4 timing;
    float4 look;
    float4 colors[3];
};

struct ChatBeamVertex {
    float4 position [[position]];
};

vertex ChatBeamVertex chat_beam_vertex(uint vertexID [[vertex_id]]) {
    float2 corner = float2((vertexID << 1) & 2, vertexID & 2);
    ChatBeamVertex out;
    out.position = float4(corner * 2.0 - 1.0, 0.0, 1.0);
    return out;
}

static float beam_hash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static float beam_noise(float2 p) {
    float2 cell = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = beam_hash(cell);
    float b = beam_hash(cell + float2(1.0, 0.0));
    float c = beam_hash(cell + float2(0.0, 1.0));
    float d = beam_hash(cell + float2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

static float beam_fbm(float2 p) {
    float sum = 0.0;
    float amplitude = 0.5;
    for (int octave = 0; octave < 4; octave++) {
        sum += beam_noise(p) * amplitude;
        p = p * 2.03 + float2(17.1, 9.2);
        amplitude *= 0.5;
    }
    return sum;
}

static float3 beam_palette(constant ChatBeamUniforms &u, float t) {
    t = fract(t);
    float3 a = u.colors[0].rgb;
    float3 b = u.colors[1].rgb;
    float3 c = u.colors[2].rgb;
    float3 first = mix(a, b, smoothstep(0.0, 0.5, t));
    return mix(first, mix(c, a, smoothstep(0.66, 1.0, t)), smoothstep(0.33, 0.66, t));
}

/// Flames licking up from the foot in separate tongues, white-hot at their roots and deepening toward their tips.
static float4 beam_ember(constant ChatBeamUniforms &u, float x, float h, float t, float height) {
    float warp = beam_fbm(float2(x * 0.02, t * 0.6)) * 14.0;
    float n = beam_fbm(float2((x + warp) * 0.085, h * 0.045 - t * 2.3));
    float tongue = beam_fbm(float2(x * 0.014 + 3.0, t * 0.45));
    float reach = height * (0.3 + 1.9 * pow(n, 1.5) * (0.45 + tongue));
    float flame = clamp((reach - h) / max(reach, 1.0), 0.0, 1.0);
    float body = pow(flame, 1.25) * 1.15;
    float root = exp(-h / 2.6);
    float heat = pow(flame, 0.7);
    float3 color = mix(u.colors[2].rgb, u.colors[1].rgb, smoothstep(0.0, 0.45, heat));
    color = mix(color, u.colors[0].rgb, smoothstep(0.5, 1.0, heat));
    color = mix(color, float3(1.0), root * 0.55);
    float haze = exp(-h / (height * 0.9)) * 0.18;
    return float4(color, body + root * 0.8 + haze);
}

/// Curtains of light hanging over the foot: a bright lower hem that sways, rays rising from it and fading upward.
static float4 beam_aurora(constant ChatBeamUniforms &u, float x, float h, float t, float height, float width) {
    float sway = beam_fbm(float2(x * 0.004 + t * 0.1, t * 0.07));
    float hem = height * (0.2 + 0.45 * sway);
    float above = exp(-max(h - hem, 0.0) / (height * 1.15));
    float below = exp(-max(hem - h, 0.0) / 2.2);
    float profile = above * below;
    float rays = 0.3 + 0.7 * pow(beam_fbm(float2(x * 0.06 + sway * 4.0, t * 0.22)), 1.4);
    float shimmer = 0.85 + 0.15 * sin(x * 0.21 - t * 2.4 + sway * 7.0);
    float lip = exp(-abs(h - hem) / 1.8) * 0.5;
    float3 color = beam_palette(u, x / max(width, 1.0) * 0.8 + t * 0.03 + max(h - hem, 0.0) * 0.006);
    return float4(color, profile * rays * shimmer * 1.25 + lip);
}

/// A white-hot line with arcs crackling along it.
static float4 beam_plasma(constant ChatBeamUniforms &u, float x, float h, float t, float height) {
    float core = exp(-h / 1.6);
    float arcs = 0.0;
    for (int i = 0; i < 3; i++) {
        float fi = float(i);
        float path = height * (0.18 + 0.62 * beam_fbm(float2(x * (0.018 + fi * 0.007) + fi * 13.0, t * (1.8 + fi * 0.6))));
        float flicker = 0.55 + 0.45 * beam_noise(float2(fi * 7.0, t * 14.0));
        arcs += exp(-abs(h - path) * (1.1 + fi * 0.3)) * flicker;
    }
    float glow = exp(-h / (height * 0.55)) * 0.45;
    float3 color = mix(u.colors[2].rgb, u.colors[1].rgb, clamp(arcs, 0.0, 1.0));
    color = mix(color, u.colors[0].rgb, clamp(core * 1.2, 0.0, 1.0));
    return float4(color, core + arcs * 0.75 + glow);
}

/// Water rolling along the foot, its crest catching the light.
static float4 beam_tide(constant ChatBeamUniforms &u, float x, float h, float t, float height) {
    float crest = height * 0.42 + sin(x * 0.024 + t * 1.2) * height * 0.16 + sin(x * 0.057 - t * 0.85) * height * 0.09;
    float body = smoothstep(crest + 1.2, crest - 1.2, h);
    float depth = clamp(h / max(crest, 1.0), 0.0, 1.0);
    float caustic = pow(beam_noise(float2(x * 0.09 + t * 0.8, h * 0.14 - t * 0.6)), 3.0) * body;
    float lip = exp(-abs(h - crest) * 0.8);
    float3 color = mix(u.colors[2].rgb, u.colors[1].rgb, depth);
    color = mix(color, u.colors[0].rgb, clamp(lip + caustic * 1.4, 0.0, 1.0));
    return float4(color, body * (0.25 + 0.45 * depth) + lip * 0.9 + caustic * 0.8);
}

/// A bar of light split into its colors, with slanted glints racing along it.
static float4 beam_prism(constant ChatBeamUniforms &u, float x, float h, float t, float height, float width) {
    float core = exp(-h / 2.0);
    float streak = pow(0.5 + 0.5 * sin((x + h * 1.6) * 0.075 - t * 3.0), 10.0) * exp(-h / (height * 0.7));
    float glint = pow(0.5 + 0.5 * sin(x * 0.013 - t * 1.9), 40.0) * exp(-h / 5.0);
    float spread = exp(-h / (height * 0.5)) * 0.4;
    float3 color = beam_palette(u, x / max(width, 1.0) * 1.5 - t * 0.12 + h * 0.012);
    color = mix(color, float3(1.0), clamp(core * 0.5 + glint, 0.0, 1.0));
    return float4(color, core * 0.9 + streak * 0.8 + glint * 1.2 + spread);
}

/// A line with comets racing along it, each dragging a tail.
static float4 beam_comet(constant ChatBeamUniforms &u, float x, float h, float t, float height, float width) {
    float line = exp(-h / 1.8) * 0.55;
    float heads = 0.0;
    float tails = 0.0;
    for (int i = 0; i < 4; i++) {
        float fi = float(i);
        float lane = 2.5 + fi * height * 0.12;
        float speed = 0.11 + fi * 0.045;
        float head = fract(t * speed + fi * 0.27) * (width + 240.0) - 120.0;
        float behind = head - x;
        float tailLength = 70.0 + fi * 30.0;
        float vertical = exp(-abs(h - lane) * 0.75);
        tails += step(0.0, behind) * exp(-behind / tailLength) * vertical * 0.7;
        heads += exp(-length(float2(x - head, (h - lane) * 1.6)) / 3.2);
    }
    float glow = exp(-h / (height * 0.5)) * 0.3;
    float3 color = mix(u.colors[2].rgb, u.colors[1].rgb, clamp(tails, 0.0, 1.0));
    color = mix(color, u.colors[0].rgb, clamp(heads + line, 0.0, 1.0));
    return float4(color, line + tails + heads * 1.3 + glow);
}

fragment float4 chat_beam_fragment(
    ChatBeamVertex in [[stage_in]],
    constant ChatBeamUniforms &u [[buffer(0)]],
    constant float4 *sparks [[buffer(1)]]
) {
    float scale = u.viewport.z;
    float width = u.viewport.x / scale;
    float stageHeight = u.viewport.y / scale;
    float x = in.position.x / scale;
    float h = (u.viewport.y - in.position.y) / scale;
    float t = u.timing.x;
    float energy = u.timing.y;
    float surgeAge = u.timing.z;
    int form = int(u.timing.w + 0.5);
    float brightness = u.look.x * (1.0 + energy * 0.7);
    float height = u.look.y * (1.0 + energy * 0.55);
    float fade = u.look.z;
    bool dark = u.viewport.w > 0.5;

    float4 beam;
    switch (form) {
        case 1: beam = beam_aurora(u, x, h, t, height, width); break;
        case 2: beam = beam_plasma(u, x, h, t, height); break;
        case 3: beam = beam_tide(u, x, h, t, height); break;
        case 4: beam = beam_prism(u, x, h, t, height, width); break;
        case 5: beam = beam_comet(u, x, h, t, height, width); break;
        default: beam = beam_ember(u, x, h, t, height); break;
    }
    float3 color = beam.rgb;
    float intensity = beam.a;

    for (int i = 0; i < 8; i++) {
        float4 spark = sparks[i];
        if (spark.w < 0.5) { continue; }
        float age = spark.y;
        float life = clamp(age / 1.4, 0.0, 1.0);
        float rise = (1.0 - pow(1.0 - life, 2.2)) * height * (1.6 + spark.z);
        float drift = sin(age * 5.0 + spark.x) * 4.0 * life;
        float2 at = float2(spark.x + drift, 3.0 + rise);
        float glow = exp(-length(float2(x, h) - at) / (2.0 + spark.z * 1.6));
        float trail = exp(-abs(x - at.x) / 1.6) * smoothstep(at.y - 14.0, at.y, h) * step(h, at.y) * 0.45;
        glow += trail;
        float flash = exp(-length(float2(x - spark.x, h) * float2(0.05, 0.25))) * clamp(1.0 - age / 0.35, 0.0, 1.0);
        float strength = spark.z * pow(1.0 - life, 1.5);
        intensity += (glow * 1.4 + flash * 0.8) * strength;
        color = mix(color, u.colors[0].rgb, clamp(glow * strength, 0.0, 1.0));
    }

    if (surgeAge >= 0.0 && surgeAge < 1.4) {
        float front = surgeAge / 0.9 * (width + 160.0) - 80.0;
        float band = exp(-abs(x - front) / 46.0) * exp(-h / (height * 0.9));
        float wake = smoothstep(front, front - width * 0.6, x) * step(x, front) * exp(-h / height) * 0.35;
        float left = clamp(1.0 - surgeAge / 1.4, 0.0, 1.0);
        intensity += (band * 1.6 + wake) * left;
        color = mix(color, float3(1.0), clamp(band * left * 0.8, 0.0, 1.0));
    }

    float ends = smoothstep(0.0, 0.035, x / max(width, 1.0)) * smoothstep(1.0, 0.965, x / max(width, 1.0));
    float top = smoothstep(stageHeight, stageHeight * 0.6, h);
    intensity *= brightness * fade * top * mix(0.55, 1.0, ends);
    intensity = clamp(intensity, 0.0, 1.0);
    float dither = (beam_hash(in.position.xy + t) - 0.5) / 255.0;

    if (dark) {
        float alpha = clamp(intensity * 0.72 + dither, 0.0, 1.0);
        return float4(clamp(color * intensity + dither, 0.0, 1.0), alpha);
    }
    float3 deep = mix(color, u.colors[2].rgb, 0.35);
    float alpha = clamp(intensity * 0.92 + dither, 0.0, 1.0);
    return float4(clamp(deep * alpha, 0.0, 1.0), alpha);
}
