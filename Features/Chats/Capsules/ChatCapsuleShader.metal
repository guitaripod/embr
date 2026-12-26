#include <metal_stdlib>
using namespace metal;

struct CapsuleStage {
    float4 viewport;
};

struct Capsule {
    float4 rect;
    float4 state;
    float4 look;
    float4 base;
    float4 edge;
    float4 colors[3];
};

struct CapsuleVertex {
    float4 position [[position]];
    float2 point;
    uint index [[flat]];
};

struct CapsulePaint {
    float3 wash;
    float washAmount;
    float3 light;
    float lightAmount;
};

constant float capsule_bleed = 16.0;

vertex CapsuleVertex chat_capsule_vertex(
    uint vertexID [[vertex_id]],
    uint instanceID [[instance_id]],
    constant CapsuleStage &stage [[buffer(0)]],
    constant Capsule *capsules [[buffer(1)]]
) {
    float2 corner = float2(vertexID & 1, vertexID >> 1);
    float4 rect = capsules[instanceID].rect;
    float2 at = rect.xy - capsule_bleed + corner * (rect.zw + capsule_bleed * 2.0);
    float2 size = stage.viewport.xy / stage.viewport.z;
    CapsuleVertex out;
    out.position = float4(at.x / size.x * 2.0 - 1.0, 1.0 - at.y / size.y * 2.0, 0.0, 1.0);
    out.point = float2(at.x - rect.x - rect.z * 0.5, rect.y + rect.w * 0.5 - at.y);
    out.index = instanceID;
    return out;
}

static float capsule_hash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static float capsule_noise(float2 p) {
    float2 cell = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(
        mix(capsule_hash(cell), capsule_hash(cell + float2(1.0, 0.0)), u.x),
        mix(capsule_hash(cell + float2(0.0, 1.0)), capsule_hash(cell + float2(1.0, 1.0)), u.x),
        u.y
    );
}

static float capsule_fbm(float2 p) {
    return capsule_noise(p) * 0.55 + capsule_noise(p * 2.03 + 17.1) * 0.3 + capsule_noise(p * 4.1 + 9.2) * 0.15;
}

static float capsule_distance(float2 p, float2 middle) {
    return length(float2(max(abs(p.x) - (middle.x - middle.y), 0.0), p.y)) - middle.y;
}

/// How far round the outline the nearest point of it lies, in points, clockwise from the start of the top edge.
static float capsule_along(float2 p, float2 middle, thread float &total) {
    float r = middle.y;
    float straight = max(2.0 * (middle.x - r), 0.0);
    float arc = M_PI_F * r;
    total = 2.0 * (straight + arc);
    float side = straight * 0.5;
    if (p.x > side) { return straight + atan2(p.x - side, p.y) * r; }
    if (p.x < -side) { return 2.0 * straight + arc + atan2(-(p.x + side), -p.y) * r; }
    return p.y > 0.0 ? p.x + side : straight + arc + side - p.x;
}

static float3 capsule_palette(constant Capsule &c, float t) {
    t = fract(t) * 3.0;
    float3 a = c.colors[0].rgb, b = c.colors[1].rgb, d = c.colors[2].rgb;
    if (t < 1.0) { return mix(a, b, smoothstep(0.0, 1.0, t)); }
    if (t < 2.0) { return mix(b, d, smoothstep(0.0, 1.0, t - 1.0)); }
    return mix(d, a, smoothstep(0.0, 1.0, t - 2.0));
}

/// The hottest part of a light: white over a dark page, and over a light one, where white is nothing, a deeper color.
static float3 capsule_hot(constant Capsule &c, float3 color) {
    return c.look.w > 0.5 ? float3(1.0) : color * 0.78;
}

