// ocean/common — shared by every ocean shader (water.odin puts it in front of each one).
// The wave lookups mirror src/sim/ocean.odin; change one and you must change the other.

const float PI = 3.14159265;
const vec3  PATCH = vec3(512.0, 91.0, 17.0); // OCEAN_SIZE
const float HALF_TEXEL = 0.5 / 128.0;
const float ROLLER_LENGTH = 19.0;

// light lost per metre of water: red goes first, which is what makes shallows turquoise
const vec3 ABSORB = vec3(0.31, 0.066, 0.052);

uniform sampler2D disp0, disp1, disp2;   // x offset, height, z offset, foam
uniform sampler2D grad0, grad1, grad2;   // slope x, slope z, squeeze x, squeeze z
uniform sampler2D shoreMap;              // sea depth, distance to the waterline
uniform sampler2D foamMap;               // painted: lace, bubbles, cloud, noise
uniform sampler2D rippleMap;             // local ripples: height, -, foam
uniform vec4  ripple;                    // window corner (world xz), 1/size, texel
uniform float shoreSize;
uniform float seaLevel;                  // weather 0..1
uniform float rollPhase;
uniform float clock;                     // seconds, wraps
uniform vec3  camPos;
uniform vec3  sunDir;

// ---- the sea ----
vec2 shoreAt(vec2 p) {
    vec2 uv = p / shoreSize + 0.5;
    if (shoreSize <= 0.0 || uv.x <= 0.0 || uv.y <= 0.0 || uv.x >= 1.0 || uv.y >= 1.0) return vec2(60.0, 400.0);
    vec2 n = vec2(textureSize(shoreMap, 0));
    return textureLod(shoreMap, (uv * (n - 1.0) + 0.5) / n, 0.0).xy;
}

vec3 shoreDamp(float depth) { return smoothstep(-0.1, 1.0, depth / vec3(16.0, 4.5, 1.1)); }

float rollerPhase(vec2 p, float dist) {
    float bend = 0.22 * sin(p.x * 0.031 + p.y * 0.017) + 0.16 * sin(p.y * 0.043 - p.x * 0.021);
    return fract(dist / ROLLER_LENGTH + bend + rollPhase);
}

float shoreSurge(vec2 p, float dist) {
    if (dist > 70.0) return 0.0;
    float c = 0.5 + 0.5 * cos(rollerPhase(p, dist) * 2.0 * PI);
    float body = smoothstep(-6.0, 9.0, dist) * (1.0 - smoothstep(28.0, 70.0, dist));
    return (0.55 + 0.75 * seaLevel) * (body * (c * c * c * 0.52 - 0.14) + (1.0 - smoothstep(4.0, 22.0, dist)) * (c - 0.5) * 0.20);
}

// offset of the water that rests at p; lod picks blurrier maps for coarse triangles
vec3 seaOffset(vec2 p, vec3 lod) {
    vec2 s = shoreAt(p);
    vec3 k = shoreDamp(s.x);
    vec3 d = textureLod(disp0, p / PATCH.x + HALF_TEXEL, lod.x).xyz * k.x
           + textureLod(disp1, p / PATCH.y + HALF_TEXEL, lod.y).xyz * k.y;
    if (lod.z < 5.0) d += textureLod(disp2, p / PATCH.z + HALF_TEXEL, lod.z).xyz * k.z;
    d.y += shoreSurge(p, s.y);
    return d;
}

float seaHeight(vec2 at) {
    vec3 d = seaOffset(at, vec3(0.0));
    d = seaOffset(at - d.xz, vec3(0.0));
    return seaOffset(at - d.xz, vec3(0.0)).y;
}

// ---- the sky: also what the water reflects, so the two always match at the horizon ----
vec3 skyBase(vec3 d) {
    float up = max(d.y, 0.0);
    vec3 c = mix(vec3(0.70, 0.84, 0.88), vec3(0.17, 0.43, 0.70), 1.0 - exp(-up * 3.6));
    c = mix(c, vec3(0.09, 0.27, 0.53), smoothstep(0.35, 1.0, up) * 0.7);
    float s = max(dot(d, sunDir), 0.0);
    c += vec3(1.0, 0.82, 0.52) * (pow(s, 7.0) * 0.13 + pow(s, 60.0) * 0.22);
    float storm = smoothstep(0.55, 1.0, seaLevel);
    return mix(c, vec3(0.34, 0.40, 0.44) * (0.75 + 0.5 * (1.0 - up)), storm * 0.75);
}

