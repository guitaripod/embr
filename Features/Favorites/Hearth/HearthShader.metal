#include <metal_stdlib>
using namespace metal;

struct HearthFrame {
    float4 viewport;
    float4 field;
    float4 look;
    float4 accent;
    float4 lights[8];
};

struct HearthOrb {
    float4 frame;
    float4 state;
    float4 motion;
};

struct HearthLabel {
    float4 frame;
    float4 tint;
};

struct HearthQuadOut {
    float4 position [[position]];
    float2 pixel;
    float2 uv;
};

struct HearthSparkOut {
    float4 position [[position]];
    float2 local;
    float fraction;
    float heat;
};

static float hearth_hash(float2 point) {
    point = fract(point * float2(123.34, 456.21));
    point += dot(point, point + 45.32);
    return fract(point.x * point.y);
}

static float hearth_noise(float2 point) {
    float2 cell = floor(point);
    float2 inner = fract(point);
    float2 blend = inner * inner * (3.0 - 2.0 * inner);
    float a = hearth_hash(cell);
    float b = hearth_hash(cell + float2(1.0, 0.0));
    float c = hearth_hash(cell + float2(0.0, 1.0));
    float d = hearth_hash(cell + float2(1.0, 1.0));
    return mix(mix(a, b, blend.x), mix(c, d, blend.x), blend.y);
}

static float hearth_fbm(float2 point, int octaves) {
    float sum = 0.0;
    float amplitude = 0.5;
    for (int octave = 0; octave < octaves; octave++) {
        sum += hearth_noise(point) * amplitude;
        point = point * 2.03 + float2(17.1, 9.2);
        amplitude *= 0.5;
    }
    return sum;
}

/// The flame's colours from its root to its tip: white heat, gold, ember orange, rose, then the accent, as in Embr's
/// icon. On a light page the white and gold are held back so the fire still reads against white.
static float3 hearth_ramp(float heat, float3 accent, float isLight) {
    float3 white = isLight > 0.5 ? float3(1.0, 0.72, 0.30) : float3(1.0, 0.97, 0.88);
    float3 gold = isLight > 0.5 ? float3(1.0, 0.58, 0.16) : float3(1.0, 0.82, 0.38);
    float3 ember = float3(1.0, 0.45, 0.18);
    float3 rose = float3(0.96, 0.30, 0.52);
    float3 color = accent;
    color = mix(color, rose, smoothstep(0.08, 0.38, heat));
    color = mix(color, ember, smoothstep(0.36, 0.62, heat));
    color = mix(color, gold, smoothstep(0.6, 0.84, heat));
    color = mix(color, white, smoothstep(0.84, 1.0, heat));
    return color;
}

/// Light on a dark page adds up as is; on a light page it becomes a tinted film whose strength is its brightness.
static float4 hearth_emit(float3 light, float isLight) {
    if (isLight < 0.5) {
        return float4(light, 0.0);
    }
    float strength = clamp(max(light.r, max(light.g, light.b)) * 1.15, 0.0, 0.92);
    float3 hue = light / max(max(light.r, max(light.g, light.b)), 0.0001);
    return float4(hue * strength, strength);
}

vertex HearthQuadOut hearth_screen_vertex(uint vertexID [[vertex_id]], constant HearthFrame &frame [[buffer(0)]]) {
    float2 corner = float2((vertexID << 1) & 2, vertexID & 2);
    HearthQuadOut out;
    out.position = float4(corner * 2.0 - 1.0, 0.0, 1.0);
    out.uv = float2(corner.x, 1.0 - corner.y);
    out.pixel = out.uv * frame.viewport.xy;
    return out;
}

