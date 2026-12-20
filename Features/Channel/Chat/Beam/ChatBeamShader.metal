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

static float2 beam_rotate(float2 p, float angle) {
    float c = cos(angle);
    float s = sin(angle);
    return float2(c * p.x - s * p.y, s * p.x + c * p.y);
}

static float3 beam_rise_tone(constant ChatBeamUniforms &u, float f) {
    float3 color = mix(u.colors[2].rgb, u.colors[1].rgb, smoothstep(0.0, 0.5, f));
    return mix(color, u.colors[0].rgb, smoothstep(0.55, 1.0, f));
}

static float beam_heart_shape(float2 p) {
    p.x = abs(p.x);
    if (p.y + p.x > 1.0) {
        return length(p - float2(0.25, 0.75)) - 0.35355;
    }
    float2 a = p - float2(0.0, 1.0);
    float2 b = p - 0.5 * max(p.x + p.y, 0.0);
    return sqrt(min(dot(a, a), dot(b, b))) * sign(p.x - p.y);
}

/// Hearts floating up from a soft line, swaying as they rise, each with a glint, and gone in a little pop at the top.
static float4 beam_hearts(constant ChatBeamUniforms &u, float x, float h, float t, float height) {
    float line = exp(-h / 1.8) * 0.6;
    float haze = exp(-h / (height * 0.5)) * 0.3;
    float3 color = mix(u.colors[2].rgb, u.colors[1].rgb, 0.6);
    float intensity = line + haze;
    for (int layer = 0; layer < 2; layer++) {
        float fl = float(layer);
        float cellWidth = 30.0 + fl * 12.0;
        float shift = fl * 13.0;
        float column = floor((x + shift) / cellWidth);
        float seed = beam_hash(float2(column, fl * 5.0 + 1.0));
        float shade = beam_hash(float2(column, fl * 5.0 + 2.0));
        float life = fract(t * (0.14 + seed * 0.12) + seed * 3.7);
        float size = (4.2 + 3.0 * shade) * smoothstep(0.0, 0.12, life) * (1.0 + 0.25 * smoothstep(0.82, 1.0, life));
        float2 tip = float2((column + 0.5) * cellWidth - shift + sin(life * 8.0 + seed * 6.0) * 3.0, 1.0 + life * height * 1.35);
        float2 p = beam_rotate((float2(x, h) - tip) / max(size, 0.01), sin(life * 9.0 + seed * 4.0) * 0.3) + float2(0.0, 0.05);
        float d = beam_heart_shape(p);
        float fade = 1.0 - smoothstep(0.6, 1.0, life);
        float fill = smoothstep(0.07, -0.07, d) * fade;
        float halo = exp(-max(d, 0.0) * 4.0) * 0.35 * fade;
        float shine = exp(-length(p - float2(-0.3, 0.78)) * 9.0) * fill;
        float3 tone = mix(u.colors[1].rgb, u.colors[0].rgb, step(0.62, shade) * 0.75);
        color = mix(color, tone, clamp(fill + halo * 0.5, 0.0, 1.0));
        color = mix(color, float3(1.0), clamp(shine, 0.0, 1.0));
        intensity += fill * 1.1 + halo + shine;
    }
    return float4(color, intensity);
}