vec3 skyColor(vec3 d, bool detail) {
    vec3 c = skyBase(d);
    if (d.y > 0.015) {
        // flat painted clouds on a dome of air
        vec2 p = d.xz / (d.y + 0.16);
        vec2 drift = vec2(clock * 0.0011, clock * 0.0005);
        float n = textureLod(foamMap, p * 0.15 + drift, detail ? 0.0 : 3.0).b;
        if (detail) n = n * 0.70 + textureLod(foamMap, p * 0.52 - drift * 1.7, 0.0).b * 0.30;
        float cover = mix(0.56, 0.12, smoothstep(0.4, 1.0, seaLevel));
        float m = smoothstep(cover, cover + 0.30, n) * smoothstep(0.015, 0.14, d.y);
        float s = max(dot(d, sunDir), 0.0);
        vec3 lit = mix(vec3(0.80, 0.86, 0.90), vec3(1.0, 0.98, 0.93), smoothstep(0.35, 0.95, n)) + vec3(0.5, 0.36, 0.18) * pow(s, 12.0) * (1.0 - n * 0.6);
        lit *= mix(1.0, 0.56, smoothstep(0.5, 1.0, seaLevel));
        c = mix(c, lit, m * 0.85);
    }
    return c;
}

vec3 sunDisc(vec3 d) {
    float s = dot(d, sunDir);
    return vec3(1.0, 0.95, 0.82) * smoothstep(0.99930, 0.99965, s) * (1.0 - 0.8 * smoothstep(0.6, 1.0, seaLevel));
}

// ---- under the surface ----
vec3 waterTint(vec3 dir) {
    // colour of a long look through clear water: bright upward and toward the sun
    float up = dir.y * 0.5 + 0.5;
    vec3 c = mix(vec3(0.012, 0.185, 0.265), vec3(0.13, 0.66, 0.70), up * up);
    c += vec3(0.34, 0.42, 0.30) * pow(max(dot(dir, sunDir), 0.0), 6.0);
    return c * mix(1.0, 0.6, smoothstep(0.5, 1.0, seaLevel));
}

// Sunlight focused by the very waves above: brighter where the surface curves like a lens.
float sat01(float x) { return clamp(x, 0.0, 1.0); }
float caustic(vec3 p) {
    float d = max(-p.y, 0.0);
    vec2 q = p.xz - sunDir.xz / max(sunDir.y, 0.2) * p.y * 0.75;
    float focus = min(d + 0.9, 4.0);
    float e = 0.16;
    vec2 a = (q / PATCH.z) + HALF_TEXEL; float s = e / PATCH.z;
    float bend = textureLod(grad2, a + vec2(s, 0), 0.0).x - textureLod(grad2, a - vec2(s, 0), 0.0).x
               + textureLod(grad2, a + vec2(0, s), 0.0).y - textureLod(grad2, a - vec2(0, s), 0.0).y;
    // the same waves again, larger and turned, so the net never looks like a tile
    vec2 b = mat2(0.8, 0.6, -0.6, 0.8) * q / (PATCH.z * 2.3);
    bend += 0.8 * (textureLod(grad2, b + vec2(s, 0), 0.0).x - textureLod(grad2, b - vec2(s, 0), 0.0).x
                 + textureLod(grad2, b + vec2(0, s), 0.0).y - textureLod(grad2, b - vec2(0, s), 0.0).y);
    float area = 1.0 + bend * focus * 0.60;
    return clamp(1.0 / (abs(area) + 0.34), 0.0, 2.6);
}

// Sunlight that has come down through the water to whatever is at p.
vec3 litThroughWater(vec3 color, vec3 p, float surface) {
    float d = surface - p.y;
    if (d <= 0.0) return color;
    float net = mix(1.0, caustic(vec3(p.x, -d, p.z)), smoothstep(0.0, 0.5, d) * exp(-d * 0.050) * 0.60);
    // what the red loses the scattered light partly gives back, blue-green
    vec3 warm = mix(vec3(1.0), vec3(1.16, 1.0, 0.90), sat01(net - 1.0)); // focused sunlight is still sunlight
    return color * net * warm * (exp(-ABSORB * d * 0.42) * 1.30 + vec3(0.0, 0.10, 0.12) * (1.0 - exp(-d * 0.35)));
}

// ---- depth buffer ----
uniform vec4 clip; // near, far, 1/width, 1/height
uniform mat4 invViewProj;
float linearDepth(float z) { return clip.x * clip.y / (clip.y - z * (clip.y - clip.x)); }
vec3 worldAt(vec2 uv, float z) {
    vec4 p = invViewProj * vec4(vec3(uv, z) * 2.0 - 1.0, 1.0);
    return p.xyz / p.w;
}