/// What a heart, a star or a petal looks like on a capsule in front: a shade of the capsule itself, so the name over it
/// stays as clear as beside it.
static float3 capsule_embossed(constant Capsule &c, float3 color) {
    float3 shade = c.colors[1].w > 0.5 ? c.base.rgb * 0.68 : mix(c.base.rgb, float3(1.0), 0.6);
    return mix(color, shade, c.state.x);
}

/// A glass tube of light along the outline that breathes and, now and then, flickers.
static CapsulePaint capsule_neon(constant Capsule &c, float2 p, float d, float t, float energy) {
    float breath = 0.82 + 0.18 * sin(t * 1.9 + c.look.z * 6.0);
    float flicker = 1.0 - 0.45 * step(0.985, capsule_hash(float2(floor(t * 13.0), c.look.z)));
    float power = breath * flicker * (1.0 + energy * 0.8);
    float tube = exp(-pow((d + 1.0) / 1.0, 2.0));
    float halo = exp(-max(d, 0.0) / 4.5) * 0.62 * step(0.0, d);
    CapsulePaint o;
    o.wash = c.colors[0].rgb;
    o.washAmount = exp(min(d, 0.0) / 6.0) * 0.55 * power;
    float3 gas = mix(c.colors[0].rgb, c.colors[1].rgb, 0.5 + 0.5 * sin(p.x * 0.03 + t * 0.7));
    o.light = mix(gas, capsule_hot(c, gas), tube * 0.35);
    o.lightAmount = (tube + halo) * power;
    return o;
}

/// Two comets that chase each other round the outline.
static CapsulePaint capsule_comets(constant Capsule &c, float2 p, float2 middle, float d, float t, float energy) {
    float total;
    float along = capsule_along(p, middle, total);
    float light = 0.0, heat = 0.0;
    float3 color = c.colors[0].rgb;
    for (int i = 0; i < 2; i++) {
        float head = fract(t * 62.0 / total + float(i) * 0.5 + c.look.z);
        float behind = fract(head - along / total) * total;
        float ahead = total - behind;
        float length = total * (0.3 + 0.12 * energy);
        float tail = pow(clamp(1.0 - behind / length, 0.0, 1.0), 1.7);
        float near = exp(-min(behind, ahead) / 2.6);
        float line = exp(-pow((d + 0.9) / (0.5 + tail * 0.7), 2.0));
        float mine = tail * (line + exp(-abs(d) / 4.0) * 0.4) + near * exp(-abs(d + 0.5) / 2.4) * 1.3;
        if (mine > light) { color = mix(c.colors[1 + i].rgb, c.colors[0].rgb, tail); }
        light += mine;
        heat += near * exp(-abs(d) / 1.6);
    }
    CapsulePaint o;
    o.wash = color;
    o.washAmount = light * 0.3;
    o.light = mix(color, capsule_hot(c, color), clamp(heat, 0.0, 0.8));
    o.lightAmount = light;
    return o;
}

/// A sheen that runs across polished metal.
static CapsulePaint capsule_shimmer(constant Capsule &c, float2 p, float2 middle, float d, float t) {
    float cycle = fract(t * 0.3 + c.look.z);
    float at = mix(-middle.x - 30.0, middle.x + 30.0, smoothstep(0.0, 0.62, cycle));
    float across = p.x + p.y * 0.8 - at;
    float band = exp(-pow(across / 11.0, 2.0)) + 0.5 * exp(-pow((across + 19.0) / 3.5, 2.0));
    float metal = 0.5 + 0.5 * sin(p.y / middle.y * 2.2 + 0.6);
    float rim = exp(-pow((d + 0.9) / 0.75, 2.0));
    CapsulePaint o;
    o.wash = mix(mix(c.colors[2].rgb, c.colors[0].rgb, metal), c.colors[1].rgb, band);
    o.washAmount = 0.35 + 0.3 * metal + band;
    o.light = mix(c.colors[0].rgb, capsule_hot(c, c.colors[1].rgb), clamp(band * 0.8, 0.0, 0.85));
    o.lightAmount = rim * (0.5 + band * 1.1) + exp(-max(d, 0.0) / 3.5) * step(0.0, d) * band * 0.55;
    return o;
}