/// Four-pointed glints twinkling in and out above the line, scattered like glitter or confetti in every color of the beam.
static float4 beam_glitter(constant ChatBeamUniforms &u, float x, float h, float t, float height) {
    float line = exp(-h / 2.0) * 0.5;
    float haze = exp(-h / (height * 0.6)) * 0.35;
    float3 color = beam_palette(u, x * 0.004 + t * 0.05);
    float intensity = line + haze;
    for (int layer = 0; layer < 2; layer++) {
        float fl = float(layer);
        float2 cellSize = float2(15.0 - fl * 3.0, 12.0 - fl * 2.0);
        float2 offset = float2(fl * 7.0, fl * 5.0 - t * (2.5 + fl * 2.0));
        float2 at = (float2(x, h) + offset) / cellSize;
        float2 cell = floor(at);
        float2 local = fract(at);
        float r1 = beam_hash(cell + fl * 17.0);
        float r2 = beam_hash(cell + fl * 17.0 + 31.0);
        float r3 = beam_hash(cell + fl * 17.0 + 57.0);
        float2 center = float2(0.3 + 0.4 * r2, 0.3 + 0.4 * r3);
        float2 d = (local - center) * cellSize;
        float centerHeight = (cell.y + center.y) * cellSize.y - offset.y;
        float presence = step(r1, exp(-max(centerHeight, 0.0) / (height * 0.8))) * step(0.0, centerHeight) * step(centerHeight, height * 1.5);
        float twinkle = pow(0.5 + 0.5 * sin(t * (2.0 + 3.0 * r2) + r1 * 40.0), 6.0);
        float arms = 0.5 + 1.6 * twinkle;
        float star = exp(-length(d) / 0.8)
            + exp(-abs(d.x) / 0.3) * exp(-abs(d.y) / arms)
            + exp(-abs(d.y) / 0.3) * exp(-abs(d.x) / arms);
        float2 edge = abs(local - 0.5);
        float window = (1.0 - smoothstep(0.32, 0.5, edge.x)) * (1.0 - smoothstep(0.32, 0.5, edge.y));
        float glint = star * twinkle * presence * window;
        float3 tone = mix(beam_palette(u, r3 * 3.0), float3(1.0), clamp(exp(-length(d) / 0.6), 0.0, 1.0) * 0.6);
        color = mix(color, tone, clamp(glint, 0.0, 1.0));
        intensity += glint * 1.3;
    }
    return float4(color, intensity);
}

/// Petals carried along the line on a breeze, turning over and fluttering as they go.
static float4 beam_petals(constant ChatBeamUniforms &u, float x, float h, float t, float height) {
    float line = exp(-h / 2.0) * 0.45;
    float haze = exp(-h / (height * 0.55)) * 0.28;
    float3 color = mix(u.colors[2].rgb, u.colors[1].rgb, 0.55);
    float intensity = line + haze;
    for (int layer = 0; layer < 2; layer++) {
        float fl = float(layer);
        float cellWidth = 30.0 + fl * 12.0;
        float drift = x - t * 24.0 * (0.8 + 0.45 * fl) + fl * 13.0;
        float column = floor(drift / cellWidth);
        float s1 = beam_hash(float2(column, fl + 2.0));
        float s2 = beam_hash(float2(column, fl + 4.0));
        float s3 = beam_hash(float2(column, fl + 6.0));
        float2 center = float2((column + 0.5 + (s1 - 0.5) * 0.3) * cellWidth, 3.0 + s2 * height * 0.85 + sin(t * 1.6 + s3 * 6.2832) * height * 0.15);
        float2 p = beam_rotate(float2(drift, h) - center, t * (1.2 + s3 * 1.8) + s1 * 6.2832);
        float flip = max(abs(cos(t * 1.7 + s2 * 6.2832)), 0.45);
        p.x /= flip;
        float size = 0.9 + 0.4 * s2;
        float taper = mix(1.15, 0.35, smoothstep(-5.0 * size, 5.0 * size, p.x));
        float shape = length(p / (float2(5.0, 2.9 * taper) * size));
        float notch = smoothstep(0.45, 1.0, length(p - float2(-5.2 * size, 0.0)) / (1.4 * size));
        float fill = smoothstep(1.0, 0.8, shape) * notch;
        float glow = exp(-max(shape - 1.0, 0.0) * 2.5) * 0.25;
        float3 tone = mix(u.colors[1].rgb, u.colors[0].rgb, clamp(0.15 + shape * shape * 0.45 + s3 * 0.2, 0.0, 1.0));
        color = mix(color, tone, clamp(fill + glow * 0.4, 0.0, 1.0));
        intensity += fill * 1.05 + glow;
    }
    return float4(color, intensity);
}