/// The room behind the favorites, drawn at a third of the pixels since every part of it is soft: a dark ground that
/// reaches up behind the navigation bar, a bed of light under the coals, flames that rise higher the more is live and
/// highest under the biggest live channels, the glow each live channel throws, and smoke drifting up through it.
fragment float4 hearth_backdrop_fragment(HearthQuadOut in [[stage_in]], constant HearthFrame &frame [[buffer(0)]]) {
    float points = frame.viewport.z;
    float time = frame.viewport.w;
    float floorY = frame.field.y;
    float bedTop = frame.field.z;
    float blaze = frame.field.w;
    float isLight = frame.look.x;
    float3 accent = frame.accent.rgb;
    float2 pixel = in.pixel;
    float x = pixel.x / points;
    float above = (floorY - pixel.y) / points;
    float bedHeight = max((floorY - bedTop) / points, 0.0);
    float height = frame.viewport.y / points;

    float column = 0.0;
    float3 glow = float3(0.0);
    for (int index = 0; index < 8; index++) {
        float4 light = frame.lights[index];
        if (light.w <= 0.0) { continue; }
        float2 offset = (pixel - light.xy) / max(light.z, 1.0);
        float falloff = exp(-dot(offset, offset) * 1.6);
        float tone = clamp(0.55 + light.w * 0.45, 0.0, 1.0);
        glow += hearth_ramp(tone * 0.8, accent, isLight) * falloff * light.w * 0.34;
        float across = (pixel.x - light.x) / max(light.z * 0.9, 1.0);
        column += exp(-across * across) * light.w;
    }

    float2 drift = float2(x * 0.021, above * 0.016 - time * 0.62);
    float warp = hearth_fbm(drift * 1.7 + float2(time * 0.07, 0.0), 3);
    float tongues = hearth_fbm(drift + float2(warp * 0.9, warp * 0.4), 4);
    float reach = bedHeight * 0.8 + mix(18.0, 64.0, blaze) + min(column, 1.6) * 34.0;
    float rise = clamp(above / max(reach, 1.0), -1.0, 2.0);
    float flame = smoothstep(0.12, 0.62, tongues * 1.2 - rise * 1.05);
    flame *= smoothstep(-0.25, 0.25, above / max(reach, 1.0));
    float3 fire = hearth_ramp(clamp(flame * (0.86 - rise * 0.5), 0.0, 1.0), accent, isLight) * flame * (0.30 + 0.22 * blaze);

    float bedDistance = max(above - bedHeight * 0.6, 0.0) / max(bedHeight + 18.0, 1.0);
    float breathe = 0.82 + 0.18 * sin(time * 1.1 + x * 0.03);
    float3 bed = float3(1.0, 0.36, 0.14) * exp(-bedDistance * bedDistance * 2.2) * smoothstep(-30.0, 10.0, above) * 0.20 * breathe;

    float2 smokePoint = float2(x * 0.012, above * 0.009 - time * 0.12);
    float smoke = hearth_fbm(smokePoint + hearth_fbm(smokePoint * 2.0, 2), 3);
    float smokeBand = smoothstep(0.2, 0.9, above / max(height, 1.0) + 0.25);
    float3 haze = mix(accent, float3(1.0, 0.5, 0.3), 0.3) * smoothstep(0.42, 0.78, smoke) * smokeBand * (0.05 + 0.07 * blaze);
    haze += glow * smoothstep(0.3, 0.8, smoke) * 0.6;

    float3 light = fire + bed + glow + haze;
    float bottomFade = smoothstep(-frame.field.x, 0.0, -max(pixel.y - floorY, 0.0));
    if (isLight > 0.5) {
        float4 film = hearth_emit(fire * 0.9 + bed * 0.7 + (glow + haze) * 0.45, 1.0);
        return film * bottomFade;
    }
    float depth = clamp(pixel.y / max(floorY, 1.0), 0.0, 1.0);
    float3 ground = mix(float3(0.030, 0.024, 0.044), float3(0.066, 0.030, 0.042), depth * depth);
    float side = abs(in.uv.x - 0.5) * 2.0;
    ground *= 1.0 - side * side * 0.35;
    float3 color = ground + light;
    return float4(color, 1.0) * bottomFade;
}

fragment float4 hearth_composite_fragment(
    HearthQuadOut in [[stage_in]],
    constant HearthFrame &frame [[buffer(0)]],
    texture2d<float> backdrop [[texture(0)]],
    sampler smooth [[sampler(0)]]
) {
    float4 color = backdrop.sample(smooth, in.uv);
    float dither = (hearth_hash(floor(in.pixel) + fract(frame.viewport.w) * 61.0) - 0.5) / 255.0;
    color.rgb = max(color.rgb + dither * color.a, 0.0);
    float dawn = frame.look.z;
    return color * dawn * dawn * (3.0 - 2.0 * dawn);
}

vertex HearthQuadOut hearth_orb_vertex(uint vertexID [[vertex_id]], constant HearthFrame &frame [[buffer(0)]], constant HearthOrb &orb [[buffer(1)]]) {
    float2 corner = float2(vertexID & 1, (vertexID >> 1) & 1);
    float2 pixel = orb.frame.xy + (corner * 2.0 - 1.0) * orb.frame.w;
    HearthQuadOut out;
    out.position = float4(pixel / frame.viewport.xy * float2(2.0, -2.0) + float2(-1.0, 1.0), 0.0, 1.0);
    out.pixel = pixel;
    out.uv = corner;
    return out;
}