/// Curtains of the style's colors that drift through one another.
static CapsulePaint capsule_aurora(constant Capsule &c, float2 p, float d, float t, float energy) {
    float2 q = p * float2(0.02, 0.045) + c.look.z * 7.0;
    float bend = capsule_fbm(q + float2(t * 0.16, -t * 0.1));
    float flow = capsule_fbm(q * 1.6 + float2(bend * 1.8 - t * 0.12, bend + t * 0.07));
    float3 color = capsule_palette(c, flow * 1.5 + bend * 0.5 + t * 0.04);
    float veil = 0.55 + 0.45 * smoothstep(0.25, 0.75, flow);
    CapsulePaint o;
    o.wash = color;
    o.washAmount = veil * (1.0 + energy * 0.4);
    o.light = color;
    o.lightAmount = exp(-max(d, 0.0) / 5.5) * step(0.0, d) * 0.5 * veil * (1.0 + energy) + exp(-pow((d + 0.7) / 0.8, 2.0)) * 0.6;
    return o;
}

/// Holographic foil: the whole rainbow in fine diagonal bands that turn as if the phone were tilted.
static CapsulePaint capsule_hologram(constant Capsule &c, float2 p, float d, float t) {
    float tilt = sin(t * 0.55 + c.look.z * 4.0);
    float hue = dot(p, float2(0.012, 0.03 + 0.012 * tilt)) + tilt * 0.3 + 0.09 * sin(p.x * 0.07 + t * 0.9);
    float3 rainbow = 0.55 + 0.45 * cos(6.28318 * (hue + float3(0.0, 0.33, 0.67)));
    float3 color = mix(capsule_palette(c, hue), rainbow, 0.5);
    float foil = 0.7 + 0.3 * sin((p.x + p.y * 1.7) * 1.1 + tilt * 9.0);
    float glint = exp(-pow((p.x + p.y * 0.7 - tilt * 70.0) / 9.0, 2.0));
    float rim = exp(-pow((d + 0.9) / 0.8, 2.0));
    CapsulePaint o;
    o.wash = mix(color, float3(1.0), glint * 0.4);
    o.washAmount = 0.75 * foil + glint * 0.5;
    o.light = mix(color, capsule_hot(c, color), 0.2 + glint * 0.5);
    o.lightAmount = rim * 0.95 + exp(-max(d, 0.0) / 4.0) * step(0.0, d) * 0.28;
    return o;
}

/// Flames that lick up from the capsule's shoulders, with sparks over them.
static CapsulePaint capsule_embers(constant Capsule &c, float2 p, float2 middle, float d, float t, float energy, float strength) {
    float seed = c.look.z * 31.0;
    float up = smoothstep(-middle.y * 0.5, middle.y * 0.9, p.y);
    float sway = capsule_noise(float2(p.x * 0.05 + seed, t * 0.7)) * 9.0;
    float tongues = capsule_fbm(float2((p.x + sway) * 0.13 + seed, p.y * 0.06 - t * 1.7));
    float reach = (2.0 + 15.0 * smoothstep(0.3, 0.8, tongues) * (0.75 + 0.4 * strength + energy * 0.6)) * up;
    float flame = smoothstep(reach, reach * 0.15, d) * step(0.0, d) * up;
    float rim = exp(-pow((d + 0.8) / 1.1, 2.0)) * (0.45 + 0.55 * up);
    float sparks = 0.0;
    for (int i = 0; i < 5; i++) {
        float2 key = float2(float(i) * 3.7 + seed, 2.0);
        float life = fract(t * (0.45 + 0.3 * capsule_hash(key)) + capsule_hash(key + 5.0));
        float2 at = float2(
            (capsule_hash(key + floor(t * 0.5)) - 0.5) * middle.x * 1.7 + sin(life * 9.0 + float(i)) * 3.0,
            middle.y * 0.4 + life * (middle.y * 0.6 + 14.0)
        );
        sparks += exp(-length(p - at) / 0.9) * (1.0 - life);
    }
    float heat = clamp(1.0 - d / max(reach, 0.5), 0.0, 1.0);
    CapsulePaint o;
    o.wash = mix(c.colors[2].rgb, c.colors[0].rgb, capsule_fbm(p * 0.07 + float2(seed, -t * 0.5)));
    o.washAmount = 0.35 + 0.6 * smoothstep(-middle.y, middle.y, -p.y + (tongues - 0.5) * 18.0);
    o.light = mix(mix(c.colors[2].rgb, c.colors[0].rgb, smoothstep(0.0, 0.4, heat)), c.colors[1].rgb, smoothstep(0.45, 1.0, heat));
    o.lightAmount = flame * 0.95 + rim * 0.8 + sparks * 1.5;
    return o;
}