/// Bubbles rising from the line and wobbling as they go, each a thin ring with a highlight, fading at the top.
static float4 beam_bubbles(constant ChatBeamUniforms &u, float x, float h, float t, float height) {
    float line = exp(-h / 2.0) * 0.5;
    float haze = exp(-h / (height * 0.5)) * 0.3;
    float3 color = mix(u.colors[2].rgb, u.colors[1].rgb, 0.5);
    float intensity = line + haze;
    for (int layer = 0; layer < 2; layer++) {
        float fl = float(layer);
        float cellWidth = 19.0 + fl * 10.0;
        float shift = fl * 7.0;
        float column = floor((x + shift) / cellWidth);
        float s1 = beam_hash(float2(column, fl * 3.0 + 11.0));
        float s2 = beam_hash(float2(column, fl * 3.0 + 12.0));
        float s3 = beam_hash(float2(column, fl * 3.0 + 13.0));
        float life = fract(t * (0.16 + s1 * 0.16) + s2 * 5.0);
        float radius = (1.5 + 2.8 * s3) * (0.7 + 0.3 * life);
        float2 center = float2((column + 0.5) * cellWidth - shift + sin(life * 9.0 + s1 * 6.0) * 2.5 * life, 1.0 + radius + life * height * 1.1);
        float2 d = float2(x, h) - center;
        float distance = length(d);
        float fade = smoothstep(0.0, 0.08, life) * (1.0 - smoothstep(0.75, 1.0, life));
        float ring = exp(-abs(distance - radius) * 2.4) * fade;
        float inside = (1.0 - smoothstep(radius - 0.4, radius + 0.4, distance)) * 0.16 * fade;
        float shine = exp(-length(d - float2(-0.45, 0.45) * radius) / max(radius * 0.18, 0.3)) * fade;
        color = mix(color, mix(u.colors[1].rgb, u.colors[0].rgb, 0.6), clamp(ring + inside, 0.0, 1.0));
        color = mix(color, float3(1.0), clamp(shine, 0.0, 1.0));
        intensity += ring * 0.95 + inside + shine * 0.9;
    }
    return float4(color, intensity);
}

static float beam_level(float index, float centered, float t, float height) {
    float band = pow(beam_noise(float2(index * 0.61, t * 2.6)), 1.6) * (1.0 - 0.45 * centered);
    float kick = pow(0.5 + 0.5 * sin(t * 7.5), 8.0) * (1.0 - centered);
    return height * (0.15 + 1.1 * band + 0.3 * kick);
}

/// A row of LED bars dancing like a music visualizer, loudest in the middle, with peak caps that hang a moment before falling.
static float4 beam_equalizer(constant ChatBeamUniforms &u, float x, float h, float t, float height, float width) {
    float pitch = 7.0;
    float index = floor(x / pitch);
    float local = x - index * pitch;
    float centered = clamp(abs(index * pitch + pitch * 0.5 - width * 0.5) / max(width * 0.5, 1.0), 0.0, 1.0);
    float inBar = smoothstep(0.6, 1.2, local) * smoothstep(pitch - 0.6, pitch - 1.2, local);
    float level = beam_level(index, centered, t, height);
    float peak = max(level, max(beam_level(index, centered, t - 0.14, height), beam_level(index, centered, t - 0.3, height)) - 1.5) + 1.6;
    float segment = 0.3 + 0.7 * step(0.55, fract(h / 2.4) * 2.4);
    float bar = inBar * smoothstep(level + 0.5, level - 0.5, h) * segment;
    float cap = inBar * exp(-abs(h - peak) * 2.2);
    float top = inBar * exp(-abs(h - level) / 2.0) * 0.35;
    float line = exp(-h / 1.6) * 0.4;
    float3 color = beam_rise_tone(u, h / max(height * 1.8, 1.0));
    color = mix(color, u.colors[0].rgb, clamp(cap, 0.0, 1.0));
    return float4(color, bar * 0.95 + cap + top + line);
}

/// The ember flames drawn in big square pixels and stepped like an old console, its colors reduced to a few shades.
static float4 beam_pixels(constant ChatBeamUniforms &u, float x, float h, float t, float height) {
    float block = 3.0;
    float qx = (floor(x / block) + 0.5) * block;
    float qh = (floor(h / block) + 0.5) * block;
    float4 flame = beam_ember(u, qx, qh, floor(t * 12.0) / 12.0, height);
    float level = floor(clamp(flame.a, 0.0, 1.2) * 4.0 + 0.5) / 4.0;
    float3 color = floor(flame.rgb * 5.0 + 0.5) / 5.0;
    float gap = step(0.3, x - floor(x / block) * block) * step(0.3, h - floor(h / block) * block);
    return float4(color, level * (0.7 + 0.3 * gap));
}