/// A favorite: its picture in a disc. Live, the disc burns in a corona of flames that leap highest at its top and
/// grow with its audience, a ring of the icon's colours turns round its edge and the fire under it lights it from
/// below; a channel that just caught fire flashes and throws a ring of light outwards. At rest it is a coal: its
/// picture dimmed to embers, its edge and cracks glowing as it breathes. A finger on either lifts it.
fragment float4 hearth_orb_fragment(
    HearthQuadOut in [[stage_in]],
    constant HearthFrame &frame [[buffer(0)]],
    constant HearthOrb &orb [[buffer(1)]],
    texture2d<float> picture [[texture(0)]],
    sampler smooth [[sampler(0)]]
) {
    float time = frame.viewport.w;
    float isLight = frame.look.x;
    float3 accent = frame.accent.rgb;
    float radius = orb.frame.z;
    float heat = orb.state.x;
    float glowing = orb.state.y;
    float presence = orb.state.z;
    float press = orb.state.w;
    float ignition = orb.motion.x;
    float seed = orb.motion.y;

    float2 p = (in.pixel - orb.frame.xy) / radius;
    float d = length(p);
    float edge = 1.4 / radius;
    float disc = 1.0 - smoothstep(1.0 - edge, 1.0 + edge * 0.5, d);

    float4 sampled = picture.sample(smooth, p * 0.5 + 0.5);
    float3 face = sampled.rgb;
    float luminance = dot(face, float3(0.299, 0.587, 0.114));

    float breath = 0.5 + 0.5 * sin(time * 1.25 + seed * 31.0);
    float3 emberTone = float3(1.0, 0.42, 0.16);
    float crust = hearth_noise(p * 3.4 + seed * 50.0);
    float vein = 1.0 - smoothstep(0.0, 0.06, abs(crust - 0.5));
    vein *= smoothstep(0.45, 0.95, d) * (0.45 + 0.55 * breath);
    float wake = press * 0.65;
    float3 coalFace = mix(float3(luminance), face, 0.22 + wake * 0.6) * (0.40 + wake * 0.45);
    coalFace *= mix(float3(1.0, 0.80, 0.70), float3(1.0), wake);
    coalFace += emberTone * (smoothstep(0.72, 1.0, d) * (0.22 + 0.22 * breath) + vein * 0.28);
    if (isLight > 0.5) {
        coalFace = mix(coalFace, float3(luminance) * 0.85 + 0.08, 0.35 * (1.0 - wake));
    }

    float3 liveFace = face * mix(1.0, 0.78, smoothstep(0.55, 1.0, d));
    liveFace += emberTone * smoothstep(0.6, 1.0, d) * clamp(p.y, 0.0, 1.0) * (0.25 + 0.35 * heat);
    liveFace += press * 0.10;
    float3 surface = mix(coalFace, liveFace, glowing);

    float flash = ignition < 3.0 ? exp(-ignition * 3.2) : 0.0;
    surface = mix(surface, float3(1.0, 0.95, 0.85), flash * 0.75);

    float angle = atan2(p.x, -p.y);
    float spin = angle / 6.2831853 + time * 0.06 + seed;
    float ringWidth = 0.05 + 0.035 * heat + 0.03 * press;
    float ringBand = smoothstep(1.0 - edge, 1.0, d) * (1.0 - smoothstep(1.0 + ringWidth, 1.0 + ringWidth + edge * 1.5, d));
    float3 ringTone = hearth_ramp(0.12 + 0.76 * (0.5 + 0.5 * sin(spin * 6.2831853)), accent, isLight);
    float3 ring = ringTone * ringBand * glowing * 1.15;
    float coalRing = smoothstep(1.0 - edge, 1.0, d) * (1.0 - smoothstep(1.0 + 0.03, 1.05, d));
    ring += emberTone * coalRing * (1.0 - glowing) * (0.25 + 0.2 * breath);

    float outside = max(d - 1.0, 0.0);
    float upward = clamp(-p.y / max(d, 0.001), 0.0, 1.0);
    float reachLength = (0.18 + 0.45 * heat) * (0.55 + 0.75 * upward * upward) * (1.0 + press * 0.2);
    float licks = hearth_fbm(float2(angle * 2.6 + seed * 20.0, outside * 3.4 - time * 2.3), 4);
    float tongue = outside / max(reachLength * (0.45 + 0.9 * licks), 0.001);
    float corona = clamp(1.0 - tongue, 0.0, 1.0);
    corona = corona * corona * smoothstep(0.0, edge * 2.0, outside);
    float3 flames = hearth_ramp(clamp(corona * 1.15, 0.0, 1.0), accent, isLight) * corona * glowing * 1.25;
    float halo = exp(-outside * 3.6) * smoothstep(0.0, edge * 3.0, outside);
    flames += hearth_ramp(0.5, accent, isLight) * halo * (0.10 + 0.22 * heat) * glowing;
    flames += emberTone * exp(-outside * 7.0) * smoothstep(0.0, edge * 3.0, outside) * 0.16 * (1.0 - glowing) * (0.6 + 0.4 * breath);

    float wave = 0.0;
    if (ignition < 2.4) {
        float front = 1.0 + ignition * 2.0;
        float band = exp(-pow((d - front) / (0.10 + ignition * 0.08), 2.0));
        wave = band * pow(max(1.0 - ignition / 2.4, 0.0), 1.6);
    }
    flames += hearth_ramp(0.75, accent, isLight) * wave * 1.4;
    flames += float3(1.0, 0.9, 0.7) * flash * exp(-outside * 2.0) * smoothstep(0.0, edge * 2.0, outside) * 0.8;

    float3 light = flames + ring * (1.0 - disc * 0.5);
    float4 emitted = hearth_emit(light, isLight);
    float4 solid = float4(surface * disc, disc);
    float4 color = solid + emitted * (1.0 - solid.a);
    color.rgb += ring * disc * 0.5 * (isLight > 0.5 ? 0.0 : 1.0);
    return color * presence;
}