/// A tank that fills as messages arrive and sloshes when one lands.
static CapsulePaint capsule_liquid(constant Capsule &c, float2 p, float2 middle, float d, float t, float energy) {
    float level = mix(-middle.y, middle.y, c.state.z);
    float slosh = 1.1 + energy * 3.2;
    float front = level + sin(p.x * 0.075 + t * 2.0) * slosh + sin(p.x * 0.041 - t * 1.3) * slosh * 0.7;
    float back = level + 1.6 + sin(p.x * 0.06 - t * 1.5 + 2.0) * slosh;
    float under = smoothstep(0.7, -0.7, p.y - front);
    float behind = smoothstep(0.7, -0.7, p.y - back);
    float skin = exp(-abs(p.y - front) / 0.9) * step(d, 0.0);
    float bubbles = 0.0;
    for (int i = 0; i < 5; i++) {
        float2 key = float2(float(i) * 5.1 + c.look.z * 9.0, 1.0);
        float life = fract(t * (0.22 + 0.2 * capsule_hash(key)) + capsule_hash(key + 3.0));
        float2 at = float2((capsule_hash(key + 7.0) - 0.5) * middle.x * 1.7, mix(-middle.y, front, life));
        bubbles += (1.0 - smoothstep(0.35, 0.95, abs(length(p - at) - 1.5))) * under * sin(life * M_PI_F);
    }
    float depth = clamp((front - p.y) / (middle.y * 2.0), 0.0, 1.0);
    CapsulePaint o;
    o.wash = mix(c.colors[1].rgb, c.colors[2].rgb, depth);
    o.washAmount = max(under * 0.95, behind * 0.45) + skin * 0.4 + bubbles * 0.35;
    o.light = mix(c.colors[0].rgb, float3(1.0), skin * 0.4);
    o.lightAmount = exp(-pow((d + 0.8) / 0.75, 2.0)) * (0.35 + 0.5 * under) + skin * 0.35 + bubbles * 0.2;
    return o;
}

static float capsule_square(float2 v) { return dot(v, v); }

/// The distance to a heart one unit high that stands on the origin.
static float capsule_heart(float2 p) {
    p.x = abs(p.x);
    if (p.y + p.x > 1.0) { return sqrt(capsule_square(p - float2(0.25, 0.75))) - 0.35355; }
    return sqrt(min(capsule_square(p - float2(0.0, 1.0)), capsule_square(p - 0.5 * max(p.x + p.y, 0.0)))) * sign(p.x - p.y);
}