/// A striped sun setting on a glowing horizon over a neon grid that runs toward you.
static float4 beam_horizon(constant ChatBeamUniforms &u, float x, float h, float t, float height, float width) {
    float cx = width * 0.5;
    float horizon = max(height * 0.42, 4.0);
    float glow = exp(-abs(h - horizon) / 1.4);
    float3 color = u.colors[0].rgb;
    float intensity = glow * 1.1;
    if (h < horizon) {
        float d = max((horizon - h) / horizon, 0.03);
        float worldX = (x - cx) / d;
        float lineX = abs(fract(worldX / 24.0 + 0.5) - 0.5) * 24.0 * d;
        float worldZ = 1.0 / d;
        float lineZ = abs(fract(worldZ * 0.9 - t * 1.1 + 0.5) - 0.5) / 0.9 * d * d * horizon;
        float grid = max(exp(-lineX / 0.45), exp(-lineZ / 0.4)) * (0.35 + 0.65 * d);
        float floorGlow = 0.12 + 0.1 * d;
        color = mix(u.colors[2].rgb, u.colors[1].rgb, clamp(grid * 1.4, 0.0, 1.0));
        color = mix(color, u.colors[0].rgb, glow);
        intensity += grid * 1.1 + floorGlow;
    } else {
        float radius = height * 1.05;
        float distance = length(float2(x - cx, h - horizon));
        float v = (h - horizon) / max(radius, 1.0);
        float disc = smoothstep(radius + 0.5, radius - 0.5, distance);
        float gapWidth = 0.6 * (1.0 - smoothstep(0.0, 0.65, v));
        float stripe = step(gapWidth, fract(v * 7.0 + t * 0.3));
        float sun = disc * stripe;
        float halo = exp(-max(distance - radius, 0.0) / (height * 0.45)) * 0.35;
        float sky = exp(-(h - horizon) / (height * 0.6)) * 0.22;
        float3 sunTone = mix(u.colors[1].rgb, u.colors[0].rgb, smoothstep(0.1, 0.9, v));
        color = mix(mix(u.colors[2].rgb, u.colors[1].rgb, 0.5), sunTone, clamp(sun + halo * 0.6, 0.0, 1.0));
        color = mix(color, u.colors[0].rgb, glow);
        intensity += sun * 1.05 + halo + sky;
    }
    return float4(color, intensity);
}

/// Columns of tiny glyphs raining down onto the line, each drop led by a bright head and changing its symbols as it falls.
static float4 beam_code_rain(constant ChatBeamUniforms &u, float x, float h, float t, float height) {
    float columnWidth = 5.0;
    float cellHeight = 6.5;
    float column = floor(x / columnWidth);
    float row = floor(h / cellHeight);
    float2 local = float2(x - column * columnWidth, h - row * cellHeight);
    float s1 = beam_hash(float2(column, 3.1));
    float s2 = beam_hash(float2(column, 7.7));
    float pixelColumn = floor(local.x / 1.25);
    float pixelRow = floor(local.y / 1.25);
    float inGlyph = step(local.x, 3.75) * step(local.y, 6.25);
    float tick = floor(t * (2.0 + s1 * 5.0) + s2 * 10.0);
    float bit = step(0.42, beam_hash(float2(column * 3.1 + pixelColumn * 0.7 + tick * 1.3, row * 5.7 + pixelRow * 0.9 + tick * 0.17)));
    float span = height * 1.6 + 16.0;
    float trail = 0.0;
    float head = 0.0;
    for (int drop = 0; drop < 2; drop++) {
        float fd = float(drop);
        float fall = fract(t * (0.18 + s1 * 0.26) + s2 + fd * 0.5);
        float headHeight = floor((span * (1.0 - fall) - 10.0) / cellHeight) * cellHeight;
        float above = h - headHeight;
        trail = max(trail, step(0.0, above) * exp(-above / (height * (0.7 + 0.5 * s2))));
        head = max(head, step(headHeight, h) * step(h, headHeight + cellHeight));
    }
    float glyph = bit * inGlyph * exp(-max(h - height * 0.4, 0.0) / (height * 0.3));
    float line = exp(-h / 1.6) * 0.45;
    float3 color = mix(u.colors[2].rgb, u.colors[1].rgb, clamp(trail * 1.3, 0.0, 1.0));
    color = mix(color, u.colors[0].rgb, head);
    return float4(color, glyph * (trail * 0.9 + head * 1.2) + line + exp(-h / (height * 0.5)) * 0.15);
}

static float beam_ecg(float x, float baseline, float amplitude) {
    float p = fract(x / 120.0);
    float y = 0.12 * exp(-pow((p - 0.18) / 0.03, 2.0))
        - 0.14 * exp(-pow((p - 0.375) / 0.01, 2.0))
        + 1.0 * exp(-pow((p - 0.4) / 0.011, 2.0))
        - 0.28 * exp(-pow((p - 0.425) / 0.011, 2.0))
        + 0.22 * exp(-pow((p - 0.62) / 0.05, 2.0));
    return baseline + amplitude * y;
}