vertex HearthQuadOut hearth_label_vertex(uint vertexID [[vertex_id]], constant HearthFrame &frame [[buffer(0)]], constant HearthLabel &label [[buffer(1)]]) {
    float2 corner = float2(vertexID & 1, (vertexID >> 1) & 1);
    float2 pixel = label.frame.xy + corner * label.frame.zw;
    HearthQuadOut out;
    out.position = float4(pixel / frame.viewport.xy * float2(2.0, -2.0) + float2(-1.0, 1.0), 0.0, 1.0);
    out.pixel = pixel;
    out.uv = corner;
    return out;
}

/// A live channel's name and audience under its disc: the text from the label's first channel, a soft shadow (or, on
/// a light page, a soft white glow) from its second, so it reads over the fire.
fragment float4 hearth_label_fragment(
    HearthQuadOut in [[stage_in]],
    constant HearthFrame &frame [[buffer(0)]],
    constant HearthLabel &label [[buffer(1)]],
    texture2d<float> mask [[texture(0)]],
    sampler smooth [[sampler(0)]]
) {
    float2 coverage = mask.sample(smooth, in.uv).rg;
    float text = coverage.r;
    float shadow = coverage.g;
    float alpha = label.tint.a;
    if (frame.look.x > 0.5) {
        float3 ink = float3(0.10, 0.07, 0.12);
        float veil = shadow * 0.85 * (1.0 - text);
        return float4(ink * text + float3(1.0) * veil, max(text, veil)) * alpha;
    }
    float veil = shadow * 0.7 * (1.0 - text);
    return float4(float3(1.0) * text, max(text, veil)) * alpha;
}

vertex HearthSparkOut hearth_spark_vertex(
    uint vertexID [[vertex_id]],
    uint sparkID [[instance_id]],
    constant HearthFrame &frame [[buffer(0)]],
    constant float4 *sparks [[buffer(1)]]
) {
    float4 spark = sparks[sparkID];
    float2 corner = float2(vertexID & 1, (vertexID >> 1) & 1) * 2.0 - 1.0;
    float size = spark.z * 3.2;
    float2 pixel = spark.xy + corner * size;
    HearthSparkOut out;
    out.position = float4(pixel / frame.viewport.xy * float2(2.0, -2.0) + float2(-1.0, 1.0), 0.0, 1.0);
    out.local = corner;
    out.fraction = fract(spark.w);
    out.heat = floor(spark.w) / 100.0;
    return out;
}

/// A spark: a hot point with a glow, white-gold at birth, cooling through ember to the accent as it fades.
fragment float4 hearth_spark_fragment(HearthSparkOut in [[stage_in]], constant HearthFrame &frame [[buffer(0)]]) {
    float d2 = dot(in.local, in.local);
    float core = exp(-d2 * 9.0);
    float glow = exp(-d2 * 2.6) * 0.35;
    float life = 1.0 - in.fraction;
    float fade = pow(max(life, 0.0), 1.4) * smoothstep(0.0, 0.06, in.fraction);
    float3 tone = hearth_ramp(clamp(life * (0.55 + 0.45 * in.heat) + 0.15, 0.0, 1.0), frame.accent.rgb, frame.look.x);
    float3 light = tone * (core * 1.6 + glow) * fade;
    return hearth_emit(light, frame.look.x);
}