/// Hearts that rise through the capsule and out over its top.
static CapsulePaint capsule_hearts(constant Capsule &c, float2 p, float2 middle, float d, float t, float energy) {
    float hearts = 0.0;
    float3 color = c.colors[0].rgb;
    for (int i = 0; i < 8; i++) {
        float2 key = float2(float(i) * 2.9 + c.look.z * 13.0, 4.0);
        float run = t * (0.2 + 0.12 * capsule_hash(key)) + capsule_hash(key + 1.0);
        float life = fract(run);
        float size = (5.0 + 4.5 * capsule_hash(key + 2.0)) * (1.0 + energy * 0.3) * smoothstep(0.0, 0.18, life);
        float2 at = float2(
            (capsule_hash(key + floor(run) * 1.7) - 0.5) * middle.x * 1.9 + sin(life * 6.0 + float(i)) * 3.5,
            mix(-middle.y - 3.0, middle.y + 11.0, life)
        );
        float lean = sin(life * 5.0 + float(i) * 2.0) * 0.3;
        float2 q = p - at;
        q = float2(q.x * cos(lean) - q.y * sin(lean), q.x * sin(lean) + q.y * cos(lean));
        float shape = capsule_heart(q / max(size, 0.1) + float2(0.0, 0.5)) * size;
        float mine = (1.0 - smoothstep(-0.4, 0.5, shape)) * (1.0 - smoothstep(0.72, 1.0, life));
        if (mine > hearts) { color = c.colors[i % 3].rgb; }
        hearts = max(hearts, mine);
    }
    float rim = exp(-pow((d + 0.8) / 0.75, 2.0));
    CapsulePaint o;
    o.wash = mix(c.colors[1].rgb, capsule_embossed(c, color), hearts);
    o.washAmount = hearts + 0.22;
    o.light = mix(c.colors[0].rgb, color, hearts);
    o.lightAmount = max(hearts * 0.95, rim * 0.75) + exp(-max(d, 0.0) / 4.0) * step(0.0, d) * 0.22 * (1.0 + energy);
    return o;
}

/// Stars that come and go in place, each with four points.
static CapsulePaint capsule_stars(constant Capsule &c, float2 p, float2 middle, float d, float t, float energy) {
    float stars = 0.0;
    float3 color = c.colors[0].rgb;
    for (int i = 0; i < 10; i++) {
        float2 key = float2(float(i) * 4.3 + c.look.z * 11.0, 8.0);
        float run = t * (0.32 + 0.3 * capsule_hash(key)) + capsule_hash(key + 1.0);
        float2 place = key + floor(run) * 2.3;
        float2 at = float2(capsule_hash(place) - 0.5, capsule_hash(place + 6.0) - 0.5) * (middle * 2.0 + float2(4.0, 10.0));
        float shine = pow(sin(fract(run) * M_PI_F), 2.0) * (1.0 + energy);
        float2 q = abs(p - at) / (1.7 + 1.9 * capsule_hash(place + 3.0));
        float mine = exp(-q.x * q.y * 5.0 - dot(q, q) * 0.32) * shine;
        if (mine > stars) { color = c.colors[i % 3].rgb; }
        stars = max(stars, mine);
    }
    float rim = exp(-pow((d + 0.8) / 0.75, 2.0));
    CapsulePaint o;
    o.wash = mix(c.colors[2].rgb, capsule_embossed(c, color), stars);
    o.washAmount = stars + 0.2 + 0.15 * sin(p.x * 0.04 + t * 0.5);
    o.light = mix(color, capsule_hot(c, color), stars * 0.4);
    o.lightAmount = stars * 1.1 + rim * 0.6;
    return o;
}