/// A heart monitor's trace swept across the foot, glowing where the sweep has just been and fading behind it.
static float4 beam_heartbeat(constant ChatBeamUniforms &u, float x, float h, float t, float height, float width) {
    float baseline = height * 0.25;
    float amplitude = height * 0.85;
    float y = beam_ecg(x, baseline, amplitude);
    float slope = beam_ecg(x + 0.5, baseline, amplitude) - beam_ecg(x - 0.5, baseline, amplitude);
    float d = abs(h - y) / sqrt(1.0 + slope * slope);
    float span = width + 60.0;
    float cursor = fmod(t * 70.0, span);
    float age = cursor - x;
    age = age < 0.0 ? age + span : age;
    float persistence = exp(-age / max(width * 0.5, 1.0)) * (1.0 - smoothstep(span - 40.0, span - 20.0, age));
    float trace = exp(-d / 0.6) * persistence;
    float glow = exp(-d / 3.5) * 0.4 * persistence;
    float headY = beam_ecg(cursor, baseline, amplitude);
    float pulse = exp(-length(float2(x - cursor, h - headY)) / 2.2);
    float grid = (exp(-abs(fract(x / 9.0 + 0.5) - 0.5) * 9.0 / 0.25) + exp(-abs(fract(h / 9.0 + 0.5) - 0.5) * 9.0 / 0.25))
        * 0.06 * (1.0 - smoothstep(height * 0.8, height * 1.8, h));
    float3 color = mix(u.colors[2].rgb, u.colors[1].rgb, clamp(persistence + 0.2, 0.0, 1.0));
    color = mix(color, u.colors[0].rgb, clamp(trace * 0.7 + pulse, 0.0, 1.0));
    return float4(color, trace * 1.1 + glow + pulse * 1.5 + grid);
}

/// Molten blobs rising out of a glowing pool, merging and splitting like a lava lamp.
static float4 beam_lava(constant ChatBeamUniforms &u, float x, float h, float t, float height) {
    float field = 1.6 * exp(-h / (height * 0.25));
    float columnWidth = 56.0;
    float column = floor(x / columnWidth);
    for (int c = -1; c <= 1; c++) {
        float cell = column + float(c);
        for (int k = 0; k < 2; k++) {
            float fk = float(k);
            float s = beam_hash(float2(cell, fk * 3.0 + 1.0));
            float s2 = beam_hash(float2(cell, fk * 3.0 + 2.0));
            float cycle = t * (0.07 + 0.06 * s) + s2;
            float rise = 0.5 - 0.5 * cos(cycle * 6.2832);
            float2 center = float2((cell + 0.5) * columnWidth + sin(cycle * 3.1416 + s * 6.0) * columnWidth * 0.25, height * (0.1 + 0.95 * rise));
            float radius = height * (0.42 + 0.2 * s2) * (1.0 - 0.3 * rise);
            float2 delta = float2(x, h) - center;
            field += radius * radius / (dot(delta, delta) + 0.5);
        }
    }
    float blob = smoothstep(0.85, 1.1, field);
    float heat = clamp((field - 1.0) / 7.0, 0.0, 1.0);
    float rim = exp(-abs(field - 1.0) * 5.0) * 0.4;
    float aura = smoothstep(0.3, 1.0, field) * 0.22;
    float3 color = mix(u.colors[2].rgb, u.colors[1].rgb, smoothstep(0.0, 0.35, heat));
    color = mix(color, u.colors[0].rgb, smoothstep(0.4, 1.0, heat));
    return float4(color, blob * (0.7 + 0.4 * heat) + rim + aura);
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
        case 6: beam = beam_hearts(u, x, h, t, height); break;
        case 7: beam = beam_glitter(u, x, h, t, height); break;
        case 8: beam = beam_petals(u, x, h, t, height); break;
        case 9: beam = beam_bubbles(u, x, h, t, height); break;
        case 10: beam = beam_equalizer(u, x, h, t, height, width); break;
        case 11: beam = beam_pixels(u, x, h, t, height); break;
        case 12: beam = beam_horizon(u, x, h, t, height, width); break;
        case 13: beam = beam_code_rain(u, x, h, t, height); break;
        case 14: beam = beam_heartbeat(u, x, h, t, height, width); break;
        case 15: beam = beam_lava(u, x, h, t, height); break;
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