/// Petals that fall across the capsule, turning as they go.
static CapsulePaint capsule_petals(constant Capsule &c, float2 p, float2 middle, float d, float t, float energy) {
    float petals = 0.0;
    float3 color = c.colors[0].rgb;
    for (int i = 0; i < 7; i++) {
        float2 key = float2(float(i) * 3.3 + c.look.z * 17.0, 6.0);
        float run = t * (0.14 + 0.09 * capsule_hash(key)) * (1.0 + energy * 0.2) + capsule_hash(key + 1.0);
        float life = fract(run);
        float2 at = float2(
            (capsule_hash(key + floor(run) * 1.9) - 0.5) * middle.x * 2.1 - 14.0 + life * 30.0 + sin(life * 8.0 + float(i)) * 4.0,
            mix(middle.y + 11.0, -middle.y - 11.0, life)
        );
        float turn = life * 5.0 + float(i) * 1.3;
        float2 q = p - at;
        q = float2(q.x * cos(turn) - q.y * sin(turn), q.x * sin(turn) + q.y * cos(turn));
        q.y /= 0.35 + 0.65 * abs(cos(life * 11.0 + float(i)));
        float size = 3.4 + 1.8 * capsule_hash(key + 2.0);
        float notch = length((q - float2(size, 0.0)) / float2(size * 0.45, size * 0.3));
        float mine = (1.0 - smoothstep(0.8, 1.05, length(q / float2(size, size * 0.55)))) * smoothstep(0.7, 1.0, notch);
        mine *= smoothstep(0.0, 0.12, life) * (1.0 - smoothstep(0.88, 1.0, life));
        if (mine > petals) { color = c.colors[i % 3].rgb; }
        petals = max(petals, mine);
    }
    float rim = exp(-pow((d + 0.8) / 0.75, 2.0));
    CapsulePaint o;
    o.wash = mix(c.colors[1].rgb, capsule_embossed(c, color), petals);
    o.washAmount = petals + 0.2;
    o.light = mix(c.colors[0].rgb, color, petals);
    o.lightAmount = max(petals * 0.95, rim * 0.7);
    return o;
}

/// Lightning that jumps along the outline.
static CapsulePaint capsule_bolts(constant Capsule &c, float2 p, float2 middle, float d, float t, float energy) {
    float total;
    float along = capsule_along(p, middle, total);
    float light = 0.0, core = 0.0;
    for (int i = 0; i < 3; i++) {
        float run = t * (1.1 + 0.25 * float(i)) + float(i) * 0.37 + c.look.z;
        float strike = floor(run);
        float life = fract(run);
        float place = capsule_hash(float2(strike, float(i) * 7.0 + 3.0)) * total;
        float reach = total * (0.12 + 0.12 * capsule_hash(float2(strike, float(i) + 11.0)));
        float gap = abs(along - place);
        gap = min(gap, total - gap);
        float window = 1.0 - smoothstep(reach * 0.55, reach, gap);
        float step20 = floor(t * 20.0);
        float bend = (capsule_noise(float2(along * 0.16, step20 * 3.1 + float(i))) - 0.5) * 9.0
            + (capsule_noise(float2(along * 0.6, step20 * 1.7 + float(i))) - 0.5) * 4.0;
        float power = window * (1.0 - smoothstep(0.25, 0.6 + energy * 0.4, life)) * (0.65 + 0.35 * capsule_hash(float2(step20, float(i))));
        float off = abs(d + 0.5 - bend * window);
        core += exp(-off / 0.55) * power;
        light += exp(-off / 3.2) * power * 0.5;
    }
    float rim = exp(-pow((d + 0.8) / 0.75, 2.0));
    CapsulePaint o;
    o.wash = c.colors[0].rgb;
    o.washAmount = 0.14 + light * 0.7;
    float3 spark = mix(c.colors[0].rgb, c.colors[1].rgb, 0.5 + 0.5 * sin(along * 0.03 + t));
    o.light = mix(spark, capsule_hot(c, spark), clamp(core * 0.8, 0.0, 0.85));
    o.lightAmount = core * 1.3 + light + rim * 0.5;
    return o;
}

/// Keeps what lies behind the name of a capsule in front apart from its letters: dark under white ones, light under
/// black ones.
static float3 capsule_apart(float3 color, bool whiteLetters) {
    float light = dot(pow(max(color, 0.0), 2.2), float3(0.2126, 0.7152, 0.0722));
    if (whiteLetters) { return color * pow(min(1.0, 0.18 / max(light, 0.001)), 1.0 / 2.2); }
    return light < 0.19 ? mix(color, float3(1.0), clamp((0.19 - light) * 2.6, 0.0, 1.0)) : color;
}

fragment float4 chat_capsule_fragment(
    CapsuleVertex in [[stage_in]],
    constant CapsuleStage &stage [[buffer(0)]],
    constant Capsule *capsules [[buffer(1)]]
) {
    constant Capsule &c = capsules[in.index];
    float scale = stage.viewport.z;
    float t = stage.viewport.w;
    float selected = c.state.x;
    float energy = c.state.y;
    float age = c.state.w;
    float strength = c.look.y;
    bool dark = c.look.w > 0.5;
    float press = 1.0 - 0.05 * c.base.w;
    float2 p = in.point / press;
    float2 middle = c.rect.zw * 0.5;
    float d = capsule_distance(p, middle);
    float inside = clamp(0.5 - d * scale * press, 0.0, 1.0);

    CapsulePaint o;
    switch (int(c.look.x + 0.5)) {
        case 1: o = capsule_neon(c, p, d, t, energy); break;
        case 2: o = capsule_comets(c, p, middle, d, t, energy); break;
        case 3: o = capsule_shimmer(c, p, middle, d, t); break;
        case 4: o = capsule_aurora(c, p, d, t, energy); break;
        case 5: o = capsule_hologram(c, p, d, t); break;
        case 6: o = capsule_embers(c, p, middle, d, t, energy, strength); break;
        case 7: o = capsule_liquid(c, p, middle, d, t, energy); break;
        case 8: o = capsule_hearts(c, p, middle, d, t, energy); break;
        case 9: o = capsule_stars(c, p, middle, d, t, energy); break;
        case 10: o = capsule_petals(c, p, middle, d, t, energy); break;
        default: o = capsule_bolts(c, p, middle, d, t, energy); break;
    }
    float shown = c.colors[0].w;
    float nearEdge = smoothstep(-4.5, -1.0, d);
    float limit = mix(mix(0.3, 0.62, nearEdge), 1.0, selected);
    float wash = min(clamp(o.washAmount * mix(0.8, 1.0, selected) * min(strength, 1.0), 0.0, 1.0), 1.0) * limit * shown;
    float light = o.lightAmount * strength * shown;
    if (age >= 0.0 && age < 0.8) {
        float ring = exp(-pow((d - age * 17.0) / 1.5, 2.0)) * pow(1.0 - age / 0.8, 1.6) * step(-1.5, d);
        light += ring * (dark ? 0.9 : 0.4) * shown;
        wash = min(wash + exp(-age * 7.0) * 0.12 * shown, 1.0);
    }

    float3 letters = c.colors[1].www;
    float3 body = mix(c.base.rgb, mix(o.wash, capsule_apart(o.wash, letters.x > 0.5), selected), wash);
    float hairline = exp(-pow((d + 0.75) / 0.55, 2.0)) * c.edge.w;
    body = mix(body, c.edge.rgb, hairline);
    float over = clamp(light, 0.0, 1.0) * mix(0.0, 1.0, smoothstep(-3.2, -0.6, d));
    body = mix(body, o.light, over);

    float margin = 1.0 - smoothstep(capsule_bleed - 5.0, capsule_bleed, max(abs(p.x) - middle.x, abs(p.y) - middle.y));
    float glow = clamp(light, 0.0, 1.0) * margin;
    float dither = (capsule_hash(in.position.xy + fract(t)) - 0.5) / 255.0;
    float4 around = dark
        ? float4(o.light * glow, glow * 0.8)
        : float4(o.light * glow * 0.85, glow * 0.85);
    float4 result = mix(around, float4(body, 1.0), inside);
    return clamp(result + float4(float3(dither) * result.a, 0.0), 0.0, 1.0);
}
